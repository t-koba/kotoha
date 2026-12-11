import 'dart:collection';

import 'package:flutter_test/flutter_test.dart';
import 'package:kotoha/consent_store.dart';
import 'package:kotoha/model_terms_import.dart';

import 'support/synthetic_model_package.dart';

late final EphemeralModelAuthorization _reviewed;
String get _manifestDigest => _reviewed.manifestDigest;
String get _termsDigest => _reviewed.termsDigest;

const String _otherDigest =
    'cccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccc';
const String _modelId = 'synthetic-translation';
const String _partyId = 'cloud.example';
const String _otherPartyId = 'other.example';

final DateTime _grantedAt = DateTime.utc(2026, 1, 1);

ConsentScope _scope([Set<String>? capabilityIds, String modelId = _modelId]) =>
    ConsentScope(
      modelId: modelId,
      capabilityIds: capabilityIds ?? {'translation.text'},
    );

ConsentReceipt _receipt({
  String id = 'receipt-1',
  String? manifestDigest,
  String? termsDigest,
  ConsentPurpose purpose = ConsentPurpose.translation,
  String modelId = _modelId,
  Set<String>? capabilityIds,
  String partyId = _partyId,
  DateTime? grantedAt,
  bool revoked = false,
}) => ConsentReceipt(
  id: id,
  manifestDigest: manifestDigest ?? _manifestDigest,
  termsDigest: termsDigest ?? _termsDigest,
  purpose: purpose,
  scope: _scope(capabilityIds, modelId),
  partyId: partyId,
  grantedAt: grantedAt ?? _grantedAt,
  revoked: revoked,
);

ConsentChangeReport _classify({
  ConsentReceipt? priorReceipt,
  String? manifestDigest,
  String? termsDigest,
  ConsentPurpose? purpose,
  String? modelId,
  String? capabilityId,
  String? partyId,
}) {
  final prior = priorReceipt ?? _receipt();
  return classifyConsentChange(
    priorReceipt: prior,
    manifestDigest: manifestDigest ?? prior.manifestDigest,
    termsDigest: termsDigest ?? prior.termsDigest,
    purpose: purpose ?? prior.purpose,
    modelId: modelId ?? prior.scope.modelId,
    capabilityId: capabilityId ?? prior.scope.capabilityIds.first,
    partyId: partyId ?? prior.partyId,
  );
}

final class _ChangingCapabilitySet extends SetBase<String> {
  int _iterations = 0;

  @override
  Iterator<String> get iterator {
    _iterations++;
    return (_iterations == 1
            ? <String>{'translation.text'}
            : <String>{'invalid capability'})
        .iterator;
  }

  @override
  int get length => 1;

  @override
  bool add(String value) => false;

  @override
  void clear() {}

  @override
  bool contains(Object? element) => false;

  @override
  String? lookup(Object? element) => null;

  @override
  Set<String> toSet() => Set<String>.of(this);

  @override
  bool remove(Object? element) => false;
}

