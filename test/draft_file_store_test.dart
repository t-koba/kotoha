import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter_test/flutter_test.dart';
import 'package:kotoha/draft_file_store.dart';

import 'memory_draft_backend.dart';

Matcher _failure(DraftFileFailure failure, {int? osError}) => throwsA(
  isA<DraftFileStoreException>().having(
    (error) => error.toString(),
    'path-free description',
    'DraftFileStoreException(${failure.name}, $osError)',
  ),
);

/// Controllable fake that splits [DraftFileBackend.writeAndCommit] into a
/// visible staging step and a gated commit step, exposing the interleaving
/// where a discard during an in-flight save deletes that save's staging so a
/// second save's bytes are committed under the first save's success.
class _InterleavingBackend implements DraftFileBackend {
  final committed = <String, Uint8List>{};
  final staging = <String, Uint8List>{};
  final commits = <Uint8List>[];
  final gate = Completer<void>();
  final stagingReady = Completer<void>();
  bool failCommit = false;
  bool discardRanWhileSavePaused = false;
  bool discardSawStaging = false;
  Object? nextWriteError;

  @override
  String canonicalKey(String name) => name.toLowerCase();

  @override
  Future<Uint8List?> readCommitted(String key) async => committed[key];

  @override
  Future<bool> stagingExists(String key) async => staging.containsKey(key);

  @override
  Future<Uint8List?> readStaging(String key) async => staging[key];

  @override
  Future<void> writeAndCommit(String key, Uint8List bytes) async {
    if (nextWriteError case final error?) {
      nextWriteError = null;
      throw error;
    }
    if (staging.containsKey(key)) {
      throw const DraftFileStoreException(DraftFileFailure.savePending);
    }
    staging[key] = Uint8List.fromList(bytes);
    if (!gate.isCompleted) {
      if (!stagingReady.isCompleted) stagingReady.complete();
      await gate.future;
    }
    if (failCommit) {
      // Staging deliberately retained for recovery, as a real backend does.
      throw const DraftFileStoreException(DraftFileFailure.commit);
    }
    // Commit whatever staging holds now: without store-level serialization
    // this can be a later operation's bytes after a discard + second save.
    final current = staging.remove(key);
    if (current == null) {
      throw const DraftFileStoreException(DraftFileFailure.commit);
    }
    committed[key] = current;
    commits.add(Uint8List.fromList(current));
  }

  @override
  Future<void> commitStaging(String key, Uint8List expected) async {
    if (!listEquals(staging[key], expected)) {
      throw const DraftFileStoreException(DraftFileFailure.commit);
    }
    committed[key] = staging.remove(key)!;
  }

  @override
  Future<void> preserveStaging(String key, Uint8List expected) async {
    if (!listEquals(staging[key], expected) || committed.containsKey(key)) {
      throw const DraftFileStoreException(DraftFileFailure.preserve);
    }
    staging.remove(key);
  }

  @override
  Future<void> discardStaging(String key, {Uint8List? expected}) async {
    if (!gate.isCompleted) discardRanWhileSavePaused = true;
    if (staging.containsKey(key)) discardSawStaging = true;
    if (expected != null && !listEquals(staging[key], expected)) {
      throw const DraftFileStoreException(DraftFileFailure.discard);
    }
    staging.remove(key);
  }
}

