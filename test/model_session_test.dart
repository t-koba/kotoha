import 'package:flutter_test/flutter_test.dart';
import 'package:kotoha/consent_store.dart';
import 'package:kotoha/execution_plan.dart';
import 'package:kotoha/main.dart';
import 'package:kotoha/model_terms_import.dart';
import 'package:kotoha/model_use_gate.dart';

import 'support/synthetic_model_package.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late EphemeralModelAuthorization authorization;
  late DateTime now;

  setUpAll(() async {
    authorization = await acceptSyntheticModel();
    now = DateTime.utc(2026, 1, 1, 0, 0, 1);
  });

  PlanRequest request() => PlanRequest(
    inputType: 'text',
    outputType: 'translations',
    sourceLanguage: 'de',
    targetLanguage: 'ar',
    storageBudgetBytes: 100,
    hostBudgetBytes: 10,
    acceleratorBudgetBytes: 10,
  );

  ModelUseGateDecision gate(ModelSession session) {
    if (session.registry.lookup(authorization.manifestDigest) == null) {
      session.registry.install(authorization);
    }
    return evaluateModelUse(
      consents: session.consents,
      registry: session.registry,
      authorization: authorization,
      purpose: ConsentPurpose.translation,
      capabilityId: 'translation.text',
      partyId: 'kotoha.local',
      request: request(),
      now: now,
    );
  }

  test('no receipt exists before the distinct runtime-use grant', () {
    final session = ModelSession();
    session.grantRuntimeTranslationUse(now);
    session.authorization = authorization;
    expect(session.runtimeTranslationAllowed, isFalse);
    expect(
      gate(session).failures,
      contains(ModelUseGateFailure.consentMissing),
    );
  });

  test(
    'clearing or replacing authorization revokes its runtime receipt',
    () async {
      final session = ModelSession()..authorization = authorization;
      session.grantRuntimeTranslationUse(now);
      expect(session.runtimeTranslationAllowed, isTrue);

      session.authorization = null;
      expect(session.runtimeTranslationAllowed, isFalse);

      // Re-acceptance alone must not restore runtime permission.
      session.authorization = authorization;
      expect(session.runtimeTranslationAllowed, isFalse);

      session.grantRuntimeTranslationUse(now);
      expect(session.runtimeTranslationAllowed, isTrue);

      final other = await acceptSyntheticModel(
        terms: 'Other synthetic license',
      );
      session.authorization = other;
      expect(session.runtimeTranslationAllowed, isFalse);
    },
  );

  test('disposal revokes runtime consent without notifying listeners', () {
    final session = ModelSession()..authorization = authorization;
    session.grantRuntimeTranslationUse(now);
    var notifications = 0;
    session.addListener(() => notifications++);

    expect(session.runtimeTranslationAllowed, isTrue);
    session.dispose();

    expect(session.authorization, isNull);
    expect(session.runtimeTranslationAllowed, isFalse);
    expect(
      session.consents.activeFor(
        authorization.manifestDigest,
        authorization.termsDigest,
        ConsentPurpose.translation,
        'translation.text',
        authorization.modelId,
        'kotoha.local',
      ),
      isNull,
    );
    expect(notifications, 0);
  });

  test('grant covers the gate; revoke withdraws it; re-grant supersedes', () {
    final session = ModelSession()..authorization = authorization;

    session.grantRuntimeTranslationUse(now);
    expect(session.runtimeTranslationAllowed, isTrue);
    expect(gate(session).eligible, isTrue);

    expect(session.revokeRuntimeTranslationUse(), isTrue);
    expect(session.runtimeTranslationAllowed, isFalse);
    expect(
      gate(session).failures,
      contains(ModelUseGateFailure.consentMissing),
    );
    expect(session.revokeRuntimeTranslationUse(), isFalse);

    session.grantRuntimeTranslationUse(now);
    session.grantRuntimeTranslationUse(now);
    expect(session.runtimeTranslationAllowed, isTrue);
    expect(gate(session).eligible, isTrue);
  });
}