void main() {
  setUpAll(() async {
    _reviewed = await acceptSyntheticModel(modelId: _modelId);
  });

  test(
    'grant exposes a scoped active receipt and authorizes a digest binding',
    () {
      final store = ConsentStore();
      final receipt = _receipt();

      expect(receipt.revoked, isFalse);
      expect(receipt.scope.covers('translation.text'), isTrue);
      expect(receipt.scope.covers('ocr.text'), isFalse);
      expect(receipt.scope.covers('unknown.capability'), isFalse);

      store.grant(receipt, now: receipt.grantedAt);
      expect(store.receipts, [receipt]);
      expect(
        store.activeFor(
          _manifestDigest,
          _termsDigest,
          ConsentPurpose.translation,
          'translation.text',
          _modelId,
          _partyId,
        ),
        receipt,
      );
      expect(
        store.isAuthorized(
          _reviewed,
          ConsentPurpose.translation,
          'translation.text',
          _partyId,
          now: _grantedAt,
        ),
        isTrue,
      );
    },
  );

  test('grant-time validity is inclusive and caller-owned', () {
    final grantAt = _grantedAt.add(const Duration(seconds: 1));
    final receipt = _receipt(grantedAt: grantAt);

    expect(
      receipt.isGrantedBy(grantAt.subtract(const Duration(microseconds: 1))),
      isFalse,
    );
    expect(receipt.isGrantedBy(grantAt), isTrue);
    expect(
      receipt.isGrantedBy(grantAt.add(const Duration(microseconds: 1))),
      isTrue,
    );
    expect(receipt.revoke().isGrantedBy(grantAt), isFalse);
  });

  test('isAuthorized respects caller time while activeFor only matches', () {
    final grantAt = _grantedAt.add(const Duration(seconds: 1));
    final store = ConsentStore()
      ..grant(_receipt(grantedAt: grantAt), now: grantAt);

    expect(
      store.activeFor(
        _manifestDigest,
        _termsDigest,
        ConsentPurpose.translation,
        'translation.text',
        _modelId,
        _partyId,
      ),
      isNotNull,
    );
    bool authorizedAt(DateTime now) => store.isAuthorized(
      _reviewed,
      ConsentPurpose.translation,
      'translation.text',
      _partyId,
      now: now,
    );

    expect(
      authorizedAt(grantAt.subtract(const Duration(microseconds: 1))),
      isFalse,
    );
    expect(authorizedAt(grantAt), isTrue);
    expect(authorizedAt(grantAt.add(const Duration(microseconds: 1))), isTrue);
    expect(store.revoke('receipt-1'), isTrue);
    expect(authorizedAt(grantAt), isFalse);
  });

  test('revocation is explicit and copies never mutate the original', () {
    final receipt = _receipt();
    final revoked = receipt.revoke();

    expect(revoked.revoked, isTrue);
    expect(receipt.revoked, isFalse);
    expect(revoked.id, receipt.id);
    expect(revoked.scope, receipt.scope);
    expect(revoked.grantedAt, receipt.grantedAt);

    final store = ConsentStore()..grant(receipt, now: receipt.grantedAt);
    expect(store.revoke('receipt-1'), isTrue);
    expect(store.revoke('receipt-1'), isFalse);
    expect(store.revoke('unknown-receipt'), isFalse);
    expect(
      store.activeFor(
        _manifestDigest,
        _termsDigest,
        ConsentPurpose.translation,
        'translation.text',
        _modelId,
        _partyId,
      ),
      isNull,
    );
    expect(store.receipts.single.revoked, isTrue);
  });

  test('unmatched digests, purposes, capabilities, or records fail closed', () {
    final store = ConsentStore()
      ..grant(_receipt(), now: _grantedAt)
      ..grant(
        _receipt(
          id: 'ocr-receipt',
          purpose: ConsentPurpose.ocr,
          capabilityIds: {'ocr.text'},
        ),
        now: _grantedAt,
      );

    expect(
      store.activeFor(
        _otherDigest,
        _termsDigest,
        ConsentPurpose.translation,
        'translation.text',
        _modelId,
        _partyId,
      ),
      isNull,
    );
    expect(
      store.activeFor(
        _manifestDigest,
        _otherDigest,
        ConsentPurpose.translation,
        'translation.text',
        _modelId,
        _partyId,
      ),
      isNull,
    );
    expect(
      store.activeFor(
        _manifestDigest,
        _termsDigest,
        ConsentPurpose.asr,
        'translation.text',
        _modelId,
        _partyId,
      ),
      isNull,
    );
    expect(
      store.activeFor(
        _manifestDigest,
        _termsDigest,
        ConsentPurpose.translation,
        'ocr.text',
        _modelId,
        _partyId,
      ),
      isNull,
    );
    expect(
      store.activeFor(
        _manifestDigest,
        _termsDigest,
        ConsentPurpose.translation,
        'TRANSLATION.TEXT',
        _modelId,
        _partyId,
      ),
      isNull,
    );
    for (final receipt in [
      _receipt(manifestDigest: _otherDigest),
      _receipt(termsDigest: _otherDigest),
    ]) {
      final mismatched = ConsentStore()..grant(receipt, now: receipt.grantedAt);
      expect(
        mismatched.isAuthorized(
          _reviewed,
          ConsentPurpose.translation,
          'translation.text',
          _partyId,
          now: _grantedAt,
        ),
        isFalse,
      );
    }
    expect(
      store.isAuthorized(
        _reviewed,
        ConsentPurpose.ocr,
        'translation.text',
        _partyId,
        now: _grantedAt,
      ),
      isFalse,
    );

    expect(store.revoke('receipt-1'), isTrue);
    expect(
      store.activeFor(
        _manifestDigest,
        _termsDigest,
        ConsentPurpose.translation,
        'translation.text',
        _modelId,
        _partyId,
      ),
      isNull,
    );
    expect(
      store.isAuthorized(
        _reviewed,
        ConsentPurpose.translation,
        'translation.text',
        _partyId,
        now: _grantedAt,
      ),
      isFalse,
    );
  });

  test('VAD and speaker-profile consent remain exact purposes', () {
    const allPurposes = [
      ConsentPurpose.translation,
      ConsentPurpose.ocr,
      ConsentPurpose.asr,
      ConsentPurpose.vad,
      ConsentPurpose.speakerProfile,
      ConsentPurpose.tts,
    ];

    for (final purpose in [ConsentPurpose.vad, ConsentPurpose.speakerProfile]) {
      final capability = purpose == ConsentPurpose.vad
          ? 'vad.detect'
          : 'speaker.profile';
      final receipt = _receipt(
        id: '${purpose.name.toLowerCase()}-receipt',
        purpose: purpose,
        capabilityIds: {capability},
      );
      final store = ConsentStore()..grant(receipt, now: receipt.grantedAt);

      expect(
        store.activeFor(
          _manifestDigest,
          _termsDigest,
          purpose,
          capability,
          _modelId,
          _partyId,
        ),
        receipt,
      );
      for (final other in allPurposes.where((value) => value != purpose)) {
        expect(
          store.activeFor(
            _manifestDigest,
            _termsDigest,
            other,
            capability,
            _modelId,
            _partyId,
          ),
          isNull,
          reason: '${purpose.name} consent must not authorize ${other.name}',
        );
      }

      final changedPurpose = purpose == ConsentPurpose.vad
          ? ConsentPurpose.speakerProfile
          : ConsentPurpose.vad;
      expect(
        _classify(
          priorReceipt: receipt,
          purpose: changedPurpose,
        ).changedBindings,
        contains(ConsentBindingChange.purpose),
      );
    }
  });

  test('a receipt for another model is rejected even when all else matches', () {
    final store = ConsentStore()
      ..grant(
        _receipt(id: 'other-model-receipt', modelId: 'other-model'),
        now: _grantedAt,
      );

    // Digests, purpose and capability are identical: only the model id differs.
    expect(
      store.activeFor(
        _manifestDigest,
        _termsDigest,
        ConsentPurpose.translation,
        'translation.text',
        _modelId,
        _partyId,
      ),
      isNull,
    );
    expect(
      store.isAuthorized(
        _reviewed,
        ConsentPurpose.translation,
        'translation.text',
        _partyId,
        now: _grantedAt,
      ),
      isFalse,
    );

    // The same receipt is active for the id it was actually granted for.
    expect(
      store
          .activeFor(
            _manifestDigest,
            _termsDigest,
            ConsentPurpose.translation,
            'translation.text',
            'other-model',
            _partyId,
          )
          ?.id,
      'other-model-receipt',
    );
    expect(
      () => store.activeFor(
        _manifestDigest,
        _termsDigest,
        ConsentPurpose.translation,
        'translation.text',
        'Other.Model',
        _partyId,
      ),
      throwsArgumentError,
    );
  });

  test('scope is immutable and values compare by value', () {
    final ids = {'translation.text', 'ocr.text'};
    final scope = _scope(ids);
    ids.add('asr.text');

    expect(scope.capabilityIds, {'translation.text', 'ocr.text'});
    expect(
      () => scope.capabilityIds.add('asr.text'),
      throwsA(isA<UnsupportedError>()),
    );
    expect(scope, _scope({'ocr.text', 'translation.text'}));
    expect(scope.hashCode, _scope({'ocr.text', 'translation.text'}).hashCode);
    expect(
      scope ==
          ConsentScope(
            modelId: 'other-model',
            capabilityIds: scope.capabilityIds,
          ),
      isFalse,
    );
    expect(scope == _scope({'translation.text'}), isFalse);

    expect(_receipt(), _receipt());
    expect(_receipt().hashCode, _receipt().hashCode);
    expect(_receipt().revoke() == _receipt(), isFalse);
    expect(_receipt(purpose: ConsentPurpose.ocr) == _receipt(), isFalse);
    expect(_receipt(partyId: _otherPartyId) == _receipt(), isFalse);
    expect(_receipt().revoke().partyId, _partyId);
  });

  test(
    'a second active receipt supersedes the old one for the same binding',
    () {
      final store = ConsentStore()
        ..grant(_receipt(id: 'receipt-1'), now: _grantedAt)
        ..grant(_receipt(id: 'receipt-2'), now: _grantedAt);

      expect(
        store
            .activeFor(
              _manifestDigest,
              _termsDigest,
              ConsentPurpose.translation,
              'translation.text',
              _modelId,
              _partyId,
            )
            ?.id,
        'receipt-2',
      );
      expect(store.receipts.map((receipt) => receipt.id), [
        'receipt-1',
        'receipt-2',
      ]);
      expect(store.receipts.where((receipt) => !receipt.revoked), hasLength(1));
      expect(store.receipts.first.revoked, isTrue);
      expect(
        () => store.receipts.add(_receipt()),
        throwsA(isA<UnsupportedError>()),
      );

      // Re-granting the same id replaces it instead of duplicating the record.
      store.grant(
        _receipt(id: 'receipt-2', grantedAt: DateTime.utc(2026, 2, 1)),
        now: DateTime.utc(2026, 2, 1),
      );
      expect(store.receipts, hasLength(2));
      expect(
        store
            .activeFor(
              _manifestDigest,
              _termsDigest,
              ConsentPurpose.translation,
              'translation.text',
              _modelId,
              _partyId,
            )
            ?.grantedAt,
        DateTime.utc(2026, 2, 1),
      );
    },
  );

  test(
    'grant rejects an already-revoked receipt without losing active consent',
    () {
      final store = ConsentStore()
        ..grant(_receipt(id: 'receipt-1'), now: _grantedAt);

      expect(
        () => store.grant(
          _receipt(id: 'receipt-2', revoked: true),
          now: _grantedAt,
        ),
        throwsA(isA<ArgumentError>()),
      );

      // The existing active receipt is untouched: no silent revocation and no
      // new record stored.
      expect(
        store
            .activeFor(
              _manifestDigest,
              _termsDigest,
              ConsentPurpose.translation,
              'translation.text',
              _modelId,
              _partyId,
            )
            ?.id,
        'receipt-1',
      );
      expect(store.receipts, hasLength(1));
      expect(store.receipts.single.revoked, isFalse);
    },
  );

  test(
    'grant rejects a future-dated receipt without disturbing active consent',
    () {
      final store = ConsentStore()
        ..grant(_receipt(id: 'receipt-1'), now: _grantedAt);
      final binding = store.bindingFor(_receipt(id: 'receipt-1'));
      expect(binding?.isCurrent, isTrue);

      // Same binding, later grant time: rejected before any mutation when the
      // caller-supplied now precedes grantedAt.
      final future = _receipt(
        id: 'receipt-2',
        grantedAt: _grantedAt.add(const Duration(seconds: 1)),
      );
      expect(
        () => store.grant(future, now: _grantedAt),
        throwsA(isA<ArgumentError>()),
      );

      // The existing active receipt and its binding stay current, and the
      // future receipt authorizes nothing at the earlier now.
      expect(
        store
            .activeFor(
              _manifestDigest,
              _termsDigest,
              ConsentPurpose.translation,
              'translation.text',
              _modelId,
              _partyId,
            )
            ?.id,
        'receipt-1',
      );
      expect(store.receipts, hasLength(1));
      expect(store.receipts.single.revoked, isFalse);
      expect(binding?.isCurrent, isTrue);
      expect(
        store.isAuthorized(
          _reviewed,
          ConsentPurpose.translation,
          'translation.text',
          _partyId,
          now: _grantedAt,
        ),
        isTrue,
      );
      expect(
        store.isAuthorized(
          _reviewed,
          ConsentPurpose.translation,
          'translation.text',
          _partyId,
          now: _grantedAt.subtract(const Duration(microseconds: 1)),
        ),
        isFalse,
      );

      // Inclusive equality at now is still accepted and supersedes the prior
      // grant for the same binding with a fresh token.
      store.grant(future, now: future.grantedAt);
      expect(
        store
            .activeFor(
              _manifestDigest,
              _termsDigest,
              ConsentPurpose.translation,
              'translation.text',
              _modelId,
              _partyId,
            )
            ?.id,
        'receipt-2',
      );
      expect(store.receipts.first.revoked, isTrue);
      expect(binding?.isCurrent, isFalse);
      expect(store.bindingFor(future)?.isCurrent, isTrue);
    },
  );

  test('overlapping active scopes fail closed on ambiguity', () {
    final store = ConsentStore()
      ..grant(_receipt(id: 'narrow'), now: _grantedAt)
      ..grant(
        _receipt(id: 'wide', capabilityIds: {'translation.text', 'ocr.text'}),
        now: _grantedAt,
      );

    expect(
      store.activeFor(
        _manifestDigest,
        _termsDigest,
        ConsentPurpose.translation,
        'translation.text',
        _modelId,
        _partyId,
      ),
      isNull,
    );
    expect(
      store
          .activeFor(
            _manifestDigest,
            _termsDigest,
            ConsentPurpose.translation,
            'ocr.text',
            _modelId,
            _partyId,
          )
          ?.id,
      'wide',
    );
  });

  test('clear drops all records', () {
    final store = ConsentStore()..grant(_receipt(), now: _grantedAt);
    expect(store.receipts, isNotEmpty);

    store.clear();

    expect(store.receipts, isEmpty);
    expect(
      store.activeFor(
        _manifestDigest,
        _termsDigest,
        ConsentPurpose.translation,
        'translation.text',
        _modelId,
        _partyId,
      ),
      isNull,
    );
    expect(store.revoke('receipt-1'), isFalse);
  });

  test('constructor validation throws ArgumentError on invalid input', () {
    final scope = _scope();
    ConsentReceipt build({
      String id = 'receipt-1',
      String? manifestDigest,
      String? termsDigest,
      String? partyId,
      DateTime? grantedAt,
    }) => ConsentReceipt(
      id: id,
      manifestDigest: manifestDigest ?? _manifestDigest,
      termsDigest: termsDigest ?? _termsDigest,
      purpose: ConsentPurpose.translation,
      scope: scope,
      partyId: partyId ?? _partyId,
      grantedAt: grantedAt ?? _grantedAt,
    );

    expect(
      () => ConsentScope(modelId: '', capabilityIds: {'translation.text'}),
      throwsA(isA<ArgumentError>()),
    );
    expect(
      () => ConsentScope(modelId: _modelId, capabilityIds: {}),
      throwsA(isA<ArgumentError>()),
    );
    expect(
      () =>
          ConsentScope(modelId: _modelId, capabilityIds: {'Translation.text'}),
      throwsA(isA<ArgumentError>()),
    );
    expect(
      () => ConsentScope(modelId: _modelId, capabilityIds: {'1translation'}),
      throwsA(isA<ArgumentError>()),
    );
    expect(() => build(id: 'Receipt-1'), throwsA(isA<ArgumentError>()));
    expect(() => build(id: ''), throwsA(isA<ArgumentError>()));
    expect(
      () => build(manifestDigest: 'A' * 64),
      throwsA(isA<ArgumentError>()),
    );
    expect(() => build(manifestDigest: 'aaaa'), throwsA(isA<ArgumentError>()));
    expect(() => build(termsDigest: 'z' * 64), throwsA(isA<ArgumentError>()));
    expect(
      () => build(partyId: 'Cloud.example'),
      throwsA(isA<ArgumentError>()),
    );
    expect(() => build(partyId: ''), throwsA(isA<ArgumentError>()));
    expect(
      () => ConsentReceipt(
        id: 'receipt-1',
        manifestDigest: _manifestDigest,
        termsDigest: _termsDigest,
        purpose: ConsentPurpose.translation,
        scope: scope,
        partyId: _partyId,
        grantedAt: null,
      ),
      throwsA(isA<ArgumentError>()),
    );
  });

  test('validation errors do not echo rejected caller content', () {
    const rejected = '/private/user/secret\u202E';
    String errorFrom(void Function() body) {
      try {
        body();
      } on ArgumentError catch (error) {
        return error.toString();
      }
      throw StateError('expected ArgumentError');
    }

    void expectSafe(String error, String field, String reason) {
      expect(error, contains(field));
      expect(error, contains(reason));
      expect(error, contains('<rejected>'));
      expect(error, isNot(contains(rejected)));
    }

    expectSafe(
      errorFrom(() => _receipt(id: rejected)),
      'id',
      'invalid lowercase id',
    );
    expectSafe(
      errorFrom(() => _receipt(manifestDigest: rejected)),
      'manifestDigest',
      'invalid sha-256 digest',
    );
    expectSafe(
      errorFrom(() => _receipt(termsDigest: rejected)),
      'termsDigest',
      'invalid sha-256 digest',
    );
    expectSafe(
      errorFrom(() => _receipt(partyId: rejected)),
      'partyId',
      'invalid lowercase id',
    );
  });

  test('unchanged conditions require no new consent', () {
    final unchanged = _classify();

    expect(unchanged.changedBindings, isEmpty);
    expect(unchanged.requiresNewConsent, isFalse);
    expect(unchanged.manifestChanged, isFalse);
    expect(unchanged.termsChanged, isFalse);
    expect(unchanged.purposeChanged, isFalse);
    expect(unchanged.modelChanged, isFalse);
    expect(unchanged.capabilityChanged, isFalse);
    expect(unchanged.partyChanged, isFalse);

    // A wider prior scope still covers either of its declared capabilities.
    final wide = _receipt(capabilityIds: {'translation.text', 'ocr.text'});
    for (final capability in wide.scope.capabilityIds) {
      final report = _classify(priorReceipt: wide, capabilityId: capability);
      expect(report.changedBindings, isEmpty);
      expect(report.requiresNewConsent, isFalse);
    }
  });

  test(
    'each changed binding is reported separately and requires new consent',
    () {
      final cases = <(String, ConsentBindingChange, ConsentChangeReport)>[
        (
          'manifest',
          ConsentBindingChange.manifest,
          _classify(manifestDigest: _otherDigest),
        ),
        (
          'terms',
          ConsentBindingChange.terms,
          _classify(termsDigest: _otherDigest),
        ),
        (
          'purpose',
          ConsentBindingChange.purpose,
          _classify(purpose: ConsentPurpose.ocr),
        ),
        (
          'model',
          ConsentBindingChange.model,
          _classify(modelId: 'other-model'),
        ),
        (
          'capability',
          ConsentBindingChange.capability,
          _classify(capabilityId: 'ocr.text'),
        ),
        (
          'party',
          ConsentBindingChange.party,
          _classify(partyId: _otherPartyId),
        ),
      ];
      final getters =
          <ConsentBindingChange, bool Function(ConsentChangeReport)>{
            ConsentBindingChange.manifest: (report) => report.manifestChanged,
            ConsentBindingChange.terms: (report) => report.termsChanged,
            ConsentBindingChange.purpose: (report) => report.purposeChanged,
            ConsentBindingChange.model: (report) => report.modelChanged,
            ConsentBindingChange.capability: (report) =>
                report.capabilityChanged,
            ConsentBindingChange.party: (report) => report.partyChanged,
          };

      for (final (label, expected, report) in cases) {
        expect(report.changedBindings, {expected}, reason: label);
        expect(report.requiresNewConsent, isTrue, reason: label);
        for (final entry in getters.entries) {
          expect(
            entry.value(report),
            entry.key == expected,
            reason: '$label / ${entry.key.name}',
          );
        }
      }
    },
  );

  test('multiple simultaneous changes are all reported', () {
    final report = _classify(
      manifestDigest: _otherDigest,
      termsDigest: _otherDigest,
      purpose: ConsentPurpose.asr,
      modelId: 'other-model',
      capabilityId: 'ocr.text',
      partyId: _otherPartyId,
    );

    expect(report.changedBindings, ConsentBindingChange.values.toSet());
    expect(report.requiresNewConsent, isTrue);
  });

  test('a revoked prior receipt fails closed', () {
    final prior = _receipt().revoke();

    expect(() => _classify(priorReceipt: prior), throwsA(isA<ArgumentError>()));
    expect(
      () => _classify(priorReceipt: prior, manifestDigest: _otherDigest),
      throwsA(isA<ArgumentError>()),
    );
    expect(prior.revoked, isTrue);
  });

  test('malformed current declarations fail closed', () {
    expect(
      () => _classify(manifestDigest: 'A' * 64),
      throwsA(isA<ArgumentError>()),
    );
    expect(
      () => _classify(manifestDigest: 'aaaa'),
      throwsA(isA<ArgumentError>()),
    );
    expect(
      () => _classify(termsDigest: 'z' * 64),
      throwsA(isA<ArgumentError>()),
    );
    expect(
      () => _classify(modelId: 'Synthetic-Translation'),
      throwsA(isA<ArgumentError>()),
    );
    expect(() => _classify(modelId: '1model'), throwsA(isA<ArgumentError>()));
    expect(
      () => _classify(capabilityId: 'Translation.text'),
      throwsA(isA<ArgumentError>()),
    );
    expect(() => _classify(capabilityId: ''), throwsA(isA<ArgumentError>()));
    expect(
      () => _classify(partyId: 'Other.Party'),
      throwsA(isA<ArgumentError>()),
    );
    expect(() => _classify(partyId: ''), throwsA(isA<ArgumentError>()));
  });

  test('classification grants nothing and changes no consent state', () {
    final receipt = _receipt();
    final store = ConsentStore()..grant(receipt, now: receipt.grantedAt);
    final changed = _classify(manifestDigest: _otherDigest);

    expect(changed.requiresNewConsent, isTrue);
    expect(
      () => changed.changedBindings.add(ConsentBindingChange.terms),
      throwsA(isA<UnsupportedError>()),
    );
    expect(store.receipts, [receipt]);
    expect(
      store.activeFor(
        _manifestDigest,
        _termsDigest,
        ConsentPurpose.translation,
        'translation.text',
        _modelId,
        _partyId,
      ),
      receipt,
    );
    expect(
      store.activeFor(
        _otherDigest,
        _termsDigest,
        ConsentPurpose.translation,
        'translation.text',
        _modelId,
        _partyId,
      ),
      isNull,
    );

    expect(store.revoke('receipt-1'), isTrue);
    expect(
      () => _classify(priorReceipt: store.receipts.single),
      throwsA(isA<ArgumentError>()),
    );
  });

  test('scope validates and stores the same caller set iteration', () {
    final scope = ConsentScope(
      modelId: _modelId,
      capabilityIds: _ChangingCapabilitySet(),
    );
    expect(scope.capabilityIds, <String>{'translation.text'});
    expect(scope.covers('invalid capability'), isFalse);

    final receipt = ConsentReceipt(
      id: 'changing-set',
      manifestDigest: _manifestDigest,
      termsDigest: _termsDigest,
      purpose: ConsentPurpose.translation,
      scope: scope,
      partyId: _partyId,
      grantedAt: _grantedAt,
    );
    final store = ConsentStore()..grant(receipt, now: _grantedAt);
    expect(
      store.activeFor(
        _manifestDigest,
        _termsDigest,
        ConsentPurpose.translation,
        'invalid capability',
        _modelId,
        _partyId,
      ),
      isNull,
    );
  });

  test('a receipt snapshots a caller-owned capability set', () {
    final ids = <String>{'translation.text'};
    final scope = ConsentScope(modelId: _modelId, capabilityIds: ids);
    final receipt = ConsentReceipt(
      id: 'receipt-1',
      manifestDigest: _manifestDigest,
      termsDigest: _termsDigest,
      purpose: ConsentPurpose.translation,
      scope: scope,
      partyId: _partyId,
      grantedAt: _grantedAt,
    );
    final store = ConsentStore()..grant(receipt, now: receipt.grantedAt);

    ids.add('ocr.text');
    expect(scope.capabilityIds, <String>{'translation.text'});
    expect(receipt.scope, isA<ConsentScope>());
    expect(
      store.activeFor(
        _manifestDigest,
        _termsDigest,
        ConsentPurpose.translation,
        'ocr.text',
        _modelId,
        _partyId,
      ),
      isNull,
    );
    expect(
      store.activeFor(
        _manifestDigest,
        _termsDigest,
        ConsentPurpose.translation,
        'translation.text',
        _modelId,
        _partyId,
      ),
      isNotNull,
    );
    expect(receipt.revoke().scope, receipt.scope);
  });

  test(
    'changed conditions retire the stored receipt and end authorization',
    () {
      final store = ConsentStore()..grant(_receipt(), now: _grantedAt);
      final binding = store.bindingFor(_receipt())!;

      expect(
        store.revokeForChangedConditions(
          binding: binding,
          manifestDigest: _manifestDigest,
          termsDigest: _otherDigest,
          purpose: ConsentPurpose.translation,
          modelId: _modelId,
          capabilityId: 'translation.text',
          partyId: _partyId,
        ),
        isTrue,
      );
      expect(store.receipts.single.revoked, isTrue);
      expect(
        store.activeFor(
          _manifestDigest,
          _termsDigest,
          ConsentPurpose.translation,
          'translation.text',
          _modelId,
          _partyId,
        ),
        isNull,
      );
      expect(
        store.isAuthorized(
          _reviewed,
          ConsentPurpose.translation,
          'translation.text',
          _partyId,
          now: _grantedAt,
        ),
        isFalse,
      );
      expect(
        store.revokeForChangedConditions(
          binding: binding,
          manifestDigest: _manifestDigest,
          termsDigest: _otherDigest,
          purpose: ConsentPurpose.translation,
          modelId: _modelId,
          capabilityId: 'translation.text',
          partyId: _partyId,
        ),
        isFalse,
      );
    },
  );

  test('changed conditions retire only the named stored receipt', () {
    final translation = _receipt(id: 'translation-receipt');
    final unrelated = _receipt(
      id: 'unrelated-receipt',
      manifestDigest: _otherDigest,
      termsDigest: _otherDigest,
      purpose: ConsentPurpose.ocr,
      modelId: 'other-model',
      capabilityIds: {'ocr.text'},
    );
    final store = ConsentStore()
      ..grant(translation, now: translation.grantedAt)
      ..grant(unrelated, now: unrelated.grantedAt);
    final translationBinding = store.bindingFor(translation)!;
    final unrelatedBinding = store.bindingFor(unrelated)!;

    // Currently matching declarations leave the other receipt intact.
    expect(
      store.revokeForChangedConditions(
        binding: unrelatedBinding,
        manifestDigest: _otherDigest,
        termsDigest: _otherDigest,
        purpose: ConsentPurpose.ocr,
        modelId: 'other-model',
        capabilityId: 'ocr.text',
        partyId: _partyId,
      ),
      isFalse,
    );
    expect(store.receipts.map((receipt) => receipt.revoked), [false, false]);
    expect(
      store
          .activeFor(
            _manifestDigest,
            _termsDigest,
            ConsentPurpose.translation,
            'translation.text',
            _modelId,
            _partyId,
          )
          ?.id,
      'translation-receipt',
    );
    expect(
      store.revokeForChangedConditions(
        binding: translationBinding,
        manifestDigest: _manifestDigest,
        termsDigest: _otherDigest,
        purpose: ConsentPurpose.translation,
        modelId: _modelId,
        capabilityId: 'translation.text',
        partyId: _partyId,
      ),
      isTrue,
    );
    expect(store.receipts.map((receipt) => receipt.revoked), [true, false]);
  });

  test(
    'unchanged conditions and stale or foreign bindings preserve consent',
    () {
      final store = ConsentStore()..grant(_receipt(), now: _grantedAt);
      final binding = store.bindingFor(_receipt())!;

      expect(
        store.revokeForChangedConditions(
          binding: binding,
          manifestDigest: _manifestDigest,
          termsDigest: _termsDigest,
          purpose: ConsentPurpose.translation,
          modelId: _modelId,
          capabilityId: 'translation.text',
          partyId: _partyId,
        ),
        isFalse,
      );
      // A foreign binding issued by another store for the same receipt value
      // cannot retire this store's receipt, even with changed terms.
      final foreignStore = ConsentStore()..grant(_receipt(), now: _grantedAt);
      final foreign = foreignStore.bindingFor(_receipt())!;
      expect(
        store.revokeForChangedConditions(
          binding: foreign,
          manifestDigest: _manifestDigest,
          termsDigest: _otherDigest,
          purpose: ConsentPurpose.translation,
          modelId: _modelId,
          capabilityId: 'translation.text',
          partyId: _partyId,
        ),
        isFalse,
      );
      // A value-equal stale binding after a same-value regrant cannot retire
      // the fresh grant, even with changed terms.
      final stale = binding;
      store.grant(_receipt(), now: _grantedAt);
      expect(stale.isCurrent, isFalse);
      final fresh = store.bindingFor(_receipt())!;
      expect(fresh.isCurrent, isTrue);
      expect(
        store.revokeForChangedConditions(
          binding: stale,
          manifestDigest: _manifestDigest,
          termsDigest: _otherDigest,
          purpose: ConsentPurpose.translation,
          modelId: _modelId,
          capabilityId: 'translation.text',
          partyId: _partyId,
        ),
        isFalse,
      );
      // A revoked binding is no longer current and cannot retire.
      final revokedStore = ConsentStore()..grant(_receipt(), now: _grantedAt);
      final revokedBinding = revokedStore.bindingFor(_receipt())!;
      expect(revokedStore.revoke('receipt-1'), isTrue);
      expect(revokedBinding.isCurrent, isFalse);
      expect(
        revokedStore.revokeForChangedConditions(
          binding: revokedBinding,
          manifestDigest: _manifestDigest,
          termsDigest: _otherDigest,
          purpose: ConsentPurpose.translation,
          modelId: _modelId,
          capabilityId: 'translation.text',
          partyId: _partyId,
        ),
        isFalse,
      );
      expect(
        store
            .activeFor(
              _manifestDigest,
              _termsDigest,
              ConsentPurpose.translation,
              'translation.text',
              _modelId,
              _partyId,
            )
            ?.id,
        'receipt-1',
      );
      expect(store.receipts.single.revoked, isFalse);
    },
  );

  test(
    'malformed current bindings are rejected before no-op retirement exits',
    () {
      final receipt = _receipt();
      final store = ConsentStore()..grant(receipt, now: _grantedAt);
      final binding = store.bindingFor(receipt)!;
      final foreignStore = ConsentStore()..grant(_receipt(), now: _grantedAt);
      final foreign = foreignStore.bindingFor(_receipt())!;
      final staleStore = ConsentStore()..grant(_receipt(), now: _grantedAt);
      final stale = staleStore.bindingFor(_receipt())!;
      staleStore.grant(_receipt(), now: _grantedAt);
      assert(stale.isCurrent == false);

      void expectMalformed(
        ConsentGrantBinding grant, {
        ConsentStore? target,
        String? manifestDigest,
        String? termsDigest,
        String? modelId,
        String? capabilityId,
        String? partyId,
      }) {
        final targetStore = target ?? store;
        expect(
          () => targetStore.revokeForChangedConditions(
            binding: grant,
            manifestDigest: manifestDigest ?? _manifestDigest,
            termsDigest: termsDigest ?? _termsDigest,
            purpose: ConsentPurpose.translation,
            modelId: modelId ?? _modelId,
            capabilityId: capabilityId ?? 'translation.text',
            partyId: partyId ?? _partyId,
          ),
          throwsA(isA<ArgumentError>()),
        );
      }

      expectMalformed(foreign, manifestDigest: 'invalid');
      expectMalformed(foreign, termsDigest: 'invalid');
      expectMalformed(foreign, modelId: 'Invalid-model');
      expectMalformed(foreign, capabilityId: 'Invalid-capability');
      expectMalformed(foreign, partyId: 'Invalid-party');
      // Stale bindings still validate before returning a no-op; malformed
      // current input must fail closed even when the binding is stale.
      expectMalformed(stale, target: staleStore, manifestDigest: 'invalid');
      // The current binding also validates before any retirement check.
      expectMalformed(binding, manifestDigest: 'invalid');

      expect(binding.isCurrent, isTrue);
      expect(foreign.isCurrent, isTrue);
      expect(store.receipts, [receipt]);
    },
  );

  test(
    'changed-condition retirement affects only the exact stored receipt',
    () {
      final translation = _receipt(id: 'translation-receipt');
      final ocr = _receipt(
        id: 'ocr-receipt',
        purpose: ConsentPurpose.ocr,
        capabilityIds: {'ocr.text'},
      );
      final store = ConsentStore()
        ..grant(translation, now: translation.grantedAt)
        ..grant(ocr, now: ocr.grantedAt);

      final translationBinding = store.bindingFor(translation)!;
      expect(
        store.revokeForChangedConditions(
          binding: translationBinding,
          manifestDigest: _manifestDigest,
          termsDigest: _otherDigest,
          purpose: ConsentPurpose.translation,
          modelId: _modelId,
          capabilityId: 'translation.text',
          partyId: _partyId,
        ),
        isTrue,
      );
      expect(store.receipts.map((receipt) => receipt.id), [
        'translation-receipt',
        'ocr-receipt',
      ]);
      expect(store.receipts.first.revoked, isTrue);
      expect(store.receipts.last.revoked, isFalse);
      expect(
        store
            .activeFor(
              _manifestDigest,
              _termsDigest,
              ConsentPurpose.ocr,
              'ocr.text',
              _modelId,
              _partyId,
            )
            ?.id,
        'ocr-receipt',
      );
    },
  );

  test('classification ignores later caller collection mutation', () {
    final ids = <String>{'translation.text'};
    final receipt = ConsentReceipt(
      id: 'receipt-1',
      manifestDigest: _manifestDigest,
      termsDigest: _termsDigest,
      purpose: ConsentPurpose.translation,
      scope: ConsentScope(modelId: _modelId, capabilityIds: ids),
      partyId: _partyId,
      grantedAt: _grantedAt,
    );
    final store = ConsentStore()..grant(receipt, now: receipt.grantedAt);

    ids.add('ocr.text');
    final report = classifyConsentChange(
      priorReceipt: receipt,
      manifestDigest: _otherDigest,
      termsDigest: _otherDigest,
      purpose: ConsentPurpose.ocr,
      modelId: _modelId,
      capabilityId: 'ocr.text',
      partyId: _partyId,
    );

    expect(report.requiresNewConsent, isTrue);
    expect(report.changedBindings, <ConsentBindingChange>{
      ConsentBindingChange.manifest,
      ConsentBindingChange.terms,
      ConsentBindingChange.purpose,
      ConsentBindingChange.capability,
    });
    final binding = store.bindingFor(receipt)!;
    // The manifest/terms change arrives with a different purpose and an
    // uncovered capability, so the stored receipt is preserved: the new use
    // needs fresh consent while the original scope keeps its coverage.
    expect(
      store.revokeForChangedConditions(
        binding: binding,
        manifestDigest: _otherDigest,
        termsDigest: _otherDigest,
        purpose: ConsentPurpose.ocr,
        modelId: _modelId,
        capabilityId: 'ocr.text',
        partyId: _partyId,
      ),
      isFalse,
    );
    expect(store.receipts.single.revoked, isFalse);
    expect(
      store.activeFor(
        _manifestDigest,
        _termsDigest,
        ConsentPurpose.translation,
        'translation.text',
        _modelId,
        _partyId,
      ),
      isNotNull,
    );
    expect(
      store.activeFor(
        _otherDigest,
        _otherDigest,
        ConsentPurpose.ocr,
        'ocr.text',
        _modelId,
        _partyId,
      ),
      isNull,
    );
  });
  test('a receipt for another party is never coverage', () {
    final store = ConsentStore()..grant(_receipt(), now: _grantedAt);

    // Every other binding matches: only the party differs.
    expect(
      store.activeFor(
        _manifestDigest,
        _termsDigest,
        ConsentPurpose.translation,
        'translation.text',
        _modelId,
        _otherPartyId,
      ),
      isNull,
    );
    expect(
      store.isAuthorized(
        _reviewed,
        ConsentPurpose.translation,
        'translation.text',
        _otherPartyId,
        now: _grantedAt,
      ),
      isFalse,
    );
    expect(
      () => store.activeFor(
        _manifestDigest,
        _termsDigest,
        ConsentPurpose.translation,
        'translation.text',
        _modelId,
        'Other.Party',
      ),
      throwsArgumentError,
    );

    // The same receipt is active for the party it was granted for.
    expect(
      store
          .activeFor(
            _manifestDigest,
            _termsDigest,
            ConsentPurpose.translation,
            'translation.text',
            _modelId,
            _partyId,
          )
          ?.id,
      'receipt-1',
    );
    expect(
      store.isAuthorized(
        _reviewed,
        ConsentPurpose.translation,
        'translation.text',
        _partyId,
        now: _grantedAt,
      ),
      isTrue,
    );
  });

  test('receipts for different parties coexist without superseding', () {
    final store = ConsentStore()
      ..grant(_receipt(id: 'receipt-1'), now: _grantedAt)
      ..grant(
        _receipt(id: 'receipt-2', partyId: _otherPartyId),
        now: _grantedAt,
      );

    expect(store.receipts.where((receipt) => !receipt.revoked), hasLength(2));
    expect(
      store
          .activeFor(
            _manifestDigest,
            _termsDigest,
            ConsentPurpose.translation,
            'translation.text',
            _modelId,
            _partyId,
          )
          ?.id,
      'receipt-1',
    );
    expect(
      store
          .activeFor(
            _manifestDigest,
            _termsDigest,
            ConsentPurpose.translation,
            'translation.text',
            _modelId,
            _otherPartyId,
          )
          ?.id,
      'receipt-2',
    );

    // Same-party re-grant still supersedes only that party's binding.
    store.grant(_receipt(id: 'receipt-3'), now: _grantedAt);
    expect(store.receipts.where((receipt) => !receipt.revoked), hasLength(2));
    expect(
      store.receipts.firstWhere((r) => r.id == 'receipt-1').revoked,
      isTrue,
    );
    expect(
      store.receipts.firstWhere((r) => r.id == 'receipt-2').revoked,
      isFalse,
    );
  });

  test('a changed party is reported but preserves the stored receipt', () {
    final store = ConsentStore()..grant(_receipt(), now: _grantedAt);
    final changed = _classify(partyId: _otherPartyId);

    expect(changed.changedBindings, {ConsentBindingChange.party});
    expect(changed.partyChanged, isTrue);
    expect(changed.requiresNewConsent, isTrue);

    final binding = store.bindingFor(_receipt())!;
    // A bare party switch is not a changed-conditions retirement: the new
    // party still needs fresh consent while the original receipt keeps its
    // exact-scope coverage.
    expect(
      store.revokeForChangedConditions(
        binding: binding,
        manifestDigest: _manifestDigest,
        termsDigest: _termsDigest,
        purpose: ConsentPurpose.translation,
        modelId: _modelId,
        capabilityId: 'translation.text',
        partyId: _otherPartyId,
      ),
      isFalse,
    );
    expect(store.receipts.single.revoked, isFalse);
    expect(
      store.activeFor(
        _manifestDigest,
        _termsDigest,
        ConsentPurpose.translation,
        'translation.text',
        _modelId,
        _partyId,
      ),
      isNotNull,
    );
    expect(
      store.isAuthorized(
        _reviewed,
        ConsentPurpose.translation,
        'translation.text',
        _partyId,
        now: _grantedAt,
      ),
      isTrue,
    );
    expect(
      store.activeFor(
        _manifestDigest,
        _termsDigest,
        ConsentPurpose.translation,
        'translation.text',
        _modelId,
        _otherPartyId,
      ),
      isNull,
    );
    expect(
      store.isAuthorized(
        _reviewed,
        ConsentPurpose.translation,
        'translation.text',
        _otherPartyId,
        now: _grantedAt,
      ),
      isFalse,
    );
  });

  test('a stale presentation does not retire a fresh grant when declarations match', () {
    final store = ConsentStore()..grant(_receipt(), now: _grantedAt);
    // Presentation computed while terms differed; it is never consulted
    // at the mutation boundary.
    expect(_classify(termsDigest: _otherDigest).requiresNewConsent, isTrue);
    final firstBinding = store.bindingFor(_receipt())!;
    expect(firstBinding.isCurrent, isTrue);

    // Declarations revert to the receipt's digests and the same receipt
    // value is granted again, establishing a fresh grant token.
    store.grant(_receipt(), now: _grantedAt);
    expect(firstBinding.isCurrent, isFalse);
    final freshBinding = store.bindingFor(_receipt())!;
    expect(freshBinding.isCurrent, isTrue);

    // A value-equal stale binding cannot retire the fresh grant even when
    // the current terms differ (grant-generation race fix).
    expect(
      store.revokeForChangedConditions(
        binding: firstBinding,
        manifestDigest: _manifestDigest,
        termsDigest: _otherDigest,
        purpose: ConsentPurpose.translation,
        modelId: _modelId,
        capabilityId: 'translation.text',
        partyId: _partyId,
      ),
      isFalse,
    );
    expect(store.receipts.single.revoked, isFalse);
    expect(freshBinding.isCurrent, isTrue);

    // Mutation recomputes from the currently supplied matching declarations,
    // so the stale changed-terms presentation cannot retire the fresh grant.
    expect(
      store.revokeForChangedConditions(
        binding: freshBinding,
        manifestDigest: _manifestDigest,
        termsDigest: _termsDigest,
        purpose: ConsentPurpose.translation,
        modelId: _modelId,
        capabilityId: 'translation.text',
        partyId: _partyId,
      ),
      isFalse,
    );
    expect(store.receipts.single.revoked, isFalse);
    expect(freshBinding.isCurrent, isTrue);
    expect(
      store.activeFor(
        _manifestDigest,
        _termsDigest,
        ConsentPurpose.translation,
        'translation.text',
        _modelId,
        _partyId,
      ),
      isNotNull,
    );

    // The same fresh grant still retires when current declarations differ.
    expect(
      store.revokeForChangedConditions(
        binding: freshBinding,
        manifestDigest: _manifestDigest,
        termsDigest: _otherDigest,
        purpose: ConsentPurpose.translation,
        modelId: _modelId,
        capabilityId: 'translation.text',
        partyId: _partyId,
      ),
      isTrue,
    );
    expect(store.receipts.single.revoked, isTrue);
    expect(freshBinding.isCurrent, isFalse);
  });

  test('context switches preserve the stored receipt while failing closed', () {
    bool preserved({
      ConsentPurpose? purpose,
      String? modelId,
      String? capabilityId,
      String? partyId,
      String? manifestDigest,
      String? termsDigest,
    }) {
      final store = ConsentStore()..grant(_receipt(), now: _grantedAt);
      final prior = _receipt();
      final binding = store.bindingFor(prior)!;
      final report = classifyConsentChange(
        priorReceipt: prior,
        manifestDigest: manifestDigest ?? prior.manifestDigest,
        termsDigest: termsDigest ?? prior.termsDigest,
        purpose: purpose ?? prior.purpose,
        modelId: modelId ?? prior.scope.modelId,
        capabilityId: capabilityId ?? prior.scope.capabilityIds.first,
        partyId: partyId ?? prior.partyId,
      );
      expect(report.requiresNewConsent, isTrue);
      final retired = store.revokeForChangedConditions(
        binding: binding,
        manifestDigest: manifestDigest ?? prior.manifestDigest,
        termsDigest: termsDigest ?? prior.termsDigest,
        purpose: purpose ?? prior.purpose,
        modelId: modelId ?? prior.scope.modelId,
        capabilityId: capabilityId ?? prior.scope.capabilityIds.first,
        partyId: partyId ?? prior.partyId,
      );
      expect(retired, isFalse);
      expect(store.receipts.single.revoked, isFalse);
      // The original exact-scope consent is untouched.
      expect(
        store.activeFor(
          _manifestDigest,
          _termsDigest,
          ConsentPurpose.translation,
          'translation.text',
          _modelId,
          _partyId,
        ),
        isNotNull,
      );
      return true;
    }

    // An OCR request outside a translation.text receipt scope: activeFor
    // already denies it, so no retirement is needed to fail closed.
    expect(
      classifyConsentChange(
        priorReceipt: _receipt(),
        manifestDigest: _manifestDigest,
        termsDigest: _termsDigest,
        purpose: ConsentPurpose.translation,
        modelId: _modelId,
        capabilityId: 'ocr.text',
        partyId: _partyId,
      ).changedBindings,
      {ConsentBindingChange.capability},
    );
    preserved(capabilityId: 'ocr.text');
    preserved(purpose: ConsentPurpose.ocr);
    preserved(modelId: 'other-model');
    preserved(partyId: _otherPartyId);
    // Combined digest + context changes also preserve the original receipt.
    preserved(
      manifestDigest: _otherDigest,
      termsDigest: _otherDigest,
      purpose: ConsentPurpose.ocr,
      capabilityId: 'ocr.text',
    );
    preserved(manifestDigest: _otherDigest, partyId: _otherPartyId);
  });

  test('same-context manifest and terms changes still retire the receipt', () {
    for (final (label, manifestDigest, termsDigest) in [
      ('manifest', _otherDigest, _termsDigest),
      ('terms', _manifestDigest, _otherDigest),
      ('both', _otherDigest, _otherDigest),
    ]) {
      final store = ConsentStore()..grant(_receipt(), now: _grantedAt);
      final binding = store.bindingFor(_receipt())!;
      final report = classifyConsentChange(
        priorReceipt: binding.receipt,
        manifestDigest: manifestDigest,
        termsDigest: termsDigest,
        purpose: ConsentPurpose.translation,
        modelId: _modelId,
        capabilityId: 'translation.text',
        partyId: _partyId,
      );
      expect(report.requiresNewConsent, isTrue, reason: label);
      expect(
        store.revokeForChangedConditions(
          binding: binding,
          manifestDigest: manifestDigest,
          termsDigest: termsDigest,
          purpose: ConsentPurpose.translation,
          modelId: _modelId,
          capabilityId: 'translation.text',
          partyId: _partyId,
        ),
        isTrue,
        reason: label,
      );
      expect(store.receipts.single.revoked, isTrue, reason: label);
      expect(
        store.activeFor(
          _manifestDigest,
          _termsDigest,
          ConsentPurpose.translation,
          'translation.text',
          _modelId,
          _partyId,
        ),
        isNull,
        reason: label,
      );
    }
  });

  test('malformed current declarations throw and retire nothing', () {
    final store = ConsentStore()..grant(_receipt(), now: _grantedAt);
    final binding = store.bindingFor(_receipt())!;

    expect(
      () => store.revokeForChangedConditions(
        binding: binding,
        manifestDigest: 'A' * 64,
        termsDigest: _termsDigest,
        purpose: ConsentPurpose.translation,
        modelId: _modelId,
        capabilityId: 'translation.text',
        partyId: _partyId,
      ),
      throwsArgumentError,
    );
    expect(store.receipts.single.revoked, isFalse);
    expect(
      store.activeFor(
        _manifestDigest,
        _termsDigest,
        ConsentPurpose.translation,
        'translation.text',
        _modelId,
        _partyId,
      ),
      isNotNull,
    );
  });

  test(
    'grant-generation race: stale binding cannot retire the fresh grant',
    () {
      final store = ConsentStore()..grant(_receipt(), now: _grantedAt);
      final oldBinding = store.bindingFor(_receipt())!;
      expect(oldBinding.isCurrent, isTrue);

      // Same receipt value granted again establishes a fresh grant token.
      store.grant(_receipt(), now: _grantedAt);
      expect(oldBinding.isCurrent, isFalse);
      final freshBinding = store.bindingFor(_receipt())!;
      expect(freshBinding.isCurrent, isTrue);
      expect(identical(oldBinding.receipt, freshBinding.receipt), isFalse);

      // The stale value-equal binding cannot retire the fresh grant even
      // when the current terms differ.
      expect(
        store.revokeForChangedConditions(
          binding: oldBinding,
          manifestDigest: _manifestDigest,
          termsDigest: _otherDigest,
          purpose: ConsentPurpose.translation,
          modelId: _modelId,
          capabilityId: 'translation.text',
          partyId: _partyId,
        ),
        isFalse,
      );
      expect(store.receipts.single.revoked, isFalse);
      expect(freshBinding.isCurrent, isTrue);

      // The current binding still retires the same-context terms change.
      expect(
        store.revokeForChangedConditions(
          binding: freshBinding,
          manifestDigest: _manifestDigest,
          termsDigest: _otherDigest,
          purpose: ConsentPurpose.translation,
          modelId: _modelId,
          capabilityId: 'translation.text',
          partyId: _partyId,
        ),
        isTrue,
      );
      expect(store.receipts.single.revoked, isTrue);
      expect(freshBinding.isCurrent, isFalse);
    },
  );

  test('foreign-store binding cannot retire this store receipt', () {
    final store = ConsentStore()..grant(_receipt(), now: _grantedAt);
    final other = ConsentStore()..grant(_receipt(), now: _grantedAt);
    final foreign = other.bindingFor(_receipt())!;
    expect(foreign.isCurrent, isTrue);

    // Same receipt value but issued by another store: no mutation even with
    // changed current terms.
    expect(
      store.revokeForChangedConditions(
        binding: foreign,
        manifestDigest: _manifestDigest,
        termsDigest: _otherDigest,
        purpose: ConsentPurpose.translation,
        modelId: _modelId,
        capabilityId: 'translation.text',
        partyId: _partyId,
      ),
      isFalse,
    );
    expect(store.receipts.single.revoked, isFalse);
    expect(store.bindingFor(_receipt())!.isCurrent, isTrue);

    // Malformed declarations still throw for a foreign binding.
    expect(
      () => store.revokeForChangedConditions(
        binding: foreign,
        manifestDigest: 'invalid',
        termsDigest: _termsDigest,
        purpose: ConsentPurpose.translation,
        modelId: _modelId,
        capabilityId: 'translation.text',
        partyId: _partyId,
      ),
      throwsA(isA<ArgumentError>()),
    );
    expect(store.receipts.single.revoked, isFalse);

    // The local current binding still retires the same-context change.
    final local = store.bindingFor(_receipt())!;
    expect(
      store.revokeForChangedConditions(
        binding: local,
        manifestDigest: _otherDigest,
        termsDigest: _termsDigest,
        purpose: ConsentPurpose.translation,
        modelId: _modelId,
        capabilityId: 'translation.text',
        partyId: _partyId,
      ),
      isTrue,
    );
    expect(store.receipts.single.revoked, isTrue);
  });

  test('binding context switch is a no-op and unrelated coverage survives', () {
    final translation = _receipt(id: 'translation-receipt');
    final unrelated = _receipt(
      id: 'unrelated-receipt',
      manifestDigest: _otherDigest,
      termsDigest: _otherDigest,
      purpose: ConsentPurpose.ocr,
      modelId: 'other-model',
      capabilityIds: {'ocr.text'},
    );
    final store = ConsentStore()
      ..grant(translation, now: translation.grantedAt)
      ..grant(unrelated, now: unrelated.grantedAt);
    final translationBinding = store.bindingFor(translation)!;
    final unrelatedBinding = store.bindingFor(unrelated)!;

    // A bare capability switch in the same store never retires.
    expect(
      store.revokeForChangedConditions(
        binding: translationBinding,
        manifestDigest: _manifestDigest,
        termsDigest: _termsDigest,
        purpose: ConsentPurpose.translation,
        modelId: _modelId,
        capabilityId: 'ocr.text',
        partyId: _partyId,
      ),
      isFalse,
    );
    // A bare party switch never retires either.
    expect(
      store.revokeForChangedConditions(
        binding: translationBinding,
        manifestDigest: _manifestDigest,
        termsDigest: _termsDigest,
        purpose: ConsentPurpose.translation,
        modelId: _modelId,
        capabilityId: 'translation.text',
        partyId: _otherPartyId,
      ),
      isFalse,
    );
    expect(store.receipts.map((receipt) => receipt.revoked), [false, false]);
    expect(translationBinding.isCurrent, isTrue);
    expect(unrelatedBinding.isCurrent, isTrue);

    // Malformed declarations still throw for the current binding.
    expect(
      () => store.revokeForChangedConditions(
        binding: translationBinding,
        manifestDigest: 'invalid',
        termsDigest: _termsDigest,
        purpose: ConsentPurpose.translation,
        modelId: _modelId,
        capabilityId: 'translation.text',
        partyId: _partyId,
      ),
      throwsA(isA<ArgumentError>()),
    );

    // Unrelated receipt coverage survives the no-ops.
    expect(
      store
          .activeFor(
            _otherDigest,
            _otherDigest,
            ConsentPurpose.ocr,
            'ocr.text',
            'other-model',
            _partyId,
          )
          ?.id,
      'unrelated-receipt',
    );
    expect(
      store
          .activeFor(
            _manifestDigest,
            _termsDigest,
            ConsentPurpose.translation,
            'translation.text',
            _modelId,
            _partyId,
          )
          ?.id,
      'translation-receipt',
    );
  });
}
