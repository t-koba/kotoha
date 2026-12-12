import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kotoha/apple_protected_key_store.dart';
import 'package:kotoha/draft_file_store.dart';
import 'package:kotoha/draft_key_initializer.dart';
import 'package:kotoha/protected_key_store.dart';

import 'memory_draft_backend.dart';

Matcher fails(KeyStoreFailure failure) => throwsA(
  isA<ProtectedKeyStoreException>().having(
    (error) => error.failure,
    'failure',
    failure,
  ),
);

/// In-memory Keychain stand-in behind the shared channel.
///
/// [stored] models the single generic-password item. A set [readError] or
/// [createError] models any non-absence native failure without exposing status
/// codes; a pre-existing [stored] item models `errSecDuplicateItem`.
/// Only fixed method names are accepted.
class FakeKeychain {
  FakeKeychain(this.channel);

  final MethodChannel channel;
  Uint8List? stored;
  Exception? readError;
  Exception? createError;
  Uint8List? racingCreateValue;
  int creates = 0;
  int reads = 0;

  void bind() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          switch (call.method) {
            case 'read':
              reads++;
              if (readError != null) throw readError!;
              if (stored == null) return null;
              return Uint8List.fromList(stored!);
            case 'create':
              creates++;
              if (createError != null) throw createError!;
              final args = call.arguments;
              if (args is! Map || args['data'] is! Uint8List) {
                throw PlatformException(
                  code: 'create_failed',
                  message: 'Could not store the key.',
                );
              }
              final data = Uint8List.fromList(args['data'] as Uint8List);
              if (data.isEmpty) {
                throw PlatformException(
                  code: 'create_failed',
                  message: 'Could not store the key.',
                );
              }
              if (stored != null) {
                throw PlatformException(
                  code: 'already_exists',
                  message: 'A key is already stored.',
                );
              }
              if (racingCreateValue != null) {
                stored = Uint8List.fromList(racingCreateValue!);
                racingCreateValue = null;
                throw PlatformException(
                  code: 'already_exists',
                  message: 'A key is already stored.',
                );
              }
              stored = data;
              return null;
            default:
              throw PlatformException(
                code: 'unknown_method',
                message: 'Unknown method.',
              );
          }
        });
  }

  void unbind() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  }
}

