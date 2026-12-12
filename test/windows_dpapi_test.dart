import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter_test/flutter_test.dart';
import 'package:kotoha/draft_envelope.dart';
import 'package:kotoha/draft_file_store.dart';
import 'package:kotoha/draft_store.dart';
import 'package:kotoha/protected_key_store.dart';
import 'package:kotoha/windows_draft_aead.dart';
import 'package:kotoha/windows_draft_file_backend.dart';
import 'package:kotoha/windows_protected_key_store.dart';
import 'package:kotoha/workspace.dart';

Future<DraftFileStore> draftFile(Directory directory) async => DraftFileStore(
  backend: await WindowsDraftFileBackend.open(directory: directory),
  name: 'draft',
);

Future<Uint8List> initialize(Directory directory) async =>
    initializeWindowsDraftKey(
      directory: directory,
      draft: await draftFile(directory),
    );

Future<DraftStore> openDraft(Directory directory) async {
  const cng = WindowsDraftAead();
  final file = await draftFile(directory);
  return DraftStore(
    fileStore: file,
    envelope: const DraftEnvelopeCodec(aead: cng, nonce: cng),
    key: await initializeWindowsDraftKey(directory: directory, draft: file),
  );
}

void main() {
  late Directory directory;
  late File file;
  setUp(() async {
    directory = await Directory.systemTemp.createTemp('kotoha-dpapi-');
    addTearDown(() => directory.delete(recursive: true));
    file = File('${directory.path}${Platform.pathSeparator}db-key.dpapi');
  });

  test(
    'DPAPI and CNG draft survives edits and blocks missing-key reset',
    () async {
      final draft = TextWorkspaceDraft(
        sourceLanguage: 'ja',
        sourceText: ' 月の光 🌙\n',
        translations: const [
          ManualTranslationDraft(targetLanguage: 'ar', text: 'ضوء القمر'),
          ManualTranslationDraft(targetLanguage: 'fr', text: 'Clair de lune'),
        ],
      );
      // Compare privately: matcher failures must not print drafts or key bytes.
      Future<TextWorkspaceDraft> check(
        DraftStore store,
        TextWorkspaceDraft expected,
      ) async {
        final actual = await store.load();
        expect(jsonEncode(actual) == jsonEncode(expected), isTrue);
        return actual!;
      }

      try {
        await (await openDraft(directory)).save(draft);
        final editor = await openDraft(directory);
        final loaded = await check(editor, draft);
        final edited = loaded.copyWith(sourceText: '月明かり 🌙');
        await editor.save(edited);
        final reopened = await openDraft(directory);
        await check(reopened, edited);

        final committed = (await reopened.fileStore.load())!;
        await file.delete();
        await expectLater(
          openDraft(directory),
          throwsA(
            isA<ProtectedKeyStoreException>().having(
              (e) => e.failure,
              'failure',
              KeyStoreFailure.draftExists,
            ),
          ),
        );
        expect(await file.exists(), isFalse);
        expect(await File('${file.path}.pending').exists(), isFalse);
        expect(
          listEquals(await (await draftFile(directory)).load(), committed),
          isTrue,
        );
      } on FormatException {
        fail('Draft decoding failed');
      }
    },
    skip: !Platform.isWindows,
  );

  test('real CNG key initialization, DPAPI reopen, and corruption preservation', () async {
    final store = await openWindowsProtectedKeyStore(directory: directory);
    expect(await store.load() == null, isTrue);
    final key = await initialize(directory);
    expect(key.length, 32);
    final original = await file.readAsBytes();
    expect(listEquals(original, key), isFalse);
    final reopened = await openWindowsProtectedKeyStore(directory: directory);
    expect(listEquals(await reopened.load(), key), isTrue);
    expect(listEquals(await initialize(directory), key), isTrue);
    await expectLater(
      reopened.create(Uint8List(32)),
      throwsA(isA<ProtectedKeyStoreException>()),
    );
    expect(listEquals(await file.readAsBytes(), original), isTrue);
    expect(listEquals(await reopened.load(), key), isTrue);
    expect(await File('${file.path}.pending').exists(), isFalse);

    // Keep the format header valid, but truncate the authenticated DPAPI blob.
    final corrupt = Uint8List.fromList(original.take(6).toList());
    await file.writeAsBytes(corrupt, flush: true);
    await expectLater(
      initialize(directory).then<void>((_) {}),
      throwsA(
        isA<ProtectedKeyStoreException>().having(
          (e) => e.failure,
          'failure',
          KeyStoreFailure.unprotect,
        ),
      ),
    );
    expect(listEquals(await file.readAsBytes(), corrupt), isTrue);
    await expectLater(
      reopened.create(key),
      throwsA(isA<ProtectedKeyStoreException>()),
    );
    expect(listEquals(await file.readAsBytes(), corrupt), isTrue);
  }, skip: !Platform.isWindows);

  test('real key-store and initializer races; pending staging blocks reset', () async {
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
    expect(
      listEquals(await stores[0].load(), keys[results.indexOf(true)]),
      isTrue,
    );
    final pending = File('${file.path}.pending');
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
    await expectLater(interrupted.load().then<void>((_) {}), pendingFailure);
    await expectLater(interrupted.create(keys[0]), pendingFailure);
    await expectLater(
      initialize(interruptedDirectory).then<void>((_) {}),
      pendingFailure,
    );
    expect(
      listEquals(await interruptedPending.readAsBytes(), [1, 2, 3]),
      isTrue,
    );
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
    expect(successful.isNotEmpty, isTrue);
    for (final key in successful) {
      expect(listEquals(key, successful.first), isTrue);
    }
    expect(successful.first.length, 32);
    final initializedStore = await openWindowsProtectedKeyStore(
      directory: initializationDirectory,
    );
    expect(listEquals(await initializedStore.load(), successful.first), isTrue);
    expect(
      await File(
        '${initializationDirectory.path}${Platform.pathSeparator}db-key.dpapi.pending',
      ).exists(),
      isFalse,
    );
  }, skip: !Platform.isWindows);
}
