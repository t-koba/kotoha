import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:kotoha/draft_file_store.dart';
import 'package:kotoha/draft_key_initializer.dart';
import 'package:kotoha/protected_key_store.dart';
import 'package:kotoha/windows_protected_key_store.dart';

import 'memory_draft_backend.dart';

Matcher fails(KeyStoreFailure failure) => throwsA(
  isA<ProtectedKeyStoreException>().having(
    (error) => error.failure,
    'failure',
    failure,
  ),
);

// Fault boundaries deliberately have no reset/delete/replace operations.
class MemoryKeyFile implements ProtectedKeyFile {
  Uint8List? bytes;
  Exception? readError;
  Exception? createError;
  Exception? afterCreateError;
  FutureOr<void> Function()? beforeCreate;
  void Function()? afterCreate;
  int reads = 0;
  int creates = 0;

  @override
  Future<Uint8List?> read() async {
    reads++;
    if (readError != null) throw readError!;
    return bytes == null ? null : Uint8List.fromList(bytes!);
  }

  @override
  Future<void> create(Uint8List ciphertext) async {
    creates++;
    await beforeCreate?.call();
    if (createError != null) throw createError!;
    if (bytes != null) {
      throw const ProtectedKeyStoreException(KeyStoreFailure.alreadyExists);
    }
    bytes = Uint8List.fromList(ciphertext);
    afterCreate?.call();
    if (afterCreateError != null) throw afterCreateError!;
  }
}

// Reversible synthetic transform only; NOT encryption or a production backend.
class SyntheticProtector implements KeyProtector {
  Exception? protectError;
  Exception? unprotectError;
  int decrypts = 0;

  @override
  Uint8List protect(Uint8List key) {
    if (protectError != null) throw protectError!;
    return Uint8List.fromList(key.map((byte) => byte ^ 0xa5).toList());
  }

  @override
  Uint8List unprotect(Uint8List ciphertext) {
    decrypts++;
    if (unprotectError != null) throw unprotectError!;
    return protect(ciphertext);
  }
}

class ReadFaultFile extends Fake implements File {
  ReadFaultFile(this.original, this.error);
  final File original;
  final FileSystemException error;

  @override
  String get path => original.path;

  @override
  Future<Uint8List> readAsBytes() async => throw error;
}

class MissingThenReadFaultFile extends Fake implements File {
  MissingThenReadFaultFile(this.path, this.recheckError);

  @override
  final String path;
  final FileSystemException recheckError;
  var _reads = 0;

  @override
  Future<Uint8List> readAsBytes() async {
    if (_reads++ == 0) {
      throw FileSystemException(
        'injected initial absence',
        path,
        OSError('', 2),
      );
    }
    throw recheckError;
  }
}

class PublishingFile extends Fake implements File {
  PublishingFile(this.original, this.ciphertext);

  final File original;
  final Uint8List ciphertext;
  var _firstRead = true;

  @override
  String get path => original.path;

  @override
  Future<Uint8List> readAsBytes() async {
    if (_firstRead) {
      _firstRead = false;
      // Model a destination read that observed absence, whose error is
      // delivered after a concurrent creator publishes its pending bytes.
      final pending = File('$path.pending');
      await pending.writeAsBytes(ciphertext, flush: true);
      await pending.rename(path);
      throw FileSystemException(
        'injected stale not-found read',
        path,
        OSError('', 2),
      );
    }
    return original.readAsBytes();
  }
}

