import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:kotoha/draft_file_store.dart';

class _MemoryBackend implements DraftFileBackend {
  final committed = <String, Uint8List>{};
  final pending = <String, Uint8List>{};
  bool failRead = false;
  Object? saveError;
  Object? discardError;
  Future<bool> Function(String)? onPendingCheck;

  @override
  String canonicalKey(String name) => name.toLowerCase();

  @override
  Future<Uint8List?> readCommitted(String key) async {
    if (failRead) throw StateError('synthetic private path');
    return committed[key];
  }

  @override
  Future<bool> stagingExists(String key) async =>
      await onPendingCheck?.call(key) ?? pending.containsKey(key);

  @override
  Future<void> writeAndCommit(String key, Uint8List bytes) async {
    if (saveError case final error?) throw error;
    if (pending.containsKey(key)) {
      throw const DraftFileStoreException(DraftFileFailure.savePending);
    }
    committed[key] = bytes;
  }

  @override
  Future<void> discardStaging(String key) async {
    if (discardError case final error?) throw error;
    pending.remove(key);
  }
}

Matcher _failure(DraftFileFailure failure, {int? osError}) => throwsA(
  isA<DraftFileStoreException>().having(
    (error) => error.toString(),
    'path-free description',
    'DraftFileStoreException(${failure.name}, $osError)',
  ),
);

void main() {
  late _MemoryBackend backend;
  late DraftFileStore store;
  final bytes = Uint8List.fromList([1, 4, 9]);

  setUp(() {
    backend = _MemoryBackend();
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
}
