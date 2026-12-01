import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:kotoha/draft_file_store.dart';

Matcher fails(DraftFileFailure failure) => throwsA(
  isA<DraftFileStoreException>().having(
    (error) => error.failure,
    'failure',
    failure,
  ),
);

// Test-only backend with ASCII case-insensitive names and no filesystem I/O.
class _CaseInsensitiveMemoryBackend implements DraftFileBackend {
  final _committed = <String, Uint8List>{};
  final _staging = <String, Uint8List>{};
  bool failNextCommit = false;
  bool failRead = false;
  bool failNextWriteStagingAfterCreate = false;
  bool failNextWriteStagingGeneric = false;
  bool failNextRemoveStaging = false;
  int removeStagingCalls = 0;
  int writeStagingCalls = 0;
  Future<void> Function()? beforeReadStaging;
  Future<void> Function(String key, Uint8List bytes)? afterWriteStaging;

  @override
  String canonicalKey(String name) => name.toLowerCase();

  @override
  Future<Uint8List?> readCommitted(String key) async {
    if (failRead) throw StateError('synthetic read failure');
    final bytes = _committed[key];
    return bytes == null ? null : Uint8List.fromList(bytes);
  }

  @override
  Future<Uint8List?> readStaging(String key) async {
    final hook = beforeReadStaging;
    if (hook != null) await hook();
    final bytes = _staging[key];
    return bytes == null ? null : Uint8List.fromList(bytes);
  }

  @override
  Future<void> writeStaging(String key, Uint8List bytes) async {
    writeStagingCalls++;
    if (_staging.containsKey(key)) {
      throw const DraftFileStoreException(DraftFileFailure.savePending);
    }
    if (failNextWriteStagingGeneric) {
      failNextWriteStagingGeneric = false;
      throw StateError('synthetic staging failure');
    }
    _staging[key] = Uint8List.fromList(bytes);
    final hook = afterWriteStaging;
    if (hook != null) await hook(key, bytes);
    if (failNextWriteStagingAfterCreate) {
      failNextWriteStagingAfterCreate = false;
      throw const DraftFileStoreException.stagingCreated();
    }
  }

  @override
  Future<void> commitReplace(String key) async {
    if (failNextCommit) {
      failNextCommit = false;
      throw StateError('synthetic commit failure');
    }
    _committed[key] = _staging.remove(key)!;
  }

  @override
  Future<void> removeStaging(String key) async {
    removeStagingCalls++;
    if (failNextRemoveStaging) {
      failNextRemoveStaging = false;
      throw StateError('synthetic staging removal failure');
    }
    _staging.remove(key);
  }
}

