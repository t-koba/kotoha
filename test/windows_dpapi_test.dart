import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter_test/flutter_test.dart';
import 'package:kotoha/draft_envelope.dart';
import 'package:kotoha/draft_file_store.dart';
import 'package:kotoha/draft_store.dart';
import 'package:kotoha/protected_key_store.dart';
import 'package:kotoha/windows_draft_file_backend.dart';
import 'package:kotoha/windows_draft_store.dart';
import 'package:kotoha/windows_protected_key_store.dart';
import 'package:kotoha/workspace.dart';

Future<DraftFileStore> draftFile(Directory directory) async => DraftFileStore(
  backend: await WindowsDraftFileBackend.open(
    directory: Directory('${directory.path}\\drafts'),
  ),
  name: 'draft',
);

Future<Uint8List> initialize(Directory directory) async =>
    initializeWindowsDraftKey(
      directory: directory,
      draft: await draftFile(directory),
    );

Future<String> saveInPeer(String path) => Isolate.run(
  () =>
      WindowsDraftStore(directory: Directory(path))
          .save(TextWorkspaceDraft.empty(), expectedRevision: null),
);

class _EditingDraft extends TextWorkspaceDraft {
  _EditingDraft()
    : super(
        sourceLanguage: '',
        sourceText: '',
        translations: [ManualTranslationDraft.empty()],
      );

  String edit = 'before';

  @override
  String get sourceText => edit;
}

