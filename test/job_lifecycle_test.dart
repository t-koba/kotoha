import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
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

  PlanRequest translationRequest() => PlanRequest(
    inputType: 'text',
    outputType: 'translations',
    sourceLanguage: 'de',
    targetLanguage: 'ar',
    storageBudgetBytes: 100,
    hostBudgetBytes: 10,
    acceleratorBudgetBytes: 10,
  );

  ConsentStore consentsFor(EphemeralModelAuthorization authorization) {
    final now = DateTime.utc(2026, 1, 1, 0, 0, 1);
    return ConsentStore()..grant(
      ConsentReceipt(
        id: 'runtime-use',
        manifestDigest: authorization.manifestDigest,
        termsDigest: authorization.termsDigest,
        purpose: ConsentPurpose.translation,
        scope: ConsentScope(
          modelId: authorization.modelId,
          capabilityIds: const {'translation.text'},
        ),
        partyId: 'kotoha.local',
        grantedAt: DateTime.utc(2026, 1, 1),
      ),
      now: now,
    );
  }

  ModelRuntimeGrant grantFor(
    ModelRegistry registry,
    EphemeralModelAuthorization authorization, {
    ConsentStore? consents,
  }) {
    final now = DateTime.utc(2026, 1, 1, 0, 0, 1);
    return authorizeModelRuntimeUse(
      consents: consents ?? consentsFor(authorization),
      registry: registry,
      authorization: authorization,
      purpose: ConsentPurpose.translation,
      capabilityId: 'translation.text',
      partyId: 'kotoha.local',
      request: translationRequest(),
      now: now,
    );
  }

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
    'cancellation can be requested before running and can fail in teardown',
    () {
      final registry = registryWithPrimary();
      final job = JobLifecycle(grantFor(registry, primary))..requestCancel();
      expect(job.state, JobState.cancelRequested);
      job.fail();
      expect(job.state, JobState.failed);
      expect(job.holdsLease, isFalse);
      expect(registry.leaseCount(primaryDigest), 0);
    },
  );

  test('fail from every non-terminal state releases the lease', () {
    for (final prepare in <void Function(JobLifecycle)>[
      (job) {},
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
