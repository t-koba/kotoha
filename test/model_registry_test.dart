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
}