void main() {
  const name = 'draft';
  const alias = 'DRAFT';
  late _CaseInsensitiveMemoryBackend backend;
  late DraftFileStore store;
  final bytesA = Uint8List.fromList([1, 4, 9]);
  final bytesB = Uint8List.fromList([2, 0, 255, 7]);

  setUp(() {
    backend = _CaseInsensitiveMemoryBackend();
    store = DraftFileStore(backend: backend, name: name);
  });

  test('rejects an empty logical name', () {
    expect(
      () => DraftFileStore(backend: backend, name: ''),
      throwsArgumentError,
    );
  });

  test('discarding staging for draft leaves draft.pending committed', () async {
    final suffixed = DraftFileStore(backend: backend, name: 'draft.pending');
    final suffixedAlias = DraftFileStore(
      backend: backend,
      name: 'DRAFT.PENDING',
    );
    await suffixed.save(bytesA);
    expect(await store.load(), isNull);

    await backend.writeStaging(name, bytesB);
    await expectLater(store.load(), fails(DraftFileFailure.savePending));
    await store.discardPending();

    expect(await store.load(), isNull);
    expect(await suffixedAlias.load(), orderedEquals(bytesA));
  });

  test('saves and reopens exact bytes, and replaces on a later save', () async {
    expect(await store.load(), isNull);
    await store.save(bytesA);
    final reopened = DraftFileStore(backend: backend, name: name);
    expect(await reopened.load(), orderedEquals(bytesA));
    expect(await backend.readStaging(name), isNull);

    await reopened.save(bytesB);
    expect(await store.load(), orderedEquals(bytesB));
    expect(await backend.readStaging(name), isNull);
  });

  test('a pre-existing staging file blocks save without touching committed '
      'bytes', () async {
    await store.save(bytesA);
    final pending = Uint8List.fromList([5]);
    await backend.writeStaging(name, pending);

    await expectLater(store.save(bytesB), fails(DraftFileFailure.savePending));
    expect(await store.load(), orderedEquals(bytesA));
    expect(await backend.readStaging(name), orderedEquals(pending));
  });

  test('a failed commit preserves committed bytes and keeps staging', () async {
    await store.save(bytesA);
    backend.failNextCommit = true;

    await expectLater(store.save(bytesB), fails(DraftFileFailure.commit));
    expect(await store.load(), orderedEquals(bytesA));
    expect(await backend.readStaging(name), orderedEquals(bytesB));
  });

  test('canonical aliases share pending and committed loads', () async {
    final other = DraftFileStore(backend: backend, name: alias);
    await backend.writeStaging(name, bytesA);

    await expectLater(store.load(), fails(DraftFileFailure.savePending));
    await expectLater(other.load(), fails(DraftFileFailure.savePending));
    await backend.commitReplace(name);
    expect(await store.load(), orderedEquals(bytesA));
    expect(await other.load(), orderedEquals(bytesA));
  });

  test(
    'load rechecks committed bytes when staging commits during the read',
    () async {
      await backend.writeStaging(name, bytesA);
      backend.beforeReadStaging = () async {
        backend.beforeReadStaging = null;
        await backend.commitReplace(name);
      };

      expect(await store.load(), orderedEquals(bytesA));
      expect(await backend.readStaging(name), isNull);
    },
  );

  test('rejects an empty envelope', () async {
    await expectLater(store.save(Uint8List(0)), fails(DraftFileFailure.stage));
    expect(await store.load(), isNull);
  });

  test('a backend read failure maps to a read failure', () async {
    await store.save(bytesA);
    backend.failRead = true;
    await expectLater(store.load(), fails(DraftFileFailure.read));
  });

  test(
    'a partial staging write cleans up and reports a stage failure',
    () async {
      await store.save(bytesA);
      backend.failNextWriteStagingAfterCreate = true;

      await expectLater(store.save(bytesB), fails(DraftFileFailure.stage));
      expect(backend.removeStagingCalls, 1);
      expect(await backend.readStaging(name), isNull);
      // The committed bytes are untouched and a later save can proceed.
      expect(await store.load(), orderedEquals(bytesA));
      await store.save(bytesB);
      expect(await store.load(), orderedEquals(bytesB));
    },
  );

  test('a generic staging write failure maps to a stage failure', () async {
    await store.save(bytesA);
    backend.failNextWriteStagingGeneric = true;

    await expectLater(store.save(bytesB), fails(DraftFileFailure.stage));
    expect(backend.removeStagingCalls, 0);
    expect(await store.load(), orderedEquals(bytesA));
  });

  test('discardPending clears a staging-only pending state', () async {
    await backend.writeStaging(name, bytesA);
    await expectLater(store.load(), fails(DraftFileFailure.savePending));

    await store.discardPending();
    expect(await backend.readStaging(name), isNull);
    expect(await store.load(), isNull);
    await store.save(bytesB);
    expect(await store.load(), orderedEquals(bytesB));
  });

  test('discardPending never touches committed bytes and is safe with no '
      'staging', () async {
    await store.save(bytesA);
    await store.discardPending();
    expect(backend.removeStagingCalls, 1);
    expect(await store.load(), orderedEquals(bytesA));

    await backend.writeStaging(name, bytesB);
    await store.discardPending();
    expect(await backend.readStaging(name), isNull);
    expect(await store.load(), orderedEquals(bytesA));
  });

  test(
    'discardPending reports a backend removal failure and stays wedged',
    () async {
      await backend.writeStaging(name, bytesA);
      backend.failNextRemoveStaging = true;

      await expectLater(
        store.discardPending(),
        fails(DraftFileFailure.discard),
      );
      expect(await backend.readStaging(name), orderedEquals(bytesA));
      await expectLater(store.load(), fails(DraftFileFailure.savePending));
    },
  );

  test('a discard through an alias during a save is refused and the save '
      'commits its own bytes', () async {
    final other = DraftFileStore(backend: backend, name: alias);
    backend.afterWriteStaging = (key, staged) async {
      backend.afterWriteStaging = null; // Interleave only the first save.
      expect(key, name);
      expect(staged, orderedEquals(bytesA));
      await expectLater(
        other.discardPending(),
        fails(DraftFileFailure.savePending),
      );
      expect(await backend.readStaging(name), orderedEquals(bytesA));
    };

    await store.save(bytesA);

    expect(await store.load(), orderedEquals(bytesA));
    expect(await backend.readStaging(name), isNull);
    await other.save(bytesB);
    expect(await other.load(), orderedEquals(bytesB));
    expect(await backend.readStaging(name), isNull);
  });

  test(
    'a concurrent save through an alias is refused before writing staging',
    () async {
      final other = DraftFileStore(backend: backend, name: alias);
      backend.afterWriteStaging = (_, staged) async {
        backend.afterWriteStaging = null; // Interleave only the first save.
        expect(staged, orderedEquals(bytesA));
        await expectLater(
          other.save(bytesB),
          fails(DraftFileFailure.savePending),
        );
        expect(backend.writeStagingCalls, 1);
        expect(await backend.readStaging(name), orderedEquals(bytesA));
      };

      await store.save(bytesA);

      expect(await store.load(), orderedEquals(bytesA));
      expect(await backend.readStaging(name), isNull);
      await other.save(bytesB);
      expect(await other.load(), orderedEquals(bytesB));
    },
  );

  test('partial staging cleanup is owned by the failing save', () async {
    final other = DraftFileStore(backend: backend, name: alias);
    backend.failNextWriteStagingAfterCreate = true;
    backend.afterWriteStaging = (_, _) async {
      backend.afterWriteStaging = null; // Interleave only the first save.
      await expectLater(
        other.discardPending(),
        fails(DraftFileFailure.savePending),
      );
      await expectLater(
        other.save(bytesB),
        fails(DraftFileFailure.savePending),
      );
    };

    await expectLater(store.save(bytesA), fails(DraftFileFailure.stage));

    expect(backend.removeStagingCalls, 1);
    expect(await backend.readStaging(name), isNull);
    await other.save(bytesB);
    expect(await other.load(), orderedEquals(bytesB));
  });

  test('the guard covers one backend and canonical key only', () async {
    final otherBackend = _CaseInsensitiveMemoryBackend();
    final otherBackendStore = DraftFileStore(backend: otherBackend, name: name);
    final otherNameStore = DraftFileStore(backend: backend, name: 'other');
    var firstWrite = true;
    backend.afterWriteStaging = (_, _) async {
      if (!firstWrite) return;
      firstWrite = false;
      await otherBackendStore.save(bytesB);
      await otherNameStore.save(bytesB);
    };

    await store.save(bytesA);

    expect(await store.load(), orderedEquals(bytesA));
    expect(await otherBackendStore.load(), orderedEquals(bytesB));
    expect(await otherNameStore.load(), orderedEquals(bytesB));
  });

  test(
    'a failed commit releases ownership so another store can discard',
    () async {
      final other = DraftFileStore(backend: backend, name: alias);
      backend.failNextCommit = true;

      await expectLater(store.save(bytesA), fails(DraftFileFailure.commit));
      await other.discardPending();

      expect(await backend.readStaging(name), isNull);
      expect(await store.load(), isNull);
    },
  );
}
