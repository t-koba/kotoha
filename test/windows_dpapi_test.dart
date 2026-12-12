import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:kotoha/draft_file_store.dart';
import 'package:kotoha/protected_key_store.dart';
import 'package:kotoha/windows_draft_file_backend.dart';
import 'package:kotoha/windows_protected_key_store.dart';

Future<Uint8List> initialize(Directory directory) async =>
    initializeWindowsDraftKey(
      directory: directory,
      draft: DraftFileStore(
        backend: await WindowsDraftFileBackend.open(directory: directory),
        name: 'draft',
      ),
    );

void main() {
  test('real CNG key initialization, DPAPI reopen, and corruption preservation', () async {
    final directory = await Directory.systemTemp.createTemp('kotoha-dpapi-');
    addTearDown(() => directory.delete(recursive: true));
    final store = await openWindowsProtectedKeyStore(directory: directory);
    expect(await store.load(), isNull);
    final key = await initialize(directory);
    expect(key, hasLength(32));
    final file = File('${directory.path}${Platform.pathSeparator}db-key.dpapi');
    final original = await file.readAsBytes();
    expect(original, isNot(equals(key)));
    final reopened = await openWindowsProtectedKeyStore(directory: directory);
    expect(await reopened.load(), key);
    expect(await initialize(directory), key);
    await expectLater(
      reopened.create(Uint8List(32)),
      throwsA(isA<ProtectedKeyStoreException>()),
    );
    expect(await file.readAsBytes(), original);
    expect(await reopened.load(), key);
    expect(await File('${file.path}.pending').exists(), isFalse);

    // Keep the format header valid, but truncate the authenticated DPAPI blob.
    final corrupt = Uint8List.fromList(original.take(6).toList());
    await file.writeAsBytes(corrupt, flush: true);
    await expectLater(
      initialize(directory),
      throwsA(
        isA<ProtectedKeyStoreException>().having(
          (e) => e.failure,
          'failure',
          KeyStoreFailure.unprotect,
        ),
      ),
    );
    expect(await file.readAsBytes(), corrupt);
    await expectLater(
      reopened.create(key),
      throwsA(isA<ProtectedKeyStoreException>()),
    );
    expect(await file.readAsBytes(), corrupt);
  }, skip: !Platform.isWindows);

  test('real key-store and initializer races; pending staging blocks reset', () async {
    final directory = await Directory.systemTemp.createTemp(
      'kotoha-dpapi-race-',
    );
    addTearDown(() => directory.delete(recursive: true));
    final stores = await Future.wait(
      List.generate(
        2,
        (_) => openWindowsProtectedKeyStore(directory: directory),
      ),
    );
    final keys = [Uint8List(32), Uint8List.fromList(List.filled(32, 1))];
    final results = await Future.wait(
      List.generate(2, (i) async {
        try {
          await stores[i].create(keys[i]);
          return true;
        } on ProtectedKeyStoreException {
          return false;
        }
      }),
    );
    expect(results.where((won) => won), hasLength(1));
    expect(await stores[0].load(), keys[results.indexOf(true)]);
    final pending = File(
      '${directory.path}${Platform.pathSeparator}db-key.dpapi.pending',
    );
    expect(await pending.exists(), isFalse);

    final interruptedDirectory = await directory.createTemp('interrupted-');
    final interrupted = await openWindowsProtectedKeyStore(
      directory: interruptedDirectory,
    );
    final interruptedPending = File(
      '${interruptedDirectory.path}${Platform.pathSeparator}db-key.dpapi.pending',
    );
    await interruptedPending.writeAsBytes([1, 2, 3]);
    final pendingFailure = throwsA(
      isA<ProtectedKeyStoreException>().having(
        (e) => e.failure,
        'failure',
        KeyStoreFailure.creationPending,
      ),
    );
    await expectLater(interrupted.load(), pendingFailure);
    await expectLater(interrupted.create(keys[0]), pendingFailure);
    await expectLater(initialize(interruptedDirectory), pendingFailure);
    expect(await interruptedPending.readAsBytes(), [1, 2, 3]);
    expect(
      await File(
        '${interruptedDirectory.path}${Platform.pathSeparator}db-key.dpapi',
      ).exists(),
      isFalse,
    );

    final initializationDirectory = await directory.createTemp('init-race-');
    final start = Completer<void>();
    final attempts = List.generate(2, (_) async {
      await start.future;
      try {
        return await initialize(initializationDirectory);
      } on ProtectedKeyStoreException catch (error) {
        expect(error.failure, KeyStoreFailure.creationPending);
        return null;
      }
    });
    start.complete();
    final initialized = await Future.wait(attempts);
    final successful = initialized.whereType<Uint8List>().toList();
    expect(successful, isNotEmpty);
    for (final key in successful) {
      expect(key, successful.first);
    }
    expect(successful.first, hasLength(32));
    final initializedStore = await openWindowsProtectedKeyStore(
      directory: initializationDirectory,
    );
    expect(await initializedStore.load(), successful.first);
    expect(
      await File(
        '${initializationDirectory.path}${Platform.pathSeparator}db-key.dpapi.pending',
      ).exists(),
      isFalse,
    );
  }, skip: !Platform.isWindows);
}
