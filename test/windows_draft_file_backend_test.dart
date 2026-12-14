import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kotoha/draft_file_store.dart';
import 'package:kotoha/windows_draft_file_backend.dart';
import 'package:win32/win32.dart';

Matcher _fails(DraftFileFailure failure, {bool native = true}) => throwsA(
  isA<DraftFileStoreException>()
      .having((error) => error.failure, 'phase', failure)
      .having((error) => error.osError, 'OS code', native ? isPositive : isNull)
      .having(
        (error) => error.toString(),
        'path-free description',
        matches(r'^DraftFileStoreException\(\w+, (?:\d+|null)\)$'),
      ),
);

HANDLE _openExclusive(String path, {bool create = false}) => using((arena) {
  final result = CreateFile(
    PCWSTR(path.toNativeUtf16(allocator: arena)),
    create ? GENERIC_WRITE | DELETE : GENERIC_READ,
    FILE_SHARE_NONE,
    null,
    create ? CREATE_NEW : OPEN_EXISTING,
    FILE_ATTRIBUTE_NORMAL,
    null,
  );
  if (result.value == INVALID_HANDLE_VALUE) {
    throw StateError('Synthetic lock setup failed (${result.error.code})');
  }
  return result.value;
});

/// Holds the native exclusive CREATE_NEW handle in a spawned isolate until
/// the control port signals release, then reports completion or the error
/// text on the done port. Spawned by entry point with a sendable message
/// because a closure inside the async test would capture the whole test
/// context, including the store's unsendable tail future.
Future<void> _holdExclusiveEntry(List<Object?> message) async {
  final path = message[0] as String;
  final ready = message[1] as SendPort;
  final done = message[2] as SendPort;
  final control = ReceivePort();
  HANDLE? handle;
  var sentControl = false;
  String? failure;
  try {
    handle = _openExclusive(path, create: true);
    ready.send(control.sendPort);
    sentControl = true;
    await control.first.timeout(const Duration(seconds: 15));
  } catch (error) {
    failure = error.toString();
  } finally {
    control.close();
    if (handle != null) CloseHandle(handle);
  }
  // Signal only after the finally block closed the handle, so the receiving
  // isolate cannot race the still-open FILE_SHARE_NONE entry.
  (sentControl ? done : ready).send(failure);
}

