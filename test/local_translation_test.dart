import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kotoha/android_evidence_translation.dart';
import 'package:kotoha/consent_store.dart';
import 'package:kotoha/execution_plan.dart';
import 'package:kotoha/local_translation.dart';
import 'package:kotoha/model_registry.dart';
import 'package:kotoha/model_runtime_grant.dart';
import 'package:kotoha/model_terms_import.dart';
import 'package:kotoha/model_use_gate.dart';
import 'package:kotoha/src/translation_prompting.dart';
import 'package:kotoha/workspace.dart';

import 'support/synthetic_model_package.dart';

// Composition tests at the method-channel boundary, like
// job_lifecycle_test: the channel fake stands in for the device runtime
// whose real inference is proven by the retained emulator evidence, so
// these tests assert grant/admission/prompt composition only.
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

  ConsentStore consents() => ConsentStore()
    ..grant(
      ConsentReceipt(
        id: 'runtime-use',
        manifestDigest: authorization.manifestDigest,
        termsDigest: authorization.termsDigest,
        purpose: ConsentPurpose.translation,
        scope: ConsentScope(
          modelId: authorization.modelId,
          capabilityIds: {'translation.text'},
        ),
        partyId: 'kotoha.local',
        grantedAt: DateTime.utc(2026, 1, 1),
      ),
      now: now,
    );

  ModelRegistry registry() => ModelRegistry()..install(authorization);

  const channel = MethodChannel('org.kotoha/evidence_runtime');
  const inputSnapshot =
      '0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef';
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  AndroidEvidenceTranslationJob start(
    LocalTranslation service, {
    ConsentStore? consentsOverride,
    ModelRegistry? registryOverride,
    String sourceText = 'Hallo Welt.',
    String inputSnapshotForTest = inputSnapshot,
    List<PromptTerm> glossary = const [],
    List<PromptExchange> history = const [],
  }) => service.translate(
    consents: consentsOverride ?? consents(),
    registry: registryOverride ?? registry(),
    authorization: authorization,
    request: request(),
    now: now,
    sourceText: sourceText,
    inputSnapshot: inputSnapshotForTest,
    context: 'A greeting to a neighbour.',
    glossary: glossary,
    history: history,
  );

  test('composes grant, adapter prompting and reference material', () async {
    MethodCall? captured;
    messenger.setMockMethodCallHandler(channel, (call) async {
      captured = call;
      return Uint8List.fromList(utf8.encode('مرحباً بالعالم'));
    });
    final service = LocalTranslation(
      consumer: AndroidEvidenceTranslation(channel: channel),
      promptingByModelId: {authorization.modelId: const PlamoPrompting()},
    );
    final job = start(
      service,
      glossary: const [PromptTerm(source: 'Hallo', target: 'مرحباً')],
      history: const [
        PromptExchange(sourceText: 'Guten Morgen.', translation: 'صباح الخير'),
      ],
    );
    expect(await job.result, 'مرحباً بالعالم');
    expect(job.lifecycle.isTerminal, isTrue);

    final prompt = utf8.decode(captured!.arguments['promptUtf8'] as Uint8List);
    expect(prompt, contains('Hallo Welt.'));
    expect(prompt, contains('Hallo'));
    expect(prompt, contains('مرحباً'));
    expect(prompt, contains('A greeting to a neighbour.'));
    expect(prompt, contains('Guten Morgen.'));
    expect(prompt, contains('صباح الخير'));
    expect(captured!.arguments['sourceLanguage'], 'de');
    // The caller's snapshot id reaches the native request unchanged.
    expect(captured!.arguments['inputSnapshot'], inputSnapshot);
    expect(captured!.arguments['targetLanguage'], 'ar');
  });

  test(
    'caller snapshot ids pass through per dispatch, never derived',
    () async {
      final snapshots = <Object?>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        snapshots.add(call.arguments['inputSnapshot']);
        return Uint8List.fromList(utf8.encode('ok'));
      });
      final service = LocalTranslation(
        consumer: AndroidEvidenceTranslation(channel: channel),
        promptingByModelId: {authorization.modelId: const PlamoPrompting()},
      );
      const otherSnapshot =
          'fedcba9876543210fedcba9876543210fedcba9876543210fedcba9876543210';
      // Identical text under two caller snapshots stays two identities;
      // edited text under one snapshot keeps that snapshot's id.
      await start(service).result;
      await start(service, inputSnapshotForTest: otherSnapshot).result;
      await start(
        service,
        sourceText: 'Hallo Welt!',
        inputSnapshotForTest: otherSnapshot,
      ).result;
      expect(snapshots, [inputSnapshot, otherSnapshot, otherSnapshot]);
    },
  );

  test('unregistered model prompting fails closed and releases the pin', () {
    expect(LocalTranslation().supportsModel('synthetic-model'), isFalse);
    final reg = registry();
    final service = LocalTranslation(
      consumer: AndroidEvidenceTranslation(channel: channel),
      promptingByModelId: const {},
    );
    expect(
      () => start(service, registryOverride: reg),
      throwsA(
        isA<LocalTranslationException>().having(
          (e) => e.failure,
          'failure',
          LocalTranslationFailure.unsupportedModel,
        ),
      ),
    );
    // A fresh grant can pin the same model: the refused pin did not leak.
    final grant = authorizeModelRuntimeUse(
      consents: consents(),
      registry: reg,
      authorization: authorization,
      purpose: ConsentPurpose.translation,
      capabilityId: 'translation.text',
      partyId: 'kotoha.local',
      request: request(),
      now: now,
    )..release();
    expect(grant.isOpen, isFalse);
  });

  test('missing consent reports the gate decision and never calls native', () {
    var calls = 0;
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls++;
      return Uint8List(0);
    });
    final service = LocalTranslation(
      consumer: AndroidEvidenceTranslation(channel: channel),
      promptingByModelId: {authorization.modelId: const PlamoPrompting()},
    );
    expect(
      () => start(service, consentsOverride: ConsentStore()),
      throwsA(
        isA<LocalTranslationException>()
            .having(
              (e) => e.failure,
              'failure',
              LocalTranslationFailure.notAuthorized,
            )
            .having(
              (e) => e.decision?.failures,
              'gate failures',
              contains(ModelUseGateFailure.consentMissing),
            ),
      ),
    );
    expect(calls, 0);
  });

  test('prompting refusal before claim releases the grant', () {
    final reg = registry();
    var calls = 0;
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls++;
      return Uint8List(0);
    });
    final service = LocalTranslation(
      consumer: AndroidEvidenceTranslation(channel: channel),
      promptingByModelId: {authorization.modelId: const HyMt3Prompting()},
    );
    // Hy-MT3 cannot express a glossary; the refusal must not leak the pin.
    expect(
      () => start(
        service,
        registryOverride: reg,
        glossary: const [PromptTerm(source: 'Hallo', target: 'مرحباً')],
      ),
      throwsArgumentError,
    );
    expect(calls, 0);
    final grant = authorizeModelRuntimeUse(
      consents: consents(),
      registry: reg,
      authorization: authorization,
      purpose: ConsentPurpose.translation,
      capabilityId: 'translation.text',
      partyId: 'kotoha.local',
      request: request(),
      now: now,
    )..release();
    expect(grant.isOpen, isFalse);
  });

  test('directional glossary selection respects language and script', () {
    final terms = directionalPromptTerms(
      const [
        GlossaryTerm(term: 'Hallo', rendering: 'مرحباً'),
        GlossaryTerm(
          term: 'Danke',
          rendering: 'شكراً',
          sourceLanguage: 'de',
          targetLanguage: 'ar',
        ),
        GlossaryTerm(
          term: 'Bonjour',
          rendering: 'مرحباً',
          sourceLanguage: 'fr',
          targetLanguage: 'ar',
        ),
        GlossaryTerm(
          term: 'Au revoir',
          rendering: 'إلى اللقاء',
          sourceLanguage: 'de',
          targetLanguage: 'fr',
        ),
        GlossaryTerm(term: 'Leer', rendering: ''),
      ],
      sourceLanguage: 'de-AT',
      targetLanguage: 'ar-EG',
    );
    expect(terms.map((t) => (t.source, t.target)).toList(), [
      ('Hallo', 'مرحباً'),
      ('Danke', 'شكراً'),
    ]);

    // Script is distinguished: a Hans term does not leak into a Hant
    // request, while an unscripted zh term covers either script.
    final scriptTerms = directionalPromptTerms(
      const [
        GlossaryTerm(
          term: '简体',
          rendering: 'traditional-target',
          sourceLanguage: 'zh-Hans',
          targetLanguage: 'en',
        ),
        GlossaryTerm(
          term: '通用',
          rendering: 'generic-target',
          sourceLanguage: 'zh',
          targetLanguage: 'en',
        ),
      ],
      sourceLanguage: 'zh-Hant',
      targetLanguage: 'en-US',
    );
    expect(scriptTerms.map((t) => t.source).toList(), ['通用']);
  });
}