void main() {
  late MemoryDraftBackend backend;
  late DraftFileStore draft;
  setUp(() {
    backend = MemoryDraftBackend();
    draft = DraftFileStore(backend: backend, name: 'draft');
  });
  TestWidgetsFlutterBinding.ensureInitialized();
  const channelName = 'org.kotoha/protected_key';
  late MethodChannel channel;
  late FakeKeychain keychain;
  late ProtectedKeyStore store;

  final key = Uint8List.fromList(List.generate(32, (i) => i));

  setUp(() {
    channel = const MethodChannel(channelName);
    keychain = FakeKeychain(channel)..bind();
    store = ProtectedKeyStore(
      file: AppleKeychainKeyFile(channel: channel),
      protector: AppleKeychainProtector(),
    );
  });

  tearDown(() {
    keychain.unbind();
  });

  test('channel name is the shared Apple Keychain channel', () {
    expect(protectedKeyChannelName, channelName);
  });

  test('absent Keychain returns null without generating', () async {
    expect(await store.load(), isNull);
    expect(keychain.reads, 1);
  });

  test('explicit create round-trips and never mutates inputs', () async {
    final input = Uint8List.fromList(key);
    await store.create(input);
    expect(input, key);
    expect(keychain.stored, isNot(equals(key)));
    expect(keychain.stored, isNotNull);
    // Framed bytes are opaque to the test except that they round-trip.
    final reopened = ProtectedKeyStore(
      file: AppleKeychainKeyFile(channel: channel),
      protector: AppleKeychainProtector(),
    );
    expect(await reopened.load(), key);
    expect(keychain.creates, 1);
  });

  test('duplicate create maps to alreadyExists and preserves', () async {
    await store.create(key);
    final original = Uint8List.fromList(keychain.stored!);
    await expectLater(
      store.create(Uint8List.fromList(List.filled(32, 9))),
      fails(KeyStoreFailure.alreadyExists),
    );
    expect(keychain.stored, original);
    await expectLater(
      AppleKeychainKeyFile(channel: channel).create(original),
      fails(KeyStoreFailure.alreadyExists),
    );
    expect(keychain.stored, original);
    expect(await store.load(), key);
  });

  test('not-found is absence; other read failures stay distinct', () async {
    expect(await store.load(), isNull);
    keychain.readError = PlatformException(
      code: 'read_failed',
      message: 'Could not load the key.',
    );
    await expectLater(store.load(), fails(KeyStoreFailure.read));
    expect(keychain.stored, isNull);
    keychain.readError = const FormatException('injected');
    await expectLater(store.load(), fails(KeyStoreFailure.read));
  });

  test('unexpected reply shapes fail closed', () async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          if (call.method == 'read') return 'not-bytes';
          throw PlatformException(code: 'create_failed');
        });
    await expectLater(store.load(), fails(KeyStoreFailure.read));
    await expectLater(store.create(key), fails(KeyStoreFailure.create));
  });

  test('create failures propagate without replacing', () async {
    await store.create(key);
    final original = Uint8List.fromList(keychain.stored!);
    keychain.createError = PlatformException(
      code: 'create_failed',
      message: 'Could not store the key.',
    );
    await expectLater(
      AppleKeychainKeyFile(channel: channel)
          .create(Uint8List.fromList([1, 2, 3])),
      fails(KeyStoreFailure.create),
    );
    expect(keychain.stored, original);
    keychain.createError = const FileSystemException('injected');
    await expectLater(
      AppleKeychainKeyFile(channel: channel)
          .create(Uint8List.fromList([1, 2, 3])),
      fails(KeyStoreFailure.create),
    );
    expect(keychain.stored, original);
    await expectLater(
      AppleKeychainKeyFile(channel: channel).create(Uint8List(0)),
      fails(KeyStoreFailure.create),
    );
    expect(keychain.stored, original);
  });

  test('protector copies without mutating and rejects empty', () async {
    final protector = AppleKeychainProtector();
    final input = Uint8List.fromList([1, 2, 3]);
    final protected = protector.protect(input);
    expect(protected, [1, 2, 3]);
    expect(identical(protected, input), isFalse);
    protected[0] = 9;
    expect(input[0], 1);
    final unprotected = protector.unprotect(Uint8List.fromList([4, 5]));
    expect(unprotected, [4, 5]);
    expect(
      () => protector.protect(Uint8List(0)),
      fails(KeyStoreFailure.protect),
    );
    expect(
      () => protector.unprotect(Uint8List(0)),
      fails(KeyStoreFailure.unprotect),
    );
  });

  test(
    'explicit initializer reuses a committed key without generating',
    () async {
      expect(await store.load(), isNull);
      final first = await initializeDraftKey(
        store,
        draft: draft,
        generate: (length) {
          expect(length, 32);
          return Uint8List(length)..fillRange(0, length, 7);
        },
      );
      expect(first, List.filled(32, 7));
      backend.failRead = true; // Key reuse does not inspect draft storage.
      final reopened = await initializeDraftKey(
        store,
        draft: draft,
        generate: (_) => fail('must not generate for a committed key'),
      );
      expect(reopened, first);
      expect(keychain.creates, 1);
    },
  );

  test('initializer reloads the winner after a concurrent create', () async {
    final winner = Uint8List.fromList(List.filled(32, 11));
    keychain.racingCreateValue = Uint8List.fromList([
      0x4b,
      0x4b,
      0x45,
      0x59,
      1,
      ...winner,
    ]);
    var generated = 0;
    final committed = await initializeDraftKey(
      store,
      draft: draft,
      generate: (length) {
        generated++;
        return Uint8List(length)..fillRange(0, length, 7);
      },
    );
    expect(committed, winner);
    expect(generated, 1);
    expect(keychain.creates, 1);
  });

  test('non-Apple open fails closed without touching the channel', () async {
    // Host CI runs on Linux; the platform gate must fail before any channel use.
    if (Platform.isIOS || Platform.isMacOS) return;
    expect(
      () => openAppleProtectedKeyStore(channel: channel),
      fails(KeyStoreFailure.unsupportedPlatform),
    );
    expect(keychain.reads, 0);
    expect(keychain.creates, 0);
  }, skip: Platform.isIOS || Platform.isMacOS);
}