void main() {
  test('construction refuses other platforms without touching disk', () async {
    await expectLater(
      WindowsDraftFileBackend.open(),
      _fails(DraftFileFailure.unsupportedPlatform, native: false),
    );
  }, skip: Platform.isWindows);

  test('only ambiguous attribute failures get one fresh observation', () {
    const unknown = Win32Result(value: 0xffffffff, error: ERROR_SUCCESS);
    const missing = Win32Result(value: 0xffffffff, error: ERROR_FILE_NOT_FOUND);
    const parent = Win32Result(value: 0xffffffff, error: ERROR_PATH_NOT_FOUND);
    bool check(List<Win32Result<int>> results) =>
        WindowsDraftFileBackend.regularEntryFromProbe(
          () => results.removeAt(0),
          DraftFileFailure.read,
        );

    expect(check([unknown, missing]), isFalse);
    expect(
      () => check([unknown, unknown]),
      throwsA(
        isA<DraftFileStoreException>()
            .having((e) => e.failure, 'phase', DraftFileFailure.read)
            .having((e) => e.osError, 'OS code', 0),
      ),
    );
    expect(() => check([parent]), _fails(DraftFileFailure.read));
    expect(
      () => check([
        unknown,
        const Win32Result(
          value: FILE_ATTRIBUTE_REPARSE_POINT,
          error: ERROR_SUCCESS,
        ),
      ]),
      _fails(DraftFileFailure.read, native: false),
    );
  });

  test(
    'only unreviewed discard can confirm absence after an ambiguous open',
    () {
      const discard = DraftFileFailure.discard;
      const missing = Win32Result(
        value: 0xffffffff,
        error: ERROR_FILE_NOT_FOUND,
      );
      const present = Win32Result(
        value: FILE_ATTRIBUTE_NORMAL,
        error: ERROR_SUCCESS,
      );
      void check(
        WIN32_ERROR code, {
        Uint8List? expected,
        Win32Result<int>? attributes,
      }) => WindowsDraftFileBackend.handleOpenFailure(
        discard,
        expected,
        code,
        () => attributes!,
      );
      final ambiguous = throwsA(
        isA<DraftFileStoreException>()
            .having((e) => e.failure, 'phase', discard)
            .having((e) => e.osError, 'OS code', 0),
      );

      check(ERROR_FILE_NOT_FOUND);
      check(ERROR_SUCCESS, attributes: missing);
      expect(() => check(ERROR_SUCCESS, attributes: present), ambiguous);
      expect(() => check(ERROR_SUCCESS, expected: Uint8List(0)), ambiguous);
      expect(
        () => check(ERROR_SHARING_VIOLATION),
        _fails(DraftFileFailure.savePending),
      );
    },
  );

  test('staging open rechecks only a contradictory result', () {
    final valid = HANDLE(Pointer.fromAddress(0x1234));
    Win32Result<HANDLE> run(List<Win32Result<HANDLE>> results) =>
        WindowsDraftFileBackend.openWithRecheck(() => results.removeAt(0));
    final contradictory = Win32Result(
      value: INVALID_HANDLE_VALUE,
      error: ERROR_SUCCESS,
    );
    final opened = Win32Result(value: valid, error: ERROR_SUCCESS);
    final sharing = Win32Result(
      value: INVALID_HANDLE_VALUE,
      error: ERROR_SHARING_VIOLATION,
    );

    final recovered = [contradictory, opened];
    expect(run(recovered).value, valid);
    expect(recovered, isEmpty);

    final rejected = [contradictory, sharing];
    expect(run(rejected).error, ERROR_SHARING_VIOLATION);
    expect(rejected, isEmpty);

    final ordinary = [sharing, opened];
    expect(run(ordinary).error, ERROR_SHARING_VIOLATION);
    expect(ordinary, hasLength(1));

    final validOpen = [opened, sharing];
    expect(run(validOpen).value, valid);
    expect(validOpen, hasLength(1));

    final twice = [contradictory, contradictory, opened];
    expect(run(twice).error, ERROR_SUCCESS);
    expect(twice, hasLength(1));
  });

  group('Windows filesystem', skip: !Platform.isWindows, () {
    const name = '../\\COM1:日本語. \u0000';
    final first = Uint8List.fromList([0, 9, 255, 7]);
    // Exercise multiple native writes as well as the small envelope case.
    final second = Uint8List.fromList(List.generate(65539, (i) => i & 255));
    late Directory root;
    late WindowsDraftFileBackend backend;
    late DraftFileStore store;
    late File pending;
    late File committed;

    setUp(() async {
      root = await Directory.systemTemp.createTemp('kd-');
      addTearDown(() => root.delete(recursive: true));
      backend = await WindowsDraftFileBackend.open(directory: root);
      final key = backend.canonicalKey(name);
      pending = File('${root.path}\\$key.pending');
      committed = File('${root.path}\\$key.draft');
      store = DraftFileStore(backend: backend, name: name);
    });

    test(
      'uses bounded opaque filenames and reopens and replaces exact bytes',
      () async {
        final key = backend.canonicalKey(name);
        expect(key, matches(r'^[a-f0-9]{64}$'));
        expect(backend.canonicalKey(name.toLowerCase()), isNot(key));
        expect(backend.canonicalKey('a' * 4096), hasLength(64));
        await expectLater(
          backend.writeAndCommit('..\\escape', first),
          _fails(DraftFileFailure.stage, native: false),
        );
        expect(await store.load(), isNull);
        await store.discardPending();
        await store.save(first);
        final reopenedBackend = await WindowsDraftFileBackend.open(
          directory: root,
        );
        expect(reopenedBackend.canonicalKey(name), key);
        final reopened = DraftFileStore(backend: reopenedBackend, name: name);
        expect(await reopened.load(), first);
        await reopened.save(second);
        expect(await store.load(), second);
        expect(await root.list().map((entry) => entry.path).toList(), [
          committed.path,
        ]);
      },
    );

    test('a blocked replacement leaves prior committed bytes and staged bytes intact', () async {
      await store.save(first);
      final lock = _openExclusive(committed.path);
      try {
        await expectLater(store.load(), _fails(DraftFileFailure.read));
        await expectLater(store.save(second), _fails(DraftFileFailure.commit));
        await expectLater(
          store.resumePending(second),
          _fails(DraftFileFailure.commit),
        );
      } finally {
        CloseHandle(lock);
      }
      expect(await store.load(), first);
      expect(await store.inspectPending(), second);
      await expectLater(
        store.save(first),
        _fails(DraftFileFailure.savePending),
      );
      final changed = Uint8List.fromList(second);
      changed.last ^= 1;
      for (final reviewed in [changed, second.sublist(0, second.length - 1)]) {
        await expectLater(
          store.resumePending(reviewed),
          _fails(DraftFileFailure.commit, native: false),
        );
        await expectLater(
          store.discardPending(expected: reviewed),
          _fails(DraftFileFailure.discard, native: false),
        );
      }
      expect(await pending.readAsBytes(), second);
      expect(await store.load(), first);
      await store.discardPending(expected: second);
      await expectLater(
        store.discardPending(expected: second),
        _fails(DraftFileFailure.discard),
      );
      expect(await pending.exists(), isFalse);
      expect(await store.load(), first);
      await pending.writeAsBytes(second);
      await store.resumePending(second);
      expect(await pending.exists(), isFalse);
      expect(await store.load(), second);
    });

    test('reviewed operations refuse multiply linked staging', () async {
      await pending.writeAsBytes(second);
      final alias = File('${pending.path}.alias');
      final createLink = DynamicLibrary.open('kernel32.dll')
          .lookupFunction<
            Int32 Function(Pointer<Utf16>, Pointer<Utf16>, Pointer<Void>),
            int Function(Pointer<Utf16>, Pointer<Utf16>, Pointer<Void>)
          >('CreateHardLinkW');
      using((arena) {
        expect(
          createLink(
            alias.path.toNativeUtf16(allocator: arena),
            pending.path.toNativeUtf16(allocator: arena),
            nullptr,
          ),
          isNot(0),
        );
      });
      await expectLater(
        store.preservePending(second),
        _fails(DraftFileFailure.preserve, native: false),
      );
      expect(await store.readCommitted(), isNull);
      await committed.writeAsBytes(first);
      await expectLater(
        store.resumePending(second),
        _fails(DraftFileFailure.commit, native: false),
      );
      await expectLater(
        store.discardPending(expected: second),
        _fails(DraftFileFailure.discard, native: false),
      );
      expect(await pending.readAsBytes(), second);
      expect(await alias.readAsBytes(), second);
      expect(await store.load(), first);
    });

    test(
      'save and discard cannot take staging held in another isolate',
      () async {
        // Hold the same native exclusive CREATE_NEW handle a live writer holds.
        // Synchronize explicitly, not by relying on save/flush timing.
        final ready = ReceivePort();
        final path = pending.path;
        final report = ready.sendPort;
        final finished = ReceivePort();
        Object? control;
        try {
          await Isolate.spawn(_holdExclusiveEntry, [
            path,
            report,
            finished.sendPort,
          ]);
          control = await ready.first.timeout(const Duration(seconds: 15));
          expect(control, isA<SendPort>());
          await expectLater(
            store.load(),
            _fails(DraftFileFailure.savePending, native: false),
          );
          await expectLater(
            store.resumePending(first),
            _fails(DraftFileFailure.savePending),
          );
          await expectLater(
            store.inspectPending(),
            _fails(DraftFileFailure.savePending),
          );
          await expectLater(
            store.save(first),
            _fails(DraftFileFailure.savePending),
          );
          await expectLater(
            store.discardPending(expected: Uint8List(0)),
            _fails(DraftFileFailure.savePending),
          );
        } finally {
          try {
            if (control is SendPort) {
              control.send(null);
              final outcome = await finished.first.timeout(
                const Duration(seconds: 15),
              );
              expect(outcome, isNull, reason: '$outcome');
            }
          } finally {
            ready.close();
            finished.close();
          }
        }
        expect(await pending.readAsBytes(), isEmpty);
        expect(await committed.exists(), isFalse);
        await store.discardPending(expected: Uint8List(0));
        expect(await store.load(), isNull);
        await store.save(first);
        expect(await store.load(), first);
      },
    );

    test(
      'wrong entry type and missing support directory are not absence',
      () async {
        final notAFile = await Directory(pending.path).create();
        await expectLater(
          store.load(),
          _fails(DraftFileFailure.read, native: false),
        );
        await expectLater(
          store.discardPending(),
          _fails(DraftFileFailure.discard),
        );
        await expectLater(
          store.inspectPending(),
          _fails(DraftFileFailure.read, native: false),
        );
        await expectLater(
          store.resumePending(first),
          _fails(DraftFileFailure.commit),
        );
        await notAFile.delete();
        final subdir = await root.createTemp('gone-');
        final opened = await WindowsDraftFileBackend.open(directory: subdir);
        await subdir.delete();
        final gone = DraftFileStore(backend: opened, name: name);
        await expectLater(gone.load(), _fails(DraftFileFailure.read));
        await expectLater(gone.save(first), _fails(DraftFileFailure.stage));
        await expectLater(
          gone.discardPending(),
          _fails(DraftFileFailure.discard),
        );
      },
    );
  });
}
