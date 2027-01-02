import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kotoha/android_local_translation.dart';
import 'package:kotoha/consent_store.dart';
import 'package:kotoha/editor_config.dart'
    show resourceModelRetentionBudgetBytes;
import 'package:kotoha/execution_plan.dart';
import 'package:kotoha/local_translation.dart';
import 'package:kotoha/model_registry.dart';
import 'package:kotoha/model_runtime_grant.dart';
import 'package:kotoha/model_terms_import.dart';
import 'package:kotoha/model_use_gate.dart';
import 'package:kotoha/resource_controller.dart';
import 'package:kotoha/src/translation_prompting.dart';
import 'package:kotoha/workspace.dart';

import 'support/synthetic_model_package.dart';

final class _RejectingPrompting implements TranslationPrompting {
  const _RejectingPrompting();

  @override
  bool acceptsLanguagePair(String sourceLanguage, String targetLanguage) =>
      true;

  @override
  String Function(String text) prepare({
    required String sourceLanguage,
    required String targetLanguage,
    String? form,
    String? context,
    List<PromptTerm> glossary = const [],
    List<PromptExchange> history = const [],
  }) => throw ArgumentError('synthetic prompt refusal');

  @override
  List<String> get stopStrings => const [];

  @override
  String parse(String output) => output;
}

