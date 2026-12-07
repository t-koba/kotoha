import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kotoha/job_lifecycle.dart';
import 'package:kotoha/model_registry.dart';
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
// touches the network cannot be probed in pure Dart. It is enforced
// structurally: lib/job_lifecycle.dart imports only model_registry.dart (no
// dart:io, dart:ffi, networking, persistence, timers, isolates or engine calls).
// The registry's lease is the real reference counted here.
void main() {
  test('job lease invariant cannot be overridden', () {
    final source = File('lib/job_lifecycle.dart').readAsStringSync();
    expect(
      source,
      matches(RegExp(r'^final class JobLifecycle\s*\{', multiLine: true)),
      reason: 'job transitions own the content lease-release invariant',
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

  test('construction pins installed content and starts preparing', () {
    final registry = registryWithPrimary();
    final job = JobLifecycle(registry, primaryDigest);
    expect(job.state, JobState.preparing);
    expect(job.isTerminal, isFalse);
    expect(job.holdsLease, isTrue);
    expect(job.pinnedDigest, primaryDigest);
    expect(registry.leaseCount(primaryDigest), 1);
  });

  test('construction fails closed for an uninstalled digest', () {
    final registry = registryWithPrimary();
    expect(
      () => JobLifecycle(registry, secondaryDigest),
      throwsA(
        isA<ModelRegistryException>().having(
          (e) => e.failure,
          'failure',
          ModelRegistryFailure.notInstalled,
        ),
      ),
    );
    expect(registry.leaseCount(primaryDigest), 0);
  });

  test('happy path releases the lease exactly once at success', () {
    final registry = registryWithPrimary();
    final job = JobLifecycle(registry, primaryDigest);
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
    final job = JobLifecycle(registry, primaryDigest)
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
    final job = JobLifecycle(registry, primaryDigest)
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
      final job = JobLifecycle(registry, primaryDigest)..requestCancel();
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
      final job = JobLifecycle(registry, primaryDigest);
      prepare(job);
      job.fail();
      expect(job.state, JobState.failed);
      expect(job.holdsLease, isFalse);
      expect(registry.leaseCount(primaryDigest), 0);
    }
  });

  test('out-of-order transitions fail closed without changing state', () {
    final registry = registryWithPrimary();
    final job = JobLifecycle(registry, primaryDigest);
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
    final job = JobLifecycle(registry, primaryDigest)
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
    final first = JobLifecycle(registry, primaryDigest);
    final second = JobLifecycle(registry, primaryDigest)..toWaiting();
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
    final job = JobLifecycle(registry, primaryDigest);
    registry.install(secondary);
    registry.activate(secondaryDigest);
    expect(registry.activeId, secondaryDigest);
    expect(job.pinnedDigest, primaryDigest);
    expect(registry.leaseCount(primaryDigest), 1);
    expect(registry.leaseCount(secondaryDigest), 0);
  });

  test('exception classification names only states and the operation', () {
    final registry = registryWithPrimary();
    final job = JobLifecycle(registry, primaryDigest);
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