void main() {
  late Directory directory;
  late File file;
  setUp(() async {
    directory = await Directory.systemTemp.createTemp('kotoha-dpapi-');
    addTearDown(() => directory.delete(recursive: true));
    file = File('${directory.path}${Platform.pathSeparator}db-key.dpapi');
  });

  WindowsDraftStore client() => WindowsDraftStore(directory: directory);

  test('independent Windows clients refuse a held profile lock', () async {
    final lock = File('${directory.path}\\draft.lock');
    final owner = await lock.open(mode: FileMode.append);
    try {
      await owner.lock(FileLock.exclusive, 0, 1);
      final busy = throwsA(
        isA<DraftFileStoreException>().having(
          (e) => e.failure,
          'failure',
          DraftFileFailure.lock,
        ),
      );
      await expectLater(client().load(), busy);
      await expectLater(client().inspectPending(), busy);
      await expectLater(client().pendingRevision(), busy);
      await expectLater(
        client().preservePending(pendingRevision: 'reviewed'),
        busy,
      );
      await expectLater(
        client().discardPending(
          pendingRevision: 'reviewed',
          expectedRevision: 'kept',
        ),
        busy,
      );
      await expectLater(
        client().resumePending(
          pendingRevision: 'reviewed',
          expectedRevision: null,
        ),
        busy,
      );
      await expectLater(saveInPeer(directory.path), busy);
      expect(await file.exists(), isFalse);
      await owner.unlock(0, 1);
    } finally {
      await owner.close();
    }
    expect(await client().load() == null, isTrue);
    expect(await file.exists(), isFalse);
    final editing = _EditingDraft();
    final saving = client().save(editing, expectedRevision: null);
    editing.edit = 'after';
    await saving;
    expect((await client().load())?.draft.sourceText == 'before', isTrue);
    expect(await lock.length(), 0);
  }, skip: !Platform.isWindows);

  test('first save: discard empty staging but preserve partial bytes without replacement', () async {
    final key = await initialize(directory);
    key.fillRange(0, key.length, 0);
    final root = Directory('${directory.path}\\drafts');
    final backend = await WindowsDraftFileBackend.open(directory: root);
    final stem = '${root.path}\\${backend.canonicalKey('draft')}';
    final pending = File('$stem.pending');
    await pending.create();
    final store = client();
    final empty = (await store.pendingRevision())!;
    Future<void> discard(String reviewed) => client().discardPending(
      pendingRevision: reviewed,
      expectedRevision: null,
    );
    final conflict = throwsA(isA<DraftConflict>());
    await expectLater(discard('stale'), conflict);
    expect(await pending.length(), 0);
    await discard(empty);
    expect(await store.load(), isNull);

    final partial = Uint8List(64 * 1024)..last = 1;
    await pending.writeAsBytes(partial);
    await expectLater(discard(empty), conflict);
    final revision = (await store.pendingRevision())!;
    await expectLater(discard(revision), conflict);
    final recovery = File('$stem.$revision.recovery');
    await recovery.writeAsBytes([9]);
    Future<void> preserve() =>
        client().preservePending(pendingRevision: revision);
    await expectLater(
      preserve(),
      throwsA(
        isA<DraftFileStoreException>().having(
          (e) => e.failure,
          'failure',
          DraftFileFailure.preserve,
        ),
      ),
    );
    expect(await recovery.readAsBytes(), [9]);
    expect(await pending.readAsBytes(), partial);
    await recovery.delete();
    await preserve();
    expect(await pending.exists(), isFalse);
    expect(await store.load(), isNull);
    final saved = await store.save(
      TextWorkspaceDraft.empty(),
      expectedRevision: null,
    );
    expect((await client().load())!.revision, saved);
    expect(await recovery.readAsBytes(), partial);
    await pending.create();
    await expectLater(discard(empty), conflict);
    expect(await pending.length(), 0);
    expect((await store.load())!.revision, saved);
  }, skip: !Platform.isWindows);

  test(
    'resume publishes reviewed staging and never replaces a missing key',
    () async {
      final store = client();
      expect(await store.inspectPending() == null, isTrue);
      expect(await file.exists(), isFalse);
      final draft = TextWorkspaceDraft.empty();
      final first = await store.save(draft, expectedRevision: null);
      final data = await draftFile(directory);
      final prior = (await data.load())!;
      final next = await store.save(
        draft.copyWith(sourceText: 'edited'),
        expectedRevision: first,
      );
      final candidate = (await data.load())!;
      final root = Directory('${directory.path}\\drafts');
      final backend = await WindowsDraftFileBackend.open(directory: root);
      final stem = '${root.path}\\${backend.canonicalKey('draft')}';
      final committed = File('$stem.draft');
      final pending = await committed.rename('$stem.pending');
      final interrupted = throwsA(
        isA<DraftFileStoreException>().having(
          (e) => e.failure,
          'failure',
          DraftFileFailure.savePending,
        ),
      );
      await expectLater(store.load(), interrupted);
      expect((await store.inspectPending())?.revision, next);
      expect(await committed.exists(), isFalse);
      Future<String> resume(String? expected) => client().resumePending(
        pendingRevision: next,
        expectedRevision: expected,
      );
      expect(await resume(null), next);
      expect(await pending.exists(), isFalse);
      await committed.rename(pending.path);
      await committed.writeAsBytes(prior);
      expect(
        (await store.inspectPending())?.draft.sourceText == 'edited',
        isTrue,
      );
      expect((await store.load())?.revision, first);
      expect(listEquals(await pending.readAsBytes(), candidate), isTrue);
      await expectLater(resume(null), throwsA(isA<DraftConflict>()));
      expect(await resume(first), next);
      expect(listEquals(await committed.readAsBytes(), candidate), isTrue);
      expect(await pending.exists(), isFalse);
      await committed.writeAsBytes(prior);
      candidate.last ^= 1;
      await pending.writeAsBytes(candidate);
      await expectLater(
        store.inspectPending(),
        throwsA(isA<DraftEnvelopeException>()),
      );
      expect(listEquals(await committed.readAsBytes(), prior), isTrue);
      Future<void> discard(String reviewed) => client().discardPending(
        pendingRevision: reviewed,
        expectedRevision: first,
      );
      final malformed = (await store.pendingRevision())!;
      await expectLater(discard(next), throwsA(isA<DraftConflict>()));
      await discard(malformed);
      expect(await pending.exists(), isFalse);
      expect(listEquals(await committed.readAsBytes(), prior), isTrue);
      await store.save(draft, expectedRevision: first);
      await committed.writeAsBytes(prior);
      await pending.writeAsBytes(candidate);
      await file.delete();
      await expectLater(
        discard(malformed),
        throwsA(
          isA<ProtectedKeyStoreException>().having(
            (e) => e.failure,
            'failure',
            KeyStoreFailure.draftExists,
          ),
        ),
      );
      await committed.delete();
      await expectLater(store.inspectPending(), interrupted);
      await expectLater(resume(null), interrupted);
      expect(await file.exists(), isFalse);
      expect(await File('${file.path}.pending').exists(), isFalse);
      expect(listEquals(await pending.readAsBytes(), candidate), isTrue);
    },
    skip: !Platform.isWindows,
  );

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
      Future<DraftSnapshot> check(
        WindowsDraftStore store,
        TextWorkspaceDraft expected,
      ) async {
        final actual = await store.load();
        expect(jsonEncode(actual?.draft) == jsonEncode(expected), isTrue);
        return actual!;
      }

      try {
        final editor = client(), peer = client();
        final created = await editor.save(draft, expectedRevision: null);
        final protected = await file.readAsBytes();
        final conflict = throwsA(isA<DraftConflict>());
        await expectLater(
          peer.save(TextWorkspaceDraft.empty(), expectedRevision: null),
          conflict,
        );
        final loaded = await check(editor, draft);
        final stale = await check(peer, draft);
        expect(stale.revision, created);
        final edited = loaded.draft.copyWith(sourceText: '月明かり 🌙');
        final next = await editor.save(
          edited,
          expectedRevision: loaded.revision,
        );
        final data = await draftFile(directory);
        final before = await data.load();
        await expectLater(
          peer.save(draft, expectedRevision: stale.revision),
          conflict,
        );
        expect(listEquals(await data.load(), before), isTrue);
        expect(listEquals(await file.readAsBytes(), protected), isTrue);
        final fresh = await check(peer, edited);
        expect(fresh.revision, next);
        final merged = fresh.draft.copyWith(sourceText: '月明かり 🌙!');
        final saved = await peer.save(merged, expectedRevision: fresh.revision);
        final reopened = client();
        expect((await check(reopened, merged)).revision, saved);
        final committed = (await data.load())!;
        await file.delete();
        final missing = throwsA(
          isA<ProtectedKeyStoreException>().having(
            (e) => e.failure,
            'failure',
            KeyStoreFailure.draftExists,
          ),
        );
        await expectLater(reopened.load(), missing);
        await expectLater(
          client().save(draft, expectedRevision: saved),
          missing,
        );
        expect(await file.exists(), isFalse);
        expect(await File('${file.path}.pending').exists(), isFalse);
        expect(
          listEquals(await (await draftFile(directory)).load(), committed),
          isTrue,
        );
        await file.writeAsBytes(protected, flush: true);
        await check(client(), merged);

        await file.delete();
        await Directory('${directory.path}\\drafts').delete(recursive: true);
        await expectLater(peer.save(draft, expectedRevision: saved), conflict);
        expect(await file.exists(), isFalse);
        expect(await File('${file.path}.pending').exists(), isFalse);
        expect(await (await draftFile(directory)).load() == null, isTrue);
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