// Composition tests at the method-channel boundary, like
// job_lifecycle_test: the channel fake stands in for the device runtime
// whose real inference is proven by the retained emulator evidence, so
// these tests assert grant/admission/prompt composition only.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late EphemeralModelAuthorization authorization;
  late DateTime now;

  setUpAll(() async {
    authorization = await acceptSyntheticModel(
      modelId: 'plamo-3-translate-0.8b',
    );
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

  const channel = MethodChannel('org.kotoha/local_translation_runtime');
  const inputSnapshot =
      '0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef';
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  LocalTranslation syntheticService([
    TranslationPrompting prompting = const PlamoPrompting(),
  ]) => LocalTranslation(
    consumer: AndroidLocalTranslation(channel: channel),
    promptPolicy: {
      (authorization.provenance, authorization.manifestDigest, 'de', 'ar'):
          prompting,
    },
  );

  AndroidLocalTranslationJob start(
    LocalTranslation service, {
    ConsentStore? consentsOverride,
    ModelRegistry? registryOverride,
    String sourceText = 'Hallo Welt.',
    String inputSnapshotForTest = inputSnapshot,
    GenerationBudget? generationBudget,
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
    generationBudget: generationBudget,
    context: 'A greeting to a neighbour.',
    glossary: glossary,
    history: history,
  );

  test('resource observation preserves pressure and unknown signals', () async {
    messenger.setMockMethodCallHandler(channel, (call) async {
      expect(call.method, 'resourceObservation');
      return {
        'systemLowMemory': true,
        'powerSaveMode': false,
        'thermalStatus': 'severe',
      };
    });
    final observation = await syntheticService().observeResources();
    expect(observation.systemLowMemory, isTrue);
    expect(observation.power, AdvisoryPower.normal);
    expect(observation.thermal, AdvisoryThermal.severe);

    messenger.setMockMethodCallHandler(channel, (call) async {
      return {
        'systemLowMemory': 'unknown',
        'powerSaveMode': 1,
        'thermalStatus': 'future-status',
      };
    });
    final unknown = await syntheticService().observeResources();
    expect(unknown.systemLowMemory, isNull);
    expect(unknown.power, AdvisoryPower.unknown);
    expect(unknown.thermal, AdvisoryThermal.unknown);

    messenger.setMockMethodCallHandler(
      channel,
      (call) async => throw MissingPluginException(),
    );
    final unavailable = await syntheticService().observeResources();
    expect(unavailable, const ResourceObservation());
  });

  test('composes grant, adapter prompting and reference material', () async {
    MethodCall? captured;
    messenger.setMockMethodCallHandler(channel, (call) async {
      captured = call;
      return [Uint8List.fromList(utf8.encode('مرحباً بالعالم'))];
    });
    final service = syntheticService();
    final job = start(
      service,
      glossary: const [(source: 'Hallo', target: 'مرحباً')],
      history: const [
        PromptExchange(sourceText: 'Guten Morgen.', translation: 'صباح الخير'),
      ],
    );
    expect(await job.result, 'مرحباً بالعالم');
    expect(job.lifecycle.isTerminal, isTrue);

    final segment = ((captured!.arguments['segments'] as List).single as Map);
    final prompt = utf8.decode(segment['promptUtf8'] as Uint8List);
    expect(prompt, contains('Hallo Welt.'));
    expect(prompt, contains('Hallo'));
    expect(prompt, contains('مرحباً'));
    expect(prompt, contains('A greeting to a neighbour.'));
    expect(prompt, contains('Guten Morgen.'));
    expect(prompt, contains('صباح الخير'));
    expect(segment['sourceLanguage'], 'de');
    // The caller's snapshot id reaches the native request unchanged.
    expect(segment['inputSnapshot'], inputSnapshot);
    expect(segment['targetLanguage'], 'ar');
    expect(segment['sourceText'], 'Hallo Welt.');
  });

  test('generation budgets require positive 32-bit policy values', () {
    void reject({
      int maxPromptTokens = 2048,
      int minimumOutputTokens = 128,
      int outputTokensPerPromptToken = 8,
    }) {
      expect(
        () => GenerationBudget(
          maxPromptTokens: maxPromptTokens,
          minimumOutputTokens: minimumOutputTokens,
          outputTokensPerPromptToken: outputTokensPerPromptToken,
        ),
        throwsArgumentError,
      );
    }

    reject(maxPromptTokens: 0);
    reject(minimumOutputTokens: 0);
    reject(outputTokensPerPromptToken: 0);
    reject(maxPromptTokens: 0x80000000);
  });

  test('uses the build-configured generation budget for a job', () async {
    MethodCall? captured;
    messenger.setMockMethodCallHandler(channel, (call) async {
      captured = call;
      return [Uint8List.fromList(utf8.encode('ok'))];
    });
    final service = syntheticService();
    await start(service).result;

    expect(
      captured!.arguments['generationBudget'],
      GenerationBudget.fromEnvironment().toNativeRequest(),
    );
    expect(
      captured!.arguments['modelRetentionBudgetBytes'],
      resourceModelRetentionBudgetBytes,
    );
  });

  test(
    'resident model release is forwarded and teardown errors propagate',
    () async {
      var calls = 0;
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls++;
        expect(call.method, 'releaseResidentModel');
        return null;
      });
      await syntheticService().releaseResidentModel();
      expect(calls, 1);

      messenger.setMockMethodCallHandler(channel, (call) async {
        throw PlatformException(code: 'native_teardown_failed');
      });
      await expectLater(
        syntheticService().releaseResidentModel(),
        throwsA(isA<PlatformException>()),
      );
    },
  );

  test(
    'caller snapshot ids pass through per dispatch, never derived',
    () async {
      final snapshots = <Object?>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        final segment = (call.arguments['segments'] as List).single as Map;
        snapshots.add(segment['inputSnapshot']);
        return [Uint8List.fromList(utf8.encode('ok'))];
      });
      final service = syntheticService();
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

  test('batch composes multiple chunks in one runtime operation', () async {
    final calls = <MethodCall>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      final segments = call.arguments['segments'] as List;
      return [
        for (var i = 0; i < segments.length; i++)
          Uint8List.fromList(utf8.encode('Teil ${i + 1}')),
      ];
    });
    final reg = registry();
    final budget = GenerationBudget(
      maxPromptTokens: 4096,
      minimumOutputTokens: 96,
      outputTokensPerPromptToken: 6,
    );
    final service = syntheticService();
    final job = service.translateBatch(
      consents: consents(),
      registry: reg,
      authorization: authorization,
      request: request(),
      now: now,
      input: TranslationBatchInput(const [
        (text: 'Hallo Welt.', separatorAfter: ''),
        (text: 'Guten Morgen.', separatorAfter: ''),
      ]),
      inputSnapshot: inputSnapshot,
      context: 'A greeting to a neighbour.',
      glossary: const [(source: 'welt', target: 'العالم')],
      generationBudget: budget,
    );
    expect(job.lifecycle.holdsLease, isTrue);
    expect(reg.leaseCount(authorization.manifestDigest), 1);
    expect(await job.result, ['Teil 1', 'Teil 2']);
    expect(job.lifecycle.holdsLease, isFalse);
    expect(reg.leaseCount(authorization.manifestDigest), 0);
    expect(calls, hasLength(1));
    expect(calls.single.method, 'translate');
    expect(calls.single.arguments['provenance'], 'deployment_signed');
    expect(
      calls.single.arguments['generationBudget'],
      budget.toNativeRequest(),
    );
    final segments = calls.single.arguments['segments'] as List;
    expect(segments, hasLength(2));
    for (var i = 0; i < segments.length; i++) {
      final segment = segments[i] as Map;
      expect(segment['sourceText'], ['Hallo Welt.', 'Guten Morgen.'][i]);
      expect(segment['inputSnapshot'], inputSnapshot);
      expect(segment['sourceLanguage'], 'de');
      expect(segment['targetLanguage'], 'ar');
      final prompt = utf8.decode(segment['promptUtf8'] as Uint8List);
      expect(prompt, contains(['Hallo Welt.', 'Guten Morgen.'][i]));
      expect(prompt.contains('العالم'), i == 0);
    }
  });

  group('translationChunkParts', () {
    String reconstruct(Iterable<TranslationChunk> parts) =>
        parts.map((p) => '${p.text}${p.separatorAfter}').join();

    test('short source is a single chunk', () {
      final content = translationContent('\t \u0301Hallo Welt.\r\n');
      expect(content.current, ' \u0301Hallo Welt.');
      expect(translationChunkParts('Hallo Welt.'), [
        (text: 'Hallo Welt.', separatorAfter: ''),
      ]);
      expect(translationChunkParts(''), [(text: '', separatorAfter: '')]);
    });

    test('packs paragraphs and preserves blank-line separators', () {
      final source = List.filled(4, 'a' * 40).join('\n\n');
      final parts = translationChunkParts(source, maxCodeUnits: 100);
      expect(reconstruct(parts), source);
      for (final part in parts) {
        expect(part.text.length, lessThanOrEqualTo(100));
      }
      expect(parts.map((p) => p.separatorAfter), containsAllInOrder(['\n\n']));
    });

    test('cuts an oversized paragraph at sentence boundaries', () {
      final source = 'Hallo Welt. ' * 30;
      final parts = translationChunkParts(source, maxCodeUnits: 100);
      expect(parts.length, greaterThan(1));
      expect(reconstruct(parts), source);
      for (final part in parts) {
        expect(part.text.length, lessThanOrEqualTo(100));
        expect(part.text.trim(), endsWith('.'));
      }
    });

    test('prefers complete amounts and unspaced Japanese sentences', () {
      expect(translationChunkParts('Pay 12.50 today', maxCodeUnits: 9).first, (
        text: 'Pay 12.50',
        separatorAfter: ' ',
      ));
      expect(
        translationChunkParts('本日。明日も', maxCodeUnits: 4).first.text,
        '本日。',
      );
    });

    test('keeps words, CRLF and marked punctuation intact at cuts', () {
      const source = 'one  two three\r\na!\u0301bbbbbb';
      final parts = translationChunkParts(source, maxCodeUnits: 6);
      expect(reconstruct(parts), source);
      expect(parts.take(3), [
        (text: 'one', separatorAfter: '  '),
        (text: 'two', separatorAfter: ' '),
        (text: 'three', separatorAfter: '\r\n'),
      ]);
      expect(parts.elementAt(3).text, startsWith('a!\u0301'));
    });

    test('hard cut never splits a surrogate pair', () {
      final source = '${'a' * 99}😀${'b' * 50}';
      final parts = translationChunkParts(source, maxCodeUnits: 100);
      expect(parts.first.text, 'a' * 99);
      expect(reconstruct(parts), source);
    });

    test('hard cut never splits a combining sequence', () {
      final source = 'e\u0301' * 80;
      final parts = translationChunkParts(source, maxCodeUnits: 100);
      expect(parts.first.text.length, 100);
      expect(parts.first.text, endsWith('\u0301'));
      expect(parts.elementAt(1).text, startsWith('e'));
      expect(reconstruct(parts), source);
    });
  });

  group('halvedChunk', () {
    test('splits a chunk into reconstructing halves', () {
      const chunk = (text: 'Hallo Welt.', separatorAfter: '\n\n');
      final halves = halvedChunk(chunk)!;
      expect(halves.length, 2);
      expect(
        halves.map((p) => '${p.text}${p.separatorAfter}').join(),
        'Hallo Welt.\n\n',
      );
      expect(halves.last.separatorAfter, '\n\n');
    });

    test('single grapheme cannot be split', () {
      expect(halvedChunk((text: 'a', separatorAfter: '')), isNull);
      expect(halvedChunk((text: '😀', separatorAfter: '')), isNull);
    });
  });

  test('only the exact deployed package and direction can dispatch', () {
    final reg = registry();
    final service = LocalTranslation(
      consumer: AndroidLocalTranslation(channel: channel),
      promptPolicy: {
        ...userLocalPlamoPrompts,
        // The requested de → ar route is declared, but only its reverse
        // is deployed for this identity. Other bindings cannot enable it.
        (authorization.provenance, authorization.manifestDigest, 'ar', 'de'):
            const PlamoPrompting(),
        (
          ModelPackageProvenance.userLocal,
          authorization.manifestDigest,
          'de',
          'ar',
        ): const PlamoPrompting(),
        (authorization.provenance, userLocalPlamoManifestDigest, 'de', 'ar'):
            const PlamoPrompting(),
      },
    );
    expect(service.deployedRoutes(authorization), isEmpty);
    expect(
      service.canTranslate(
        consents: consents(),
        registry: reg,
        authorization: authorization,
        request: request(),
        now: now,
      ),
      isFalse,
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
      return [Uint8List(0)];
    });
    final service = syntheticService();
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
      return [Uint8List(0)];
    });
    final service = syntheticService(const _RejectingPrompting());
    // A prompt refusal before native claim must not leak the package pin.
    expect(
      () => start(
        service,
        registryOverride: reg,
        glossary: const [(source: 'Hallo', target: 'مرحباً')],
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
