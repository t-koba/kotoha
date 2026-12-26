import 'dart:async';
import 'dart:io';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kotoha/android_evidence_translation.dart';
import 'package:kotoha/src/translation_prompting.dart';
import 'package:kotoha/consent_store.dart';
import 'package:kotoha/execution_plan.dart';
import 'package:kotoha/job_lifecycle.dart';
import 'package:kotoha/model_registry.dart';
import 'package:kotoha/model_runtime_grant.dart';
import 'package:kotoha/model_use_gate.dart';
import 'package:kotoha/model_terms_import.dart';

import 'support/synthetic_model_package.dart';

void expectInvalidTransition(
  JobLifecycleFailure failure,
  void Function() action,
) {
  expect(
    action,
    throwsA(
      isA<JobLifecycleException>().having((e) => e.failure, 'failure', failure),
    ),
  );
}

// Design §10.2-§10.3: that a job never reads a file, invokes an engine or
// touches the network cannot be probed in pure Dart. The job state machine
// accepts only a runtime grant; the grant and registry modules are in-memory
// binding/lease mechanisms with no file, network, engine or persistence calls.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('job grant invariant cannot be overridden', () {
    final source = File('lib/job_lifecycle.dart').readAsStringSync();
    expect(
      source,
      matches(RegExp(r'^final class JobLifecycle\s*\{', multiLine: true)),
      reason: 'job transitions own the runtime grant-release invariant',
    );
  });

  late EphemeralModelAuthorization primary, secondary;
  late String primaryDigest, secondaryDigest;

  setUpAll(() async {
    primary = await acceptSyntheticModel();
    secondary = await acceptSyntheticModel(terms: 'Updated synthetic license');
    primaryDigest = primary.manifestDigest;
    secondaryDigest = secondary.manifestDigest;
  });

  ModelRegistry registryWithPrimary() => ModelRegistry()..install(primary);

  PlanRequest translationRequest({String targetLanguage = 'ar'}) => PlanRequest(
    inputType: 'text',
    outputType: 'translations',
    sourceLanguage: 'de',
    targetLanguage: targetLanguage,
    storageBudgetBytes: 100,
    hostBudgetBytes: 10,
    acceleratorBudgetBytes: 10,
  );

  ConsentStore consentsFor(
    EphemeralModelAuthorization authorization, {
    ConsentPurpose purpose = ConsentPurpose.translation,
    String capabilityId = 'translation.text',
    String partyId = 'kotoha.local',
  }) {
    final now = DateTime.utc(2026, 1, 1, 0, 0, 1);
    return ConsentStore()..grant(
      ConsentReceipt(
        id: 'runtime-use',
        manifestDigest: authorization.manifestDigest,
        termsDigest: authorization.termsDigest,
        purpose: purpose,
        scope: ConsentScope(
          modelId: authorization.modelId,
          capabilityIds: {capabilityId},
        ),
        partyId: partyId,
        grantedAt: DateTime.utc(2026, 1, 1),
      ),
      now: now,
    );
  }

  ModelRuntimeGrant grantFor(
    ModelRegistry registry,
    EphemeralModelAuthorization authorization, {
    ConsentStore? consents,
    PlanRequest? request,
    ConsentPurpose purpose = ConsentPurpose.translation,
    String capabilityId = 'translation.text',
    String partyId = 'kotoha.local',
  }) {
    final now = DateTime.utc(2026, 1, 1, 0, 0, 1);
    return authorizeModelRuntimeUse(
      consents:
          consents ??
          consentsFor(
            authorization,
            purpose: purpose,
            capabilityId: capabilityId,
            partyId: partyId,
          ),
      registry: registry,
      authorization: authorization,
      purpose: purpose,
      capabilityId: capabilityId,
      partyId: partyId,
      request: request ?? translationRequest(),
      now: now,
    );
  }

  const runtimeChannel = MethodChannel('org.kotoha/evidence_runtime');
  const inputSnapshot =
      '0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef';
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  tearDown(() => messenger.setMockMethodCallHandler(runtimeChannel, null));

  test('translation holds job grant until native teardown and returns memory output', () async {
    final registry = registryWithPrimary();
    final grant = grantFor(
      registry,
      primary,
      request: translationRequest(targetLanguage: 'ar'),
    );
    final reply = Completer<List<Uint8List?>>();
    final received = Completer<MethodCall>();
    messenger.setMockMethodCallHandler(runtimeChannel, (call) async {
      received.complete(call);
      expect(call.method, 'translate');
      return reply.future;
    });

    final job = AndroidEvidenceTranslation(channel: runtimeChannel).start(
      prompting: const PlamoPrompting(),
      grant: grant,
      sourceText: 'Good morning.',
      inputSnapshot: inputSnapshot,
    );
    expect(job.lifecycle.state, JobState.running);
    expect(job.lifecycle.holdsLease, isTrue);
    expect(registry.leaseCount(primaryDigest), 1);
    final call = await received.future;
    final arguments = call.arguments as Map<Object?, Object?>;
    expect(arguments['manifestDigest'], primaryDigest);
    expect(arguments['termsDigest'], primary.termsDigest);
    final segment = (arguments['segments'] as List).single as Map;
    expect(segment['inputSnapshot'], inputSnapshot);
    expect(segment['sourceText'], 'Good morning.');
    expect(segment['sourceLanguage'], 'de');
    expect(segment['targetLanguage'], 'ar');
    final prompt = utf8.decode(segment['promptUtf8'] as Uint8List);
    expect(prompt, contains('<|plamo:tag|>dataset<|plamo:msg|>translation'));
    expect(prompt, contains('<|plamo:key|>lang<|plamo:val|>ar'));
    expect(prompt, contains('Good morning.'));

    reply.complete([Uint8List.fromList(utf8.encode('おはようございます。'))]);
    expect(await job.result, 'おはようございます。');
    expect(job.lifecycle.state, JobState.succeeded);
    expect(job.lifecycle.holdsLease, isFalse);
    expect(registry.leaseCount(primaryDigest), 0);
  });

  test('PLaMo translation sends PFML3 and trims the model stop tag', () async {
    final registry = registryWithPrimary();
    final grant = grantFor(registry, primary, request: translationRequest());
    final received = Completer<MethodCall>();
    messenger.setMockMethodCallHandler(runtimeChannel, (call) async {
      received.complete(call);
      return [Uint8List.fromList(utf8.encode('おはよう。<|plamo:tag|>'))];
    });

    final job = AndroidEvidenceTranslation(channel: runtimeChannel).start(
      prompting: const PlamoPrompting(),
      grant: grant,
      sourceText: 'Good morning.',
      inputSnapshot: inputSnapshot,
    );
    final call = await received.future;
    final arguments = call.arguments as Map<Object?, Object?>;
    final segment = (arguments['segments'] as List).single as Map;
    final prompt = utf8.decode(segment['promptUtf8'] as Uint8List);
    expect(prompt, startsWith('<|plamo:tag|>dataset<|plamo:msg|>translation'));
    expect(prompt, contains('Good morning.'));
    expect(prompt, contains('<|plamo:key|>lang<|plamo:val|>de'));
    expect(prompt, contains('<|plamo:key|>lang<|plamo:val|>ar'));
    expect(arguments['stopStrings'], ['<|plamo:tag|>', '<|plamo:bos|>']);
    expect(await job.result, 'おはよう。');
  });

  test('consumer rejects NUL before claiming its runtime grant', () {
    final registry = registryWithPrimary();
    final grant = grantFor(
      registry,
      primary,
      request: translationRequest(targetLanguage: 'ar'),
    );
    expect(
      () => AndroidEvidenceTranslation(channel: runtimeChannel).start(
        prompting: const PlamoPrompting(),
        grant: grant,
        sourceText: 'before\u0000after',
        inputSnapshot: inputSnapshot,
      ),
      throwsArgumentError,
    );
    expect(grant.isOpen, isTrue);
    expect(registry.leaseCount(primaryDigest), 1);
    grant.release();
    expect(registry.leaseCount(primaryDigest), 0);
  });

  test('consumer rejects grants outside the local translation scope before claiming', () async {
    final otherCapability = await acceptSyntheticModel(
      extraTasks: [
        {
          'capability': 'ocr.text',
          'input_types': ['text'],
          'output_types': ['translations'],
          'languages': {
            'source': ['de'],
            'target': ['ar'],
            'routes': [
              {'source': 'de', 'target': 'ar', 'evidence': 'user'},
            ],
            'scripts': ['Latn'],
          },
        },
      ],
    );
    final cases = [
      (primary, ConsentPurpose.ocr, 'translation.text', 'kotoha.local'),
      (
        primary,
        ConsentPurpose.translation,
        'translation.text',
        'cloud.example',
      ),
      (otherCapability, ConsentPurpose.translation, 'ocr.text', 'kotoha.local'),
    ];
    for (final (authorization, purpose, capabilityId, partyId) in cases) {
      final registry = ModelRegistry()..install(authorization);
      final grant = grantFor(
        registry,
        authorization,
        purpose: purpose,
        capabilityId: capabilityId,
        partyId: partyId,
      );
      expect(
        () => AndroidEvidenceTranslation(channel: runtimeChannel).start(
          prompting: const PlamoPrompting(),
          grant: grant,
          sourceText: 'Good morning.',
          inputSnapshot: inputSnapshot,
        ),
        throwsArgumentError,
      );
      expect(grant.isOpen, isTrue);
      expect(registry.leaseCount(authorization.manifestDigest), 1);
      grant.release();
      expect(registry.leaseCount(authorization.manifestDigest), 0);
    }
  });

  test(
    'consumer rejects malformed input snapshot before claiming its grant',
    () {
      final registry = registryWithPrimary();
      final grant = grantFor(
        registry,
        primary,
        request: translationRequest(targetLanguage: 'ar'),
      );
      for (final invalid in [
        '',
        'A' * 64,
        'a' * 63,
        'g' * 64,
        '$inputSnapshot ',
      ]) {
        expect(
          () => AndroidEvidenceTranslation(channel: runtimeChannel).start(
            prompting: const PlamoPrompting(),
            grant: grant,
            sourceText: 'Good morning.',
            inputSnapshot: invalid,
          ),
          throwsArgumentError,
        );
      }
      expect(grant.isOpen, isTrue);
      expect(registry.leaseCount(primaryDigest), 1);
      grant.release();
      expect(registry.leaseCount(primaryDigest), 0);
    },
  );

  test(
    'a lost Stop reply keeps the model pinned and suppresses late output',
    () async {
      final registry = registryWithPrimary();
      final grant = grantFor(
        registry,
        primary,
        request: translationRequest(targetLanguage: 'ar'),
      );
      final reply = Completer<List<Uint8List?>>();
      var cancelled = false;
      messenger.setMockMethodCallHandler(runtimeChannel, (call) async {
        if (call.method == 'cancel') {
          cancelled = true;
          throw PlatformException(code: 'detached');
        }
        return reply.future;
      });

      final job = AndroidEvidenceTranslation(channel: runtimeChannel).start(
        prompting: const PlamoPrompting(),
        grant: grant,
        sourceText: 'Good morning.',
        inputSnapshot: inputSnapshot,
      );
      job.cancel();
      expect(cancelled, isTrue);
      expect(job.lifecycle.state, JobState.cancelRequested);
      expect(job.lifecycle.holdsLease, isTrue);
      reply.complete([utf8.encode('late translation')]);
      await expectLater(
        job.result,
        throwsA(isA<AndroidEvidenceTranslationCancelled>()),
      );
      expect(job.lifecycle.state, JobState.cancelled);
      expect(job.lifecycle.holdsLease, isFalse);
      expect(registry.leaseCount(primaryDigest), 0);
    },
  );

  test('native load failure releases the job grant', () async {
    final registry = registryWithPrimary();
    final grant = grantFor(
      registry,
      primary,
      request: translationRequest(targetLanguage: 'ar'),
    );
    messenger.setMockMethodCallHandler(runtimeChannel, (call) async {
      throw PlatformException(code: 'native_failure');
    });
    final job = AndroidEvidenceTranslation(channel: runtimeChannel).start(
      prompting: const PlamoPrompting(),
      grant: grant,
      sourceText: 'Good morning.',
      inputSnapshot: inputSnapshot,
    );
    await expectLater(job.result, throwsA(isA<PlatformException>()));
    expect(job.lifecycle.state, JobState.failed);
    expect(job.lifecycle.holdsLease, isFalse);
    expect(registry.leaseCount(primaryDigest), 0);
  });

  test('construction pins installed content and starts preparing', () {
    final registry = registryWithPrimary();
    final grant = grantFor(registry, primary);
    expect(grant.manifestDigest, primaryDigest);
    expect(grant.termsDigest, primary.termsDigest);
    expect(grant.modelId, primary.modelId);
    expect(grant.purpose, ConsentPurpose.translation);
    expect(grant.capabilityId, 'translation.text');
    expect(grant.partyId, 'kotoha.local');
    expect(grant.request.sourceLanguage, 'de');
    expect(grant.request.targetLanguage, 'ar');
    final job = JobLifecycle(grant);
    expect(job.state, JobState.preparing);
    expect(job.isTerminal, isFalse);
    expect(job.holdsLease, isTrue);
    expect(job.pinnedDigest, primaryDigest);
    expect(registry.leaseCount(primaryDigest), 1);
  });

  test('construction fails closed for an uninstalled digest', () {
    final registry = registryWithPrimary();
    expect(
      () => JobLifecycle(grantFor(registry, secondary)),
      throwsA(
        isA<ModelRuntimeGrantException>()
            .having(
              (e) => e.failure,
              'failure',
              ModelRuntimeGrantFailure.notAuthorized,
            )
            .having(
              (e) => e.decision?.failures,
              'gate failures',
              contains(ModelUseGateFailure.notInstalled),
            ),
      ),
    );
    expect(registry.leaseCount(primaryDigest), 0);
  });

  test('missing use consent creates no runtime lease', () {
    final registry = registryWithPrimary();
    expect(
      () => grantFor(registry, primary, consents: ConsentStore()),
      throwsA(
        isA<ModelRuntimeGrantException>()
            .having(
              (e) => e.failure,
              'failure',
              ModelRuntimeGrantFailure.notAuthorized,
            )
            .having(
              (e) => e.decision?.failures,
              'gate failures',
              contains(ModelUseGateFailure.consentMissing),
            ),
      ),
    );
    expect(registry.leaseCount(primaryDigest), 0);
  });

  test(
    'withdrawn use consent blocks starting and keeps the lease to teardown',
    () {
      final registry = registryWithPrimary();
      final consents = consentsFor(primary);
      final grant = grantFor(registry, primary, consents: consents);
      final job = JobLifecycle(grant)..toWaiting();

      expect(grant.isCurrent, isTrue);
      expect(consents.revoke('runtime-use'), isTrue);
      expect(grant.isCurrent, isFalse);
      expect(
        job.toRunning,
        throwsA(
          isA<ModelRuntimeGrantException>().having(
            (e) => e.failure,
            'failure',
            ModelRuntimeGrantFailure.consentChanged,
          ),
        ),
      );
      expect(job.state, JobState.waiting);
      expect(job.holdsLease, isTrue);
      expect(registry.leaseCount(primaryDigest), 1);

      job.fail();
      expect(grant.isOpen, isFalse);
      expect(registry.leaseCount(primaryDigest), 0);
    },
  );

  test('grant ownership transfers once and ends at job teardown', () {
    final registry = registryWithPrimary();
    final grant = grantFor(registry, primary);
    final job = JobLifecycle(grant)
      ..toWaiting()
      ..toRunning();

    expect(
      () => JobLifecycle(grant),
      throwsA(
        isA<ModelRuntimeGrantException>().having(
          (e) => e.failure,
          'failure',
          ModelRuntimeGrantFailure.alreadyClaimed,
        ),
      ),
    );
    expect(
      grant.release,
      throwsA(
        isA<ModelRuntimeGrantException>().having(
          (e) => e.failure,
          'failure',
          ModelRuntimeGrantFailure.jobOwned,
        ),
      ),
    );
    expect(job.state, JobState.running);
    expect(job.holdsLease, isTrue);
    expect(registry.leaseCount(primaryDigest), 1);
    expect(
      () => registry.remove(primaryDigest),
      throwsA(
        isA<ModelRegistryException>().having(
          (e) => e.failure,
          'failure',
          ModelRegistryFailure.inUse,
        ),
      ),
    );

    job
      ..requestCancel()
      ..confirmCancelled();
    expect(job.holdsLease, isFalse);
    expect(registry.leaseCount(primaryDigest), 0);
    expect(grant.release, returnsNormally);
    registry.remove(primaryDigest);

    final unusedRegistry = registryWithPrimary();
    final unusedGrant = grantFor(unusedRegistry, primary)..release();
    expect(unusedRegistry.leaseCount(primaryDigest), 0);
    expect(
      () => JobLifecycle(unusedGrant),
      throwsA(
        isA<ModelRuntimeGrantException>().having(
          (e) => e.failure,
          'failure',
          ModelRuntimeGrantFailure.released,
        ),
      ),
    );
  });

  test('happy path releases the lease exactly once at success', () {
    final registry = registryWithPrimary();
    final job = JobLifecycle(grantFor(registry, primary));
    job.toWaiting();
    expect(registry.leaseCount(primaryDigest), 1);
    job.toRunning();
    expect(registry.leaseCount(primaryDigest), 1);
    job.succeed();
    expect(job.state, JobState.succeeded);
    expect(job.isTerminal, isTrue);
    expect(job.holdsLease, isFalse);
    expect(registry.leaseCount(primaryDigest), 0);
  });

  test('pause and resume keep the same pin', () {
    final registry = registryWithPrimary();
    final job = JobLifecycle(grantFor(registry, primary))
      ..toWaiting()
      ..toRunning()
      ..toPaused();
    expect(job.state, JobState.paused);
    expect(job.holdsLease, isTrue);
    expect(registry.leaseCount(primaryDigest), 1);
    job.toRunning();
    expect(job.state, JobState.running);
    expect(registry.leaseCount(primaryDigest), 1);
  });

  test('cooperative cancellation keeps the pin until confirmed', () {
    final registry = registryWithPrimary();
    final job = JobLifecycle(grantFor(registry, primary))
      ..toWaiting()
      ..toRunning()
      ..requestCancel();
    expect(job.state, JobState.cancelRequested);
    expect(job.isTerminal, isFalse);
    expect(job.holdsLease, isTrue);
    expect(registry.leaseCount(primaryDigest), 1);
    // A model in use is still not removable while cancellation is pending.
    expect(
      () => registry.remove(primaryDigest),
      throwsA(
        isA<ModelRegistryException>().having(
          (e) => e.failure,
          'failure',
          ModelRegistryFailure.inUse,
        ),
      ),
    );
    job.confirmCancelled();
    expect(job.state, JobState.cancelled);
    expect(job.holdsLease, isFalse);
    expect(registry.leaseCount(primaryDigest), 0);
    registry.remove(primaryDigest);
  });

  test(
    'uncertain release blocks grants and deletion even after cancellation',
    () {
      final registry = registryWithPrimary();
      final grant = grantFor(registry, primary);
      final job = JobLifecycle(grant)
        ..toWaiting()
        ..toRunning()
        ..requestCancel()
        ..releaseFailed();
      expect(job.state, JobState.failed);
      expect(job.holdsLease, isTrue);
      expect(grant.isCurrent, isFalse);
      expect(
        () => grantFor(registry, primary),
        throwsA(isA<ModelRuntimeGrantException>()),
      );
      expect(
        () => registry.reserveRemoval(primaryDigest),
        throwsA(isA<ModelRegistryException>()),
      );
    },
  );

  test('fail from every non-terminal state releases the lease', () {
    for (final prepare in <void Function(JobLifecycle)>[
      (job) {},
      (job) => job.requestCancel(),
      (job) => job.toWaiting(),
      (job) {
        job.toWaiting();
        job.toRunning();
      },
      (job) {
        job.toWaiting();
        job.toRunning();
        job.toPaused();
      },
    ]) {
      final registry = registryWithPrimary();
      final job = JobLifecycle(grantFor(registry, primary));
      prepare(job);
      job.fail();
      expect(job.state, JobState.failed);
      expect(job.holdsLease, isFalse);
      expect(registry.leaseCount(primaryDigest), 0);
    }
  });

  test('out-of-order transitions fail closed without changing state', () {
    final registry = registryWithPrimary();
    final job = JobLifecycle(grantFor(registry, primary));
    expectInvalidTransition(
      JobLifecycleFailure.invalidTransition,
      job.toRunning,
    );
    expectInvalidTransition(
      JobLifecycleFailure.invalidTransition,
      job.toPaused,
    );
    expectInvalidTransition(JobLifecycleFailure.invalidTransition, job.succeed);
    expectInvalidTransition(
      JobLifecycleFailure.invalidTransition,
      job.confirmCancelled,
    );
    expect(job.state, JobState.preparing);
    expect(registry.leaseCount(primaryDigest), 1);
  });

  test('leaving a terminal state fails closed and never re-releases', () {
    final registry = registryWithPrimary();
    final job = JobLifecycle(grantFor(registry, primary))
      ..toWaiting()
      ..toRunning()
      ..succeed();
    expectInvalidTransition(
      JobLifecycleFailure.invalidTransition,
      job.toWaiting,
    );
    expectInvalidTransition(
      JobLifecycleFailure.invalidTransition,
      job.toRunning,
    );
    expectInvalidTransition(
      JobLifecycleFailure.invalidTransition,
      job.requestCancel,
    );
    expectInvalidTransition(JobLifecycleFailure.invalidTransition, job.fail);
    expect(job.state, JobState.succeeded);
    expect(job.holdsLease, isFalse);
    expect(registry.leaseCount(primaryDigest), 0);
  });

  test('multiple jobs pin the same digest independently', () {
    final registry = registryWithPrimary();
    final first = JobLifecycle(grantFor(registry, primary));
    final second = JobLifecycle(grantFor(registry, primary))..toWaiting();
    expect(registry.leaseCount(primaryDigest), 2);
    first
      ..toWaiting()
      ..toRunning()
      ..succeed();
    expect(registry.leaseCount(primaryDigest), 1);
    expect(() => registry.remove(primaryDigest), throwsA(isA<Exception>()));
    second
      ..toRunning()
      ..fail();
    expect(registry.leaseCount(primaryDigest), 0);
    registry.remove(primaryDigest);
  });

  test('a later registry switch does not change what a job pinned', () {
    final registry = registryWithPrimary();
    final job = JobLifecycle(grantFor(registry, primary));
    registry.install(secondary);
    registry.activate(secondaryDigest);
    expect(registry.activeId, secondaryDigest);
    expect(job.pinnedDigest, primaryDigest);
    expect(registry.leaseCount(primaryDigest), 1);
    expect(registry.leaseCount(secondaryDigest), 0);
  });

  test('exception classification names only states and the operation', () {
    final registry = registryWithPrimary();
    final job = JobLifecycle(grantFor(registry, primary));
    try {
      job.succeed();
      fail('expected a refusal');
    } on JobLifecycleException catch (e) {
      expect(e.failure, JobLifecycleFailure.invalidTransition);
      expect(e.from, JobState.preparing);
      expect(e.attempted, 'succeed');
      expect(
        e.toString(),
        'JobLifecycleException(invalidTransition: succeed from preparing)',
      );
      expect(e.toString(), isNot(contains(primaryDigest)));
    }
  });
}
