import 'package:flutter_test/flutter_test.dart';
import 'package:kotoha/model_capabilities.dart';
import 'package:kotoha/model_registry.dart';
import 'package:kotoha/model_terms_import.dart';

String digest(String digit) => digit * 64;

const String _modelId = 'synthetic-model';

class _MutableResourceNeeds extends DeclaredResourceNeeds {
  _MutableResourceNeeds()
    : super(
        storageBytes: 32,
        peakHostBytes: 64,
        peakAcceleratorBytes: 0,
        basis: 'declared',
        conditions: 'initial',
      );

  int _storageBytes = 32;
  String _basis = 'declared';
  String _conditions = 'initial';

  @override
  int get storageBytes => _storageBytes;

  @override
  String get basis => _basis;

  @override
  String get conditions => _conditions;

  void change() {
    _storageBytes = 128;
    _basis = 'measured';
    _conditions = 'changed';
  }
}

class _MutableDeclaredModelFile extends DeclaredModelFile {
  _MutableDeclaredModelFile(
    String path,
    String role,
    int sizeBytes,
    String sha256,
  ) : _path = path,
      _role = role,
      _sizeBytes = sizeBytes,
      _sha256 = sha256,
      super(path: path, role: role, sizeBytes: sizeBytes, sha256: sha256);

  String _path;
  String _role;
  int _sizeBytes;
  String _sha256;

  @override
  String get path => _path;

  @override
  String get role => _role;

  @override
  int get sizeBytes => _sizeBytes;

  @override
  String get sha256 => _sha256;