void main() {
  late MemoryDraftBackend backend;
  late DraftFileStore draft;
  setUp(() {
    backend = MemoryDraftBackend();
    draft = DraftFileStore(backend: backend, name: 'draft');
  });
  final key = Uint8List.fromList(List.generate(32, (i) => i));
  late MemoryKeyFile file;
  late SyntheticProtector protector;
  late ProtectedKeyStore store;

  setUp(() {
    file = MemoryKeyFile();
    protector = SyntheticProtector();
    store = ProtectedKeyStore(file: file, protector: protector);
  });

  group('explicit draft key initialization', () {
    late int generations;
    late Uint8List generated;

    Future<Uint8List> initialize({ProtectedKeyStore? using, int marker = 7}) =>
        initializeDraftKey(
          using ?? store,
          draft: draft,
          generate: (length) {
            generations++;
            expect(length, 32);
            generated = Uint8List(length)..fillRange(0, length, marker);
            return generated;
          },
        );

    setUp(() => generations = 0);

    test('missing key requires confirmed draft absence', () async {
      Future<void> refused(Matcher failure) async {
        await expectLater(initialize(), failure);
        expect(generations, 0);
        expect(file.creates, 0);
        expect(file.bytes, isNull);
      }

      for (final bytes in [
        Uint8List(0),
        Uint8List.fromList([1]),
      ]) {
        backend.committed['draft'] = bytes;
        await refused(fails(KeyStoreFailure.draftExists));
        expect(backend.committed.remove('draft'), same(bytes));
      }
      backend.pending['draft'] = Uint8List.fromList([2]);
      for (final failure in [
        DraftFileFailure.savePending,
        DraftFileFailure.read,
      ]) {
        backend.failRead = failure == DraftFileFailure.read;
        await refused(
          throwsA(
            isA<DraftFileStoreException>().having(
              (e) => e.failure,
              'failure',
              failure,
            ),
          ),
        );
        expect(backend.pending['draft'], [2]);
        expect(backend.committed, isEmpty);
      }
    });

    test(
      'only explicit initialization generates; reopen uses the committed key',
      () async {
        expect(await store.load(), isNull);
        expect(file.creates, 0);
        final first = await initialize();
        expect(first, List.filled(32, 7));
        expect(protector.decrypts, 1);
        expect(generated, everyElement(0));
        expect(file.bytes, isNot(equals(first)));
        final original = Uint8List.fromList(file.bytes!);
        final reopened = ProtectedKeyStore(file: file, protector: protector);
        expect(await reopened.load(), first);
        expect(await initialize(using: reopened, marker: 8), first);
        expect(file.bytes, original);
        expect(file.creates, 1);
        expect(generations, 1);
      },
    );

    for (final failure in [
      KeyStoreFailure.create,
      KeyStoreFailure.format,
      KeyStoreFailure.read,
      KeyStoreFailure.unprotect,
    ]) {
      test('reported success requires protected readback: $failure', () async {
        file.afterCreate = () {
          switch (failure) {
            case KeyStoreFailure.create:
              file.bytes = null;
            case KeyStoreFailure.format:
              file.bytes = file.bytes!.sublist(0, file.bytes!.length - 1);
            case KeyStoreFailure.read:
              file.readError = const FileSystemException('private diagnostic');
            case KeyStoreFailure.unprotect:
              protector.unprotectError = const FormatException(
                'private diagnostic',
              );
            default:
              fail('unexpected fault');
          }
        };
        await expectLater(initialize(), fails(failure));
        expect(file.reads, 2);
        expect(file.creates, 1);
        expect(generations, 1);
        expect(generated, everyElement(0));
      });
    }

    test(
      'even matching mutations of input and publication fail closed',
      () async {
        file.afterCreate = () {
          generated.last ^= 1;
          file.bytes!.last ^= 1;
        };
        await expectLater(initialize(), fails(KeyStoreFailure.create));
        expect(file.reads, 2);
        expect(file.creates, 1);
        expect(generations, 1);
        expect(generated, everyElement(0));
        expect((await store.load())!.last, 6);
      },
    );

    test(
      'two creators seeing absence converge on the same committed key',
      () async {
        final peer = ProtectedKeyStore(file: file, protector: protector);
        final bothCreating = Completer<void>();
        file.beforeCreate = () {
          if (file.creates == 2) bothCreating.complete();
          return bothCreating.future;
        };
        final results = await Future.wait([
          initialize(marker: 1),
          initialize(using: peer, marker: 2),
        ]);
        final committed = await store.load();
        expect(
          committed,
          anyOf(equals(List.filled(32, 1)), equals(List.filled(32, 2))),
        );
        expect(results, [committed, committed]);
        expect(file.creates, 2);
        expect(generations, 2);
      },
    );

    test('reloads after a create error that followed publication', () async {
      file.afterCreateError = const FileSystemException(
        'injected uncertain commit',
      );
      expect(await initialize(), List.filled(32, 7));
      expect(protector.decrypts, 1);
      expect(file.creates, 1);
      expect(generations, 1);
    });

    test('does not retry after create error with nothing committed', () async {
      file.createError = const FileSystemException('injected failed create');
      await expectLater(initialize(), fails(KeyStoreFailure.create));
      expect(file.bytes, isNull);
      expect(file.creates, 1);
      expect(generations, 1);
    });

    test(
      'fails without retry when staging appears after the initial load',
      () async {
        final pending = ProtectedKeyStoreException(
          KeyStoreFailure.creationPending,
        );
        file.beforeCreate = () {
          file.readError = pending;
        };
        file.createError = pending;
        await expectLater(initialize(), fails(KeyStoreFailure.creationPending));
        expect(file.bytes, isNull);
        expect(file.creates, 1);
        expect(generations, 1);
      },
    );

    test(
      'does not generate on an unreadable, corrupt, or wrong-sized key',
      () async {
        file.readError = const FileSystemException('injected access failure');
        await expectLater(initialize(), fails(KeyStoreFailure.read));
        file.readError = null;
        file.bytes = Uint8List.fromList([1, 2, 3]);
        await expectLater(initialize(), fails(KeyStoreFailure.format));
        expect(file.bytes, [1, 2, 3]);
        expect(file.creates, 0);

        file.bytes = null;
        await store.create(Uint8List(31));
        final original = Uint8List.fromList(file.bytes!);
        await expectLater(initialize(), fails(KeyStoreFailure.format));
        protector.unprotectError = const FormatException(
          'injected DPAPI failure',
        );
        await expectLater(initialize(), fails(KeyStoreFailure.unprotect));
        expect(file.bytes, original);
        expect(file.creates, 1);
        expect(generations, 0);
      },
    );

    test(
      'rejects a failed or wrong-sized RNG result before creating',
      () async {
        for (final Uint8List Function(int) generate in [
          (_) => throw const FormatException('injected RNG failure'),
          (_) => Uint8List(31),
        ]) {
          await expectLater(
            initializeDraftKey(store, draft: draft, generate: generate),
            fails(KeyStoreFailure.generate),
          );
        }
        expect(file.creates, 0);
        expect(file.bytes, isNull);
      },
    );
  });

  test(
    'first use is absent without generating; explicit create round-trips',
    () async {
      expect(await store.load(), isNull);
      expect(file.creates, 0);
      await expectLater(
        store.create(Uint8List(0)),
        fails(KeyStoreFailure.format),
      );
      expect(file.bytes, isNull);
      await store.create(key);
      expect(file.bytes, isNot(equals(key)));
      final reopened = ProtectedKeyStore(file: file, protector: protector);
      expect(await reopened.load(), key);
      final original = Uint8List.fromList(file.bytes!);
      await expectLater(
        store.create(Uint8List.fromList([99])),
        fails(KeyStoreFailure.alreadyExists),
      );
      expect(file.bytes, original);
      expect(await store.load(), key);
    },
  );

  test(
    'protect and create failures propagate without replacing ciphertext',
    () async {
      await store.create(key);
      final original = Uint8List.fromList(file.bytes!);
      protector.protectError = const FormatException('injected native failure');
      await expectLater(store.create(key), fails(KeyStoreFailure.protect));
      expect(file.creates, 1);
      protector.protectError = null;
      file.createError = const FileSystemException('injected write failure');
      await expectLater(store.create(key), fails(KeyStoreFailure.create));
      expect(file.bytes, original);
    },
  );

  test('invalid/truncated format is preserved and never decrypted', () async {
    await store.create(key);
    final valid = file.bytes!;
    for (final bytes in [
      <int>[],
      valid.sublist(0, 5),
      [0, ...valid.skip(1)],
      [...valid.take(4), 2, ...valid.skip(5)],
    ]) {
      file.bytes = Uint8List.fromList(bytes);
      await expectLater(store.load(), fails(KeyStoreFailure.format));
      expect(file.bytes, bytes);
    }
    expect(protector.decrypts, 0);
  });

  test(
    'actual file bytes survive parse, decrypt, permission and read errors',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'kotoha-key-test-',
      );
      addTearDown(() => directory.delete(recursive: true));
      final actual = File('${directory.path}/key');
      await store.create(key);
      final original = file.bytes!;
      await actual.writeAsBytes(original);
      final diskStore = ProtectedKeyStore(
        file: WindowsProtectedKeyFile(actual),
        protector: protector,
      );
      protector.unprotectError = const FormatException('injected DPAPI error');
      await expectLater(diskStore.load(), fails(KeyStoreFailure.unprotect));
      expect(await actual.readAsBytes(), original);
      for (final code in [5, 23]) {
        final faulty = ProtectedKeyStore(
          file: WindowsProtectedKeyFile(
            ReadFaultFile(
              actual,
              FileSystemException('injected', actual.path, OSError('', code)),
            ),
          ),
          protector: protector,
        );
        await expectLater(faulty.load(), fails(KeyStoreFailure.read));
        expect(await actual.readAsBytes(), original);
      }
      protector.unprotectError = null;
      expect(await diskStore.load(), key);
      final corrupt = Uint8List.fromList([0, ...original.skip(1)]);
      await actual.writeAsBytes(corrupt);
      await expectLater(diskStore.load(), fails(KeyStoreFailure.format));
      expect(await actual.readAsBytes(), corrupt);
    },
  );

  test('preserves destination errors during the absence recheck', () async {
    final directory = await Directory.systemTemp.createTemp(
      'kotoha-key-recheck-',
    );
    addTearDown(() => directory.delete(recursive: true));
    final target = File('${directory.path}/key');
    final file = WindowsProtectedKeyFile(
      MissingThenReadFaultFile(
        target.path,
        FileSystemException(
          'injected access denied',
          target.path,
          OSError('', 5),
        ),
      ),
    );

    await expectLater(
      file.read(),
      throwsA(
        isA<ProtectedKeyStoreException>()
            .having((error) => error.failure, 'failure', KeyStoreFailure.read)
            .having((error) => error.osError, 'osError', 5),
      ),
    );
  });

  test(
    'rechecks destination when a creator commits between missing reads',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'kotoha-key-race-',
      );
      addTearDown(() => directory.delete(recursive: true));
      final target = File('${directory.path}/key');
      final ciphertext = Uint8List.fromList([1, 2, 3]);
      final file = WindowsProtectedKeyFile(PublishingFile(target, ciphertext));

      expect(await file.read(), ciphertext);
      expect(await target.readAsBytes(), ciphertext);
      expect(await File('${target.path}.pending').exists(), isFalse);
    },
  );

  test(
    'pending ciphertext is not absence and is never silently removed',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'kotoha-key-test-',
      );
      addTearDown(() => directory.delete(recursive: true));
      final target = File('${directory.path}/key');
      final pending = File('${target.path}.pending');
      final diskStore = ProtectedKeyStore(
        file: WindowsProtectedKeyFile(target),
        protector: protector,
      );
      expect(await diskStore.load(), isNull);
      await pending.writeAsBytes([1, 2, 3]);
      await expectLater(
        initializeDraftKey(
          diskStore,
          draft: draft,
          generate: (_) => throw StateError('must not generate while pending'),
        ),
        fails(KeyStoreFailure.creationPending),
      );
      expect(await pending.readAsBytes(), [1, 2, 3]);
      expect(await target.exists(), isFalse);
    },
  );

  test('non-Windows entry points fail closed without loading DLLs', () async {
    await expectLater(
      openWindowsProtectedKeyStore(),
      fails(KeyStoreFailure.unsupportedPlatform),
    );
    await expectLater(
      initializeWindowsDraftKey(draft: draft),
      fails(KeyStoreFailure.unsupportedPlatform),
    );
    expect(
      () => WindowsDpapiProtector().protect(key),
      fails(KeyStoreFailure.unsupportedPlatform),
    );
    expect(
      () => WindowsDpapiProtector().unprotect(key),
      fails(KeyStoreFailure.unsupportedPlatform),
    );
  }, skip: Platform.isWindows);
}
