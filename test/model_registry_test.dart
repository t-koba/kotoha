import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kotoha/model_registry.dart';
import 'package:kotoha/model_terms_import.dart';

import 'support/synthetic_model_package.dart';

void expectFailure(ModelRegistryFailure failure, void Function() action) {
  expect(
    action,
    throwsA(
      isA<ModelRegistryException>().having(
        (e) => e.failure,
        'failure',
        failure,
      ),
    ),
  );
}

// Design §7.5: that install/activate/pin never change a file or invoke an
// engine cannot be probed in pure Dart. It is enforced structurally instead:
// lib/model_registry.dart imports only dart:core (implicit) and
// model_terms_import.dart — no dart:io, dart:ffi, networking, persistence,
// timers, isolates or engine/plugin calls.
void main() {
  test('registry lease and removal invariants cannot be overridden', () {
    final source = File('lib/model_registry.dart').readAsStringSync();
    expect(
      source,
      matches(RegExp(r'^final class ModelRegistry\s*\{', multiLine: true)),
      reason: 'jobs and model-use checks rely on the registry implementation',
    );
  });

  late EphemeralModelAuthorization primary, secondary;
  late String a, b;

  setUpAll(() async {
    primary = await acceptSyntheticModel();
    secondary = await acceptSyntheticModel(terms: 'Updated synthetic license');
    a = primary.manifestDigest;
    b = secondary.manifestDigest;
  });

  test('install rejects a duplicate reviewed digest', () {
    final registry = ModelRegistry()..install(primary);
    final original = registry.lookup(a);
    expectFailure(
      ModelRegistryFailure.duplicate,
      () => registry.install(primary),
    );
    // The first binding survives the refused overwrite.
    expect(registry.lookup(a), same(original));
    expect(
      const ModelRegistryException(ModelRegistryFailure.inUse).toString(),
      'ModelRegistryException(inUse)',
    );
  });

  test('install retains reviewed files and capabilities', () {
    final registry = ModelRegistry()..install(primary);
    final installed = registry.lookup(a)!;

    expect(installed.manifestDigest, a);
    expect(installed.termsDigest, primary.termsDigest);
    expect(installed.modelId, primary.modelId);
    expect(installed.provenance, ModelPackageProvenance.deploymentSigned);
    expect(installed.signatureSha256, primary.signatureSha256);
    expect(installed.declaredFiles.single.toPlatformArguments(), {
      'path': 'weights.bin',
      'sizeBytes': 8,
      'sha256': 'a' * 64,
    });
    expect(installed.declaredFiles.single.role, 'weights');
    final declarations = installed.declaredCapabilities;
    expect(declarations.modelId, primary.modelId);
    expect(declarations.engineId, 'local.engine');
    expect(declarations.adapterId, 'local.adapter');
    expect(declarations.requiredCapabilities, ['translation.text']);
    expect(
      declarations.resources.storageBytes,
      primary.capabilities.resources.storageBytes,
    );
    expect(declarations.resources.basis, 'declared');
    final task = declarations.tasks.single;
    expect(task.sourceLanguages, ['de']);
    expect(task.targetLanguages, ['ar']);
    expect(task.routes.single.source, 'de');
    expect(task.routes.single.target, 'ar');
  });

  test(
    'installedIds is sorted and unmodifiable; lookup misses return null',
    () {
      final bindings = [primary, secondary]
        ..sort((x, y) => x.manifestDigest.compareTo(y.manifestDigest));
      final registry = ModelRegistry()
        ..install(bindings.last)
        ..install(bindings.first);
      expect(
        registry.installedIds,
        bindings.map((auth) => auth.manifestDigest),
      );
      expect(
        () => (registry.installedIds as List<String>).add('x'),
        throwsUnsupportedError,
      );
      expect(registry.lookup('f' * 64), isNull);
    },
  );

  test('activate switches and keeps the previous binding installed', () {
    final registry = ModelRegistry();
    expectFailure(
      ModelRegistryFailure.notInstalled,
      () => registry.activate(a),
    );
    registry
      ..install(primary)
      ..install(secondary);
    registry.activate(a);
    expect(registry.activeId, a);
    registry.activate(a);
    expect(registry.activeId, a);
    registry.activate(b);
    expect(registry.activeId, b);
    expect(registry.lookup(a), isNotNull);
    registry.activate(a);
    expect(registry.activeId, a);
    expect(registry.lookup(b), isNotNull);
  });

  test('pin binds exact content and survives active switches', () {
    final registry = ModelRegistry();
    expectFailure(ModelRegistryFailure.notInstalled, () => registry.pin(a));
    registry
      ..install(primary)
      ..install(secondary);
    registry.activate(a);
    final first = registry.pin(a);
    final second = registry.pin(a);
    expect(first.manifestDigest, a);
    expect(registry.leaseCount(a), 2);
    expect(registry.leaseCount(b), 0);
    final pinnedB = registry.pin(b);
    registry.activate(b);
    expect(first.manifestDigest, a);
    expect(second.manifestDigest, a);
    expect(registry.leaseCount(a), 2);
    expect(pinnedB.manifestDigest, b);
    expect(registry.leaseCount(b), 1);
    expect(registry.activeId, b);
  });

  test('release is owner-bound and rejects double release', () {
    final registry = ModelRegistry();
    final other = ModelRegistry();
    registry.install(primary);
    other.install(primary);
    final lease = registry.pin(a);
    final foreign = other.pin(a);
    expectFailure(
      ModelRegistryFailure.invalidLease,
      () => registry.release(foreign),
    );
    expect(registry.leaseCount(a), 1);
    expect(other.leaseCount(a), 1);
    registry.release(lease);
    expect(registry.leaseCount(a), 0);
    expectFailure(
      ModelRegistryFailure.invalidLease,
      () => registry.release(lease),
    );
    expect(other.leaseCount(a), 1);
  });

  test('stored-copy guard refuses active or independently leased digests', () {
    final registry = ModelRegistry()..install(primary);
    registry.requireUnused(b); // A stored copy need not be installed.
    registry.activate(a);
    expectFailure(ModelRegistryFailure.inUse, () => registry.requireUnused(a));
    registry.deactivate();
    final lease = registry.pin(a);
    expectFailure(ModelRegistryFailure.inUse, () => registry.requireUnused(a));
    registry.release(lease);
    registry.requireUnused(a);
    expect(registry.lookup(a), isNotNull);
  });

  test('remove refuses in-use ids and succeeds after release and switch', () {
    final registry = ModelRegistry();
    expectFailure(ModelRegistryFailure.notInstalled, () => registry.remove(a));
    registry
      ..install(primary)
      ..install(secondary);
    registry.activate(a);
    expectFailure(ModelRegistryFailure.inUse, () => registry.remove(a));
    registry.activate(b);
    final lease = registry.pin(a);
    expectFailure(ModelRegistryFailure.inUse, () => registry.remove(a));
    registry.release(lease);
    registry.remove(a);
    expect(registry.lookup(a), isNull);
    expect(registry.activeId, b);
    expect(registry.installedIds, [b]);
    registry.install(primary);
    expect(registry.lookup(a), isNotNull);
  });

  test('deactivate clears the active binding only when it is unused', () {
    final registry = ModelRegistry();
    registry
      ..install(primary)
      ..activate(a);
    expect(registry.activeId, a);

    final lease = registry.pin(a);
    expectFailure(ModelRegistryFailure.inUse, registry.deactivate);
    expect(registry.activeId, a);
    expect(registry.lookup(a), isNotNull);

    registry.release(lease);
    registry.deactivate();
    expect(registry.activeId, isNull);
    expect(registry.lookup(a), isNotNull);
    registry.remove(a);
    expect(registry.installedIds, isEmpty);
  });

  test('removal reservation refuses active or leased bindings', () {
    final registry = ModelRegistry()..install(primary);
    registry.activate(a);
    expectFailure(ModelRegistryFailure.inUse, () => registry.reserveRemoval(a));
    expect(registry.lookup(a), isNotNull);
    registry.deactivate();
    final lease = registry.pin(a);
    expectFailure(ModelRegistryFailure.inUse, () => registry.reserveRemoval(a));
    expect(registry.lookup(a), isNotNull);
    registry.release(lease);
    // Unleased and inactive can now be reserved.
    final reservation = registry.reserveRemoval(a);
    expect(reservation.manifestDigest, a);
    registry.abortRemoval(reservation);
    expect(registry.lookup(a), isNotNull);
  });

  test(
    'removal reservation blocks install, activate and pin while pending',
    () {
      final registry = ModelRegistry()..install(primary);
      expectFailure(
        ModelRegistryFailure.invalidBinding,
        () => registry.reserveRemoval('invalid'),
      );
      // Reserve a stored digest that is not installed.
      final pending = registry.reserveRemoval(b);
      expectFailure(
        ModelRegistryFailure.inUse,
        () => registry.install(secondary),
      );
      expect(registry.lookup(b), isNull);
      expectFailure(ModelRegistryFailure.inUse, () => registry.activate(b));
      expectFailure(ModelRegistryFailure.inUse, () => registry.pin(b));
      // A second reservation for the same digest is also refused.
      expectFailure(
        ModelRegistryFailure.inUse,
        () => registry.reserveRemoval(b),
      );
      registry.abortRemoval(pending);
      // Installed digests are blocked as well while reserved.
      final installedPending = registry.reserveRemoval(a);
      expectFailure(ModelRegistryFailure.inUse, () => registry.remove(a));
      expectFailure(
        ModelRegistryFailure.inUse,
        () => registry.install(primary),
      );
      expectFailure(ModelRegistryFailure.inUse, () => registry.activate(a));
      expectFailure(ModelRegistryFailure.inUse, () => registry.pin(a));
      expect(registry.lookup(a), isNotNull);
      registry.abortRemoval(installedPending);
    },
  );

  test('aborted reservation leaves state unchanged and allows future use', () {
    final registry = ModelRegistry()..install(primary);
    expect(registry.lookup(a), isNotNull);
    final reservation = registry.reserveRemoval(a);
    // Blocked while pending.
    expectFailure(ModelRegistryFailure.inUse, () => registry.pin(a));
    registry.abortRemoval(reservation);
    // Future use is allowed after the abort.
    registry.activate(a);
    expect(registry.activeId, a);
    final lease = registry.pin(a);
    expect(registry.leaseCount(a), 1);
    registry.release(lease);
    registry.deactivate();
    registry.remove(a);
    expect(registry.lookup(a), isNull);
    // A fresh reservation for a non-installed digest also aborts cleanly.
    final retry = registry.reserveRemoval(a);
    registry.abortRemoval(retry);
    registry.install(primary);
    expect(registry.lookup(a), isNotNull);
    // Settled reservations fail closed without leaking digests.
    expectFailure(
      ModelRegistryFailure.invalidLease,
      () => registry.abortRemoval(reservation),
    );
    expect(
      const ModelRegistryException(ModelRegistryFailure.invalidLease)
          .toString(),
      isNot(contains(a)),
    );
  });

  test('finalized removal forgets only an inactive installed binding', () {
    final registry = ModelRegistry()
      ..install(primary)
      ..install(secondary);
    final reservation = registry.reserveRemoval(a);
    registry.finalizeRemoval(reservation);
    expect(registry.lookup(a), isNull);
    expect(registry.lookup(b), isNotNull);
    expect(registry.installedIds, [b]);
    // The freed digest can be installed again.
    registry.install(primary);
    expect(registry.lookup(a), isNotNull);
    // Finalizing a non-installed digest only clears the guard.
    final missing = registry.reserveRemoval('c' * 64);
    registry.finalizeRemoval(missing);
    expect(registry.lookup('c' * 64), isNull);
    expect(registry.lookup(a), isNotNull);
    expect(registry.lookup(b), isNotNull);
    // Foreign and settled reservations fail closed without diagnostics.
    final other = ModelRegistry();
    final foreign = other.reserveRemoval('d' * 64);
    expectFailure(
      ModelRegistryFailure.invalidLease,
      () => registry.finalizeRemoval(foreign),
    );
    expectFailure(
      ModelRegistryFailure.invalidLease,
      () => registry.finalizeRemoval(reservation),
    );
    expect(
      const ModelRegistryException(ModelRegistryFailure.invalidLease)
          .toString(),
      isNot(contains(a)),
    );
  });

  test('failed deletion preserves the binding through abort', () {
    final registry = ModelRegistry()..install(primary);
    final before = registry.lookup(a);
    expect(before, isNotNull);
    // Simulate native deletion reporting false or throwing: abort instead
    // of finalizing.
    final failed = registry.reserveRemoval(a);
    expectFailure(ModelRegistryFailure.inUse, () => registry.pin(a));
    registry.abortRemoval(failed);
    expect(registry.lookup(a), same(before));
    expect(registry.installedIds, [a]);
    // A later successful deletion can still finalize.
    final success = registry.reserveRemoval(a);
    registry.finalizeRemoval(success);
    expect(registry.lookup(a), isNull);
  });
}