  void changeAll({
    required String path,
    required String role,
    required int sizeBytes,
    required String sha256,
  }) {
    _path = path;
    _role = role;
    _sizeBytes = sizeBytes;
    _sha256 = sha256;
  }
}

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
  test('install rejects malformed digests and duplicates', () {
    final registry = ModelRegistry();
    final terms = digest('1');
    for (final bad in <String>[
      '',
      'abc',
      'A' * 64,
      'g' * 64,
      'a' * 63,
      'a' * 65,
    ]) {
      expectFailure(
        ModelRegistryFailure.invalidBinding,
        () =>
            registry.install(EphemeralModelAuthorization(bad, terms, _modelId)),
      );
    }
    expectFailure(
      ModelRegistryFailure.invalidBinding,
      () => registry.install(
        EphemeralModelAuthorization(digest('a'), 'not-a-digest', _modelId),
      ),
    );
    registry.install(EphemeralModelAuthorization(digest('a'), terms, _modelId));
    expectFailure(
      ModelRegistryFailure.duplicate,
      () => registry.install(
        EphemeralModelAuthorization(digest('a'), digest('2'), _modelId),
      ),
    );
    // The first binding survives the refused overwrite.
    expect(registry.lookup(digest('a'))!.termsDigest, terms);
    expect(
      const ModelRegistryException(ModelRegistryFailure.inUse).toString(),
      'ModelRegistryException(inUse)',
    );
  });

  test('install snapshots declared files unmodifiably', () {
    final registry = ModelRegistry();
    final files = <DeclaredModelFile>[
      DeclaredModelFile(
        path: 'weights.bin',
        role: 'weights',
        sizeBytes: 8,
        sha256: digest('1'),
      ),
    ];
    registry.install(
      EphemeralModelAuthorization(digest('a'), digest('1'), _modelId, files),
    );
    files.add(
      const DeclaredModelFile(
        path: 'extra.bin',
        role: 'weights',
        sizeBytes: 1,
        sha256: '0',
      ),
    );
    files.clear();
    final stored = registry.lookup(digest('a'))!.declaredFiles;
    expect(stored, hasLength(1));
    expect(stored.single.path, 'weights.bin');
    expect(() => stored.add(stored.single), throwsUnsupportedError);
    expect(() => stored.clear(), throwsUnsupportedError);
  });

  test('install retains and freezes reviewed model declarations', () {
    final registry = ModelRegistry();
    final routes = <DeclaredRoute>[
      const DeclaredRoute(
        source: 'de',
        target: 'ar',
        evidence: DeclaredRouteEvidence.user,
      ),
    ];
    final sourceLanguages = <String>['de'];
    final targetLanguages = <String>['ar'];
    final tasks = <DeclaredTaskCapability>[
      DeclaredTaskCapability(
        id: 'translation.text',
        inputTypes: const ['text'],
        outputTypes: const ['translations'],
        sourceLanguages: sourceLanguages,
        targetLanguages: targetLanguages,
        scripts: const ['Latn'],
        routes: routes,
      ),
    ];
    final requiredCapabilities = <String>['translation.text'];
    final resources = _MutableResourceNeeds();
    final declarations = DeclaredModelCapabilities(
      modelId: _modelId,
      engineId: 'synthetic.engine',
      adapterId: 'synthetic.adapter',
      tasks: tasks,
      requiredCapabilities: requiredCapabilities,
      resources: resources,
    );
    final manifestDigest = digest('a');
    registry.install(
      EphemeralModelAuthorization(
        manifestDigest,
        digest('1'),
        _modelId,
        const <DeclaredModelFile>[],
        declarations,
      ),
    );

    final installed = registry.lookup(manifestDigest)!;
    final frozen = installed.declaredCapabilities;
    expect(installed.modelId, _modelId);
    expect(frozen.modelId, _modelId);
    expect(frozen.engineId, 'synthetic.engine');
    expect(frozen.adapterId, 'synthetic.adapter');
    expect(frozen.requiredCapabilities, ['translation.text']);
    expect(frozen.resources.storageBytes, 32);
    expect(frozen.resources.basis, 'declared');
    expect(frozen.tasks.single.routes.single.source, 'de');
    expect(frozen.tasks.single.sourceLanguages, ['de']);
    expect(frozen.tasks.single.targetLanguages, ['ar']);

    sourceLanguages
      ..clear()
      ..add('fr');
    targetLanguages
      ..clear()
      ..add('ja');
    routes.clear();
    tasks.clear();
    requiredCapabilities.clear();
    resources.change();
    expect(frozen.tasks, hasLength(1));
    expect(frozen.tasks.single.routes, hasLength(1));
    expect(frozen.tasks.single.sourceLanguages, ['de']);
    expect(frozen.tasks.single.targetLanguages, ['ar']);
    expect(frozen.requiredCapabilities, ['translation.text']);
    expect(frozen.resources.storageBytes, 32);
    expect(frozen.resources.basis, 'declared');
    expect(() => frozen.tasks.clear(), throwsA(isA<UnsupportedError>()));
    expect(
      () => frozen.tasks.single.routes.clear(),
      throwsA(isA<UnsupportedError>()),
    );
    expect(
      () => frozen.tasks.single.sourceLanguages.clear(),
      throwsA(isA<UnsupportedError>()),
    );
    expect(
      () => frozen.tasks.single.targetLanguages.clear(),
      throwsA(isA<UnsupportedError>()),
    );
  });

  test('install freezes declared files against mutable subclasses', () {
    final registry = ModelRegistry();
    final source = _MutableDeclaredModelFile(
      'weights.bin',
      'weights',
      8,
      digest('1'),
    );
    registry.install(
      EphemeralModelAuthorization(digest('a'), digest('2'), _modelId, [source]),
    );
    final stored = registry.lookup(digest('a'))!.declaredFiles.single;
    expect(stored.runtimeType, DeclaredModelFile);
    final argumentsAtInstall = stored.toPlatformArguments();
    expect(argumentsAtInstall, {
      'path': 'weights.bin',
      'sizeBytes': 8,
      'sha256': digest('1'),
    });

    source.changeAll(
      path: 'changed.bin',
      role: 'terms',
      sizeBytes: 1,
      sha256: digest('3'),
    );

    expect(source.path, 'changed.bin');
    expect(stored.path, 'weights.bin');
    expect(stored.role, 'weights');
    expect(stored.sizeBytes, 8);
    expect(stored.sha256, digest('1'));
    expect(stored.toPlatformArguments(), argumentsAtInstall);
    expect(stored.runtimeType, DeclaredModelFile);
  });

  test(
    'installedIds is sorted and unmodifiable; lookup misses return null',
    () {
      final registry = ModelRegistry()
        ..install(
          EphemeralModelAuthorization(digest('c'), digest('1'), _modelId),
        )
        ..install(
          EphemeralModelAuthorization(digest('a'), digest('2'), _modelId),
        )
        ..install(
          EphemeralModelAuthorization(digest('b'), digest('3'), _modelId),
        );
      expect(registry.installedIds, [digest('a'), digest('b'), digest('c')]);
      expect(
        () => (registry.installedIds as List<String>).add('x'),
        throwsUnsupportedError,
      );
      expect(registry.lookup(digest('f')), isNull);
    },
  );

  test('activate switches and keeps the previous binding installed', () {
    final registry = ModelRegistry();
    final a = digest('a'), b = digest('b');
    expectFailure(
      ModelRegistryFailure.notInstalled,
      () => registry.activate(a),
    );
    registry
      ..install(EphemeralModelAuthorization(a, digest('1'), _modelId))
      ..install(EphemeralModelAuthorization(b, digest('2'), _modelId));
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
    final a = digest('a'), b = digest('b');
    expectFailure(ModelRegistryFailure.notInstalled, () => registry.pin(a));
    registry
      ..install(EphemeralModelAuthorization(a, digest('1'), _modelId))
      ..install(EphemeralModelAuthorization(b, digest('2'), _modelId));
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
    final a = digest('a');
    final authorization = EphemeralModelAuthorization(a, digest('1'), _modelId);
    registry.install(authorization);
    other.install(authorization);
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
    final a = digest('a'), b = digest('b');
    expectFailure(ModelRegistryFailure.notInstalled, () => registry.remove(a));
    registry
      ..install(EphemeralModelAuthorization(a, digest('1'), _modelId))
      ..install(EphemeralModelAuthorization(b, digest('2'), _modelId));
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
    registry.install(EphemeralModelAuthorization(a, digest('1'), _modelId));
    expect(registry.lookup(a), isNotNull);
  });

  test('deactivate clears the active binding only when it is unused', () {
    final registry = ModelRegistry();
    final a = digest('a');
    registry
      ..install(EphemeralModelAuthorization(a, digest('1'), _modelId))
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