void main() {
  late MemoryDraftBackend backend;
  late DraftFileStore store;
  final bytes = Uint8List.fromList([1, 4, 9]);

  setUp(() {
    backend = MemoryDraftBackend();
    store = DraftFileStore(backend: backend, name: 'draft');
  });

  test('rejects empty input without creating staging', () async {
    expect(
      () => DraftFileStore(backend: backend, name: ''),
      throwsArgumentError,
    );
    await expectLater(
      store.save(Uint8List(0)),
      _failure(DraftFileFailure.stage),
    );
    expect(backend.pending, isEmpty);
    expect(await store.load(), isNull);
  });

  test(
    'canonical aliases share bytes; caller buffers do not alias storage',
    () async {
      final input = Uint8List.fromList(bytes);
      final saving = store.save(input);
      input.fillRange(0, input.length, 0);
      await saving;
      final alias = DraftFileStore(backend: backend, name: 'DRAFT');
      final loaded = (await alias.load())!;
      expect(loaded, bytes);
      loaded.fillRange(0, loaded.length, 0);
      expect(await store.load(), bytes);
    },
  );

  test(
    'committed wins over staging; absent, pending and discard differ',
    () async {
      expect(await store.load(), isNull);
      backend.pending['draft'] = bytes;
      await expectLater(store.load(), _failure(DraftFileFailure.savePending));
      await expectLater(
        store.save(bytes),
        _failure(DraftFileFailure.savePending),
      );
      await store.discardPending();
      expect(await store.load(), isNull);
      await store.save(bytes);
      backend.pending['draft'] = Uint8List(3);
      expect(await store.load(), bytes);
      await store.discardPending();
      expect(await store.load(), bytes);
    },
  );

  test(
    'load rechecks committed if a concurrent writer moves staging',
    () async {
      backend.pending['draft'] = bytes;
      backend.onPendingCheck = (key) async {
        backend.committed[key] = backend.pending.remove(key)!;
        return false;
      };
      expect(await store.load(), bytes);
    },
  );

  test(
    'I/O errors are path-free and known OS codes and phases survive',
    () async {
      backend.failRead = true;
      await expectLater(store.load(), _failure(DraftFileFailure.read));
      backend.saveError = StateError('synthetic private path');
      await expectLater(store.save(bytes), _failure(DraftFileFailure.stage));
      backend.saveError = const DraftFileStoreException(
        DraftFileFailure.commit,
        osError: 32,
      );
      await expectLater(
        store.save(bytes),
        _failure(DraftFileFailure.commit, osError: 32),
      );
      backend.discardError = const DraftFileStoreException(
        DraftFileFailure.savePending,
        osError: 32,
      );
      await expectLater(
        store.discardPending(),
        _failure(DraftFileFailure.savePending, osError: 32),
      );
      backend.discardError = StateError('synthetic private path');
      await expectLater(
        store.discardPending(),
        _failure(DraftFileFailure.discard),
      );
    },
  );

  test(
    'mutating operations on one store never overlap; failures do not block',
    () async {
      final interleaving = _InterleavingBackend();
      final serial = DraftFileStore(backend: interleaving, name: 'draft');

      // save([1]) pauses after staging creation.
      final saveOne = serial.save(Uint8List.fromList([1]));
      await interleaving.stagingReady.future;
      expect(interleaving.staging['draft'], orderedEquals([1]));

      // Issued while save([1]) is in flight: without serialization the
      // discard would delete save([1])'s staging and save([2]) would stage
      // [2] before save([1]) commits it under save([1])'s success.
      final discarding = serial.discardPending();
      final saveTwo = serial.save(Uint8List.fromList([2]));
      await Future<void>.delayed(const Duration(milliseconds: 50));

      // Serialized: neither queued operation may touch the backend while
      // save([1]) is paused, so the in-flight staging survives.
      expect(interleaving.discardRanWhileSavePaused, isFalse);
      expect(interleaving.discardSawStaging, isFalse);
      expect(interleaving.staging['draft'], orderedEquals([1]));

      interleaving.gate.complete();
      // The discard waited, then applied to whatever staging existed
      // afterwards: save([1]) committed, leaving no staging, so it is a
      // no-op; both saves succeed with their own bytes (not inverted).
      await discarding;
      await saveOne;
      await saveTwo;
      expect(
        interleaving.commits.map((entry) => entry.toList()).toList(),
        const [
          [1],
          [2],
        ],
      );
      // save([1]) succeeded with [1]: load never returns another
      // operation's bytes under the first save's success.
      expect(await serial.load(), orderedEquals([2]));

      // A failed serialized operation must not poison the chain.
      interleaving.nextWriteError = StateError('synthetic private path');
      await expectLater(
        serial.save(Uint8List.fromList([9])),
        _failure(DraftFileFailure.stage),
      );
      await serial.save(Uint8List.fromList([3]));
      expect(await serial.load(), orderedEquals([3]));
    },
  );

  test(
    'queued unconditional discard refuses after in-flight save fails commit',
    () async {
      final interleaving = _InterleavingBackend()..failCommit = true;
      final serial = DraftFileStore(backend: interleaving, name: 'draft');

      final saving = serial.save(Uint8List.fromList([7]));
      await interleaving.stagingReady.future;
      // Issued while the save is in flight: it must not silently delete the
      // staging the failed save retains for recovery.
      final discarding = serial.discardPending();
      interleaving.gate.complete();

      await expectLater(saving, _failure(DraftFileFailure.commit));
      await expectLater(discarding, _failure(DraftFileFailure.savePending));
      expect(interleaving.staging['draft'], orderedEquals([7]));

      // Issued while idle, the same unconditional discard is the explicit
      // abandoned-staging path and succeeds.
      await serial.discardPending();
      expect(interleaving.staging.containsKey('draft'), isFalse);
    },
  );
}
