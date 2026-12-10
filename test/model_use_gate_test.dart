import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kotoha/consent_store.dart';
import 'package:kotoha/execution_plan.dart';
import 'package:kotoha/model_registry.dart';
import 'package:kotoha/model_terms_import.dart';
import 'package:kotoha/model_use_gate.dart';

import 'support/synthetic_model_package.dart';

late final EphemeralModelAuthorization _reviewed;
String get _manifestDigest => _reviewed.manifestDigest;
String get _termsDigest => _reviewed.termsDigest;

const String _otherDigest =
    'cccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccc';
const String _modelId = 'synthetic-translation';
const String _otherModelId = 'other-translation';
const String _capabilityId = 'translation.text';
const String _partyId = 'cloud.example';
const String _otherPartyId = 'other.example';

final DateTime _grantedAt = DateTime.utc(2026, 1, 1);
final DateTime _now = DateTime.utc(2026, 1, 1, 0, 0, 1);

PlanRequest _request({
  String inputType = 'text',
  String outputType = 'translations',
  String sourceLanguage = 'de',
  String targetLanguage = 'ar',
  int storageBudgetBytes = 100,
  int hostBudgetBytes = 10,
  int acceleratorBudgetBytes = 10,
}) => PlanRequest(
  inputType: inputType,
  outputType: outputType,
  sourceLanguage: sourceLanguage,
  targetLanguage: targetLanguage,
  storageBudgetBytes: storageBudgetBytes,
  hostBudgetBytes: hostBudgetBytes,
  acceleratorBudgetBytes: acceleratorBudgetBytes,
);

ConsentReceipt _receipt({
  EphemeralModelAuthorization? binding,
  String id = 'receipt-1',
  String? manifestDigest,
  String? termsDigest,
  ConsentPurpose purpose = ConsentPurpose.translation,
  String modelId = _modelId,
  Set<String> capabilityIds = const {_capabilityId},
  String partyId = _partyId,
  DateTime? grantedAt,
  bool revoked = false,
}) => ConsentReceipt(
  id: id,
  manifestDigest: manifestDigest ?? (binding ?? _reviewed).manifestDigest,
  termsDigest: termsDigest ?? (binding ?? _reviewed).termsDigest,
  purpose: purpose,
  scope: ConsentScope(modelId: modelId, capabilityIds: capabilityIds),
  partyId: partyId,
  grantedAt: grantedAt ?? _grantedAt,
  revoked: revoked,
);

ConsentStore _consentsWith(List<ConsentReceipt> receipts) {
  final store = ConsentStore();
  for (final receipt in receipts) {
    store.grant(receipt, now: receipt.grantedAt);
  }
  return store;
}

ModelRegistry _registryWith(EphemeralModelAuthorization authorization) {
  final registry = ModelRegistry();
  registry.install(authorization);
  return registry;
}

ModelUseGateDecision _evaluate({
  ConsentStore? consents,
  ModelRegistry? registry,
  EphemeralModelAuthorization? authorization,
  ConsentPurpose purpose = ConsentPurpose.translation,
  String capabilityId = _capabilityId,
  String partyId = _partyId,
  PlanRequest? request,
  DateTime? now,
}) {
  final effectiveAuthorization = authorization ?? _reviewed;
  return evaluateModelUse(
    consents:
        consents ?? _consentsWith([_receipt(binding: effectiveAuthorization)]),
    registry: registry ?? _registryWith(effectiveAuthorization),
    authorization: effectiveAuthorization,
    purpose: purpose,
    capabilityId: capabilityId,
    partyId: partyId,
    request: request ?? _request(),
    now: now ?? _now,
  );
}

// That the gate performs no I/O, engine call, lease or consent mutation cannot
// be probed at runtime in pure Dart. It is structural: lib/model_use_gate.dart
// imports only the four declaration/consent/registry libraries, and the state
// snapshots below cover every mutable object the gate receives.
void main() {
  test('gate decisions cannot be externally implemented', () {
    final source = File('lib/model_use_gate.dart').readAsStringSync();
    expect(
      source,
      matches(
        RegExp(r'^final class ModelUseGateDecision\s*\{', multiLine: true),
      ),
      reason: 'only the gate may produce its declaration-level decision',
    );
  });

  setUpAll(() async {
    _reviewed = await acceptSyntheticModel(modelId: _modelId);
  });

  test('eligible when consent, binding and declarations agree', () {
    final decision = _evaluate();

    expect(decision.eligible, isTrue);
    expect(decision.failures, isEmpty);
    expect(decision.planReasons, isEmpty);
  });

  test('failure and reason sets are unmodifiable', () {
    final decision = _evaluate();

    expect(
      () => decision.failures.add(ModelUseGateFailure.consentMissing),
      throwsUnsupportedError,
    );
    expect(
      () => decision.planReasons.add(PlanIneligibility.resource),
      throwsUnsupportedError,
    );
  });

  test('no consent fails closed', () {
    final decision = _evaluate(consents: ConsentStore());

    expect(decision.eligible, isFalse);
    expect(decision.failures, {ModelUseGateFailure.consentMissing});
    expect(decision.planReasons, isEmpty);
  });

  test('revoked consent fails closed', () {
    final consents = _consentsWith([_receipt()]);
    expect(consents.revoke('receipt-1'), isTrue);

    expect(_evaluate(consents: consents).failures, {
      ModelUseGateFailure.consentMissing,
    });
  });

  test('future consent is not coverage until its grant time', () {
    final grantAt = _now.add(const Duration(seconds: 1));
    final consents = _consentsWith([_receipt(grantedAt: grantAt)]);

    expect(
      _evaluate(
        consents: consents,
        now: grantAt.subtract(const Duration(microseconds: 1)),
      ).failures,
      {ModelUseGateFailure.consentMissing},
    );
    expect(_evaluate(consents: consents, now: grantAt).eligible, isTrue);
    expect(
      _evaluate(
        consents: consents,
        now: grantAt.add(const Duration(microseconds: 1)),
      ).eligible,
      isTrue,
    );
  });

  test('ambiguous active consent is never coverage', () {
    final consents = _consentsWith([
      _receipt(id: 'receipt-1'),
      // A different scope, not a different model: both cover the same binding.
      _receipt(
        id: 'receipt-2',
        capabilityIds: const {_capabilityId, 'translation.extra'},
      ),
    ]);
    expect(
      consents.activeFor(
        _manifestDigest,
        _termsDigest,
        ConsentPurpose.translation,
        _capabilityId,
        _modelId,
        _partyId,
      ),
      isNull,
    );

    final decision = _evaluate(consents: consents);
    expect(decision.failures, {ModelUseGateFailure.consentMissing});
  });

  test('a receipt for another model is never coverage for the reviewed id', () {
    // Every other binding is identical: only the receipt's model id differs.
    final consents = _consentsWith([_receipt(modelId: _otherModelId)]);

    final decision = _evaluate(consents: consents);
    expect(decision.failures, {ModelUseGateFailure.consentMissing});
  });

  test('the exact reviewed model id is used by the gate', () async {
    const reviewedId = 'reviewed.translation-1';
    final authorization = await acceptSyntheticModel(modelId: reviewedId);
    final consents = _consentsWith([
      _receipt(binding: authorization, modelId: reviewedId),
    ]);

    final decision = _evaluate(
      consents: consents,
      registry: _registryWith(authorization),
      authorization: authorization,
    );
    expect(decision.eligible, isTrue);
    expect(decision.failures, isEmpty);
  });

  test('wrong consent purpose, terms digest or capability is not coverage', () {
    final cases = <ConsentStore>[
      _consentsWith([_receipt(purpose: ConsentPurpose.ocr)]),
      _consentsWith([_receipt(termsDigest: _otherDigest)]),
      _consentsWith([
        _receipt(capabilityIds: const {'ocr.text'}),
      ]),
    ];
    for (final consents in cases) {
      expect(_evaluate(consents: consents).failures, {
        ModelUseGateFailure.consentMissing,
      });
    }
  });

  test('consent for an older review does not cover changed terms', () async {
    final authorization = await acceptSyntheticModel(
      modelId: _modelId,
      terms: 'Updated synthetic license',
    );

    final decision = _evaluate(
      consents: _consentsWith([_receipt()]),
      authorization: authorization,
    );
    expect(decision.failures, {ModelUseGateFailure.consentMissing});
  });

  test('wrong evaluation purpose or capability cannot reuse consent', () {
    expect(_evaluate(purpose: ConsentPurpose.asr).failures, {
      ModelUseGateFailure.consentMissing,
    });
    expect(_evaluate(capabilityId: 'ocr.text').failures, {
      ModelUseGateFailure.consentMissing,
      ModelUseGateFailure.declarationIneligible,
    });
  });

  test('uninstalled manifest digest fails closed', () {
    final decision = _evaluate(registry: ModelRegistry());

    expect(decision.eligible, isFalse);
    expect(decision.failures, {ModelUseGateFailure.notInstalled});
  });

  test('an older installed review does not cover changed terms', () async {
    final authorization = await acceptSyntheticModel(
      modelId: _modelId,
      terms: 'Updated synthetic license',
    );

    final decision = _evaluate(
      registry: _registryWith(_reviewed),
      authorization: authorization,
    );
    expect(decision.failures, {ModelUseGateFailure.notInstalled});
  });

  test('eligibility does not infer undeclared routes', () {
    final decision = _evaluate(
      request: _request(sourceLanguage: 'fr', targetLanguage: 'ja'),
    );

    expect(decision.failures, {ModelUseGateFailure.declarationIneligible});
    expect(decision.planReasons, {PlanIneligibility.route});
  });

  test('unknown capability preserves the unknownTask plan reason', () {
    // Consent covers the requested capability, but the manifest declares only
    // translation.text, so the declaration check alone must fail.
    final consents = _consentsWith([
      _receipt(capabilityIds: const {'ocr.text'}),
    ]);
    final decision = _evaluate(consents: consents, capabilityId: 'ocr.text');

    expect(decision.failures, {ModelUseGateFailure.declarationIneligible});
    expect(decision.planReasons, {PlanIneligibility.unknownTask});
  });

  test('resource budget overrun preserves the resource plan reason', () {
    final decision = _evaluate(request: _request(storageBudgetBytes: 1));

    expect(decision.failures, {ModelUseGateFailure.declarationIneligible});
    expect(decision.planReasons, {PlanIneligibility.resource});
  });

  test('all declaration reasons are copied into planReasons', () {
    final decision = _evaluate(
      request: _request(
        inputType: 'image',
        outputType: 'text',
        sourceLanguage: 'fr',
        targetLanguage: 'ja',
        storageBudgetBytes: 1,
      ),
    );

    expect(decision.failures, {ModelUseGateFailure.declarationIneligible});
    expect(decision.planReasons, {
      PlanIneligibility.inputType,
      PlanIneligibility.outputType,
      PlanIneligibility.route,
      PlanIneligibility.resource,
    });
  });

  test('all independent failures are collected together', () {
    final decision = _evaluate(
      consents: ConsentStore(),
      registry: ModelRegistry(),
      capabilityId: 'ocr.text',
    );

    expect(decision.failures, {
      ModelUseGateFailure.consentMissing,
      ModelUseGateFailure.notInstalled,
      ModelUseGateFailure.declarationIneligible,
    });
    expect(decision.planReasons, {PlanIneligibility.unknownTask});
  });

  test(
    'evaluation leaves activation, leases and consent records untouched',
    () {
      final consents = _consentsWith([
        _receipt(),
        _receipt(id: 'old-receipt', purpose: ConsentPurpose.ocr),
      ]);
      consents.revoke('old-receipt');
      final registry = _registryWith(_reviewed);
      registry.activate(_manifestDigest);
      final lease = registry.pin(_manifestDigest);

      final receiptsBefore = List<ConsentReceipt>.of(consents.receipts);
      final installedBefore = registry.installedIds.toList();

      expect(
        _evaluate(consents: consents, registry: registry).eligible,
        isTrue,
      );
      expect(
        _evaluate(
          consents: consents,
          registry: registry,
          request: _request(storageBudgetBytes: 1),
        ).failures,
        {ModelUseGateFailure.declarationIneligible},
      );
      expect(
        _evaluate(consents: ConsentStore(), registry: ModelRegistry()).failures,
        {ModelUseGateFailure.consentMissing, ModelUseGateFailure.notInstalled},
      );

      expect(registry.activeId, _manifestDigest);
      expect(registry.leaseCount(_manifestDigest), 1);
      expect(registry.installedIds, installedBefore);
      expect(registry.lookup(_manifestDigest)!.termsDigest, _termsDigest);
      expect(consents.receipts, receiptsBefore);
      registry.release(lease);
    },
  );
  test('a receipt for another party is never coverage', () {
    final consents = _consentsWith([_receipt(partyId: _otherPartyId)]);

    expect(_evaluate(consents: consents).failures, {
      ModelUseGateFailure.consentMissing,
    });
    expect(
      _evaluate(consents: consents, partyId: _otherPartyId).eligible,
      isTrue,
    );
  });

  test('the gate requires an explicit party and fails closed on mismatch', () {
    expect(_evaluate(partyId: _otherPartyId).failures, {
      ModelUseGateFailure.consentMissing,
    });
    expect(_evaluate().eligible, isTrue);
  });
}
