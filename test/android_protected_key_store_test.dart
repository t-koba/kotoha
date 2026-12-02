import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kotoha/android_protected_key_store.dart';
import 'package:kotoha/protected_key_store.dart';

Matcher fails(KeyStoreFailure failure) => throwsA(
  isA<ProtectedKeyStoreException>().having(
    (error) => error.toString(),
    'redacted failure',
    'ProtectedKeyStoreException(${failure.name}, null)',
  ),
);

// Structural test data, not real GCM output.
Uint8List frame([int length = 4]) => Uint8List(30 + length)
  ..[0] = 1
  ..[1] = length;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel(protectedKeyChannelName);
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final protector = AndroidKeyStoreProtector();
  final file = AndroidProtectedKeyFile();
  final store = ProtectedKeyStore(file: file, protector: protector);
  final key = Uint8List.fromList([1, 2, 3, 4]);
  final framed = Uint8List.fromList([
    ...ProtectedKeyStore.fileHeader,
    ...frame(),
  ]);

  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  test('opening makes no channel calls and is gated to Android', () {
    messenger.setMockMethodCallHandler(channel, (_) async {
      fail('opening used the native channel');
    });
    if (Platform.isAndroid) {
      expect(openAndroidProtectedKeyStore(), isA<ProtectedKeyStore>());
    } else {
      expect(
        openAndroidProtectedKeyStore,
        fails(KeyStoreFailure.unsupportedPlatform),
      );
    }
  });

  test(
    'async store round trip uses fixed methods and existing KKEY framing',
    () async {
      Uint8List? committed;
      final calls = <String>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call.method);
        switch (call.method) {
          case 'read':
            expect(call.arguments, isNull);
            return committed;
          case 'protect':
            expect(call.arguments, key);
            return frame();
          case 'unprotect':
            expect(call.arguments, frame());
            return key;
          case 'create':
            expect(call.arguments, framed);
            if (committed != null) {
              throw PlatformException(code: 'already_exists');
            }
            committed = call.arguments as Uint8List;
            return null;
          default:
            fail('unexpected channel method');
        }
      });
      expect(await store.load(), isNull);
      await store.create(key);
      await expectLater(
        file.create(framed),
        fails(KeyStoreFailure.alreadyExists),
      );
      expect(await store.load(), key);
      expect(calls, [
        'read',
        'protect',
        'create',
        'create',
        'read',
        'unprotect',
      ]);
    },
  );

  test('malformed requests are rejected before native use', () async {
    var calls = 0;
    messenger.setMockMethodCallHandler(channel, (_) async {
      calls++;
      return null;
    });
    for (final badKey in [Uint8List(0), Uint8List(256)]) {
      await expectLater(
        protector.protect(badKey),
        fails(KeyStoreFailure.protect),
      );
    }
    for (final badFrame in [
      frame(0),
      frame(256),
      frame()..[0] = 2,
      frame()..[1] = 3,
    ]) {
      await expectLater(
        protector.unprotect(badFrame),
        fails(KeyStoreFailure.unprotect),
      );
    }
    await expectLater(file.create(Uint8List(6)), fails(KeyStoreFailure.create));
    expect(calls, 0);
  });

  test('malformed channel replies fail closed', () async {
    for (final reply in [null, 'not bytes', frame(3), frame()..[0] = 2]) {
      messenger.setMockMethodCallHandler(channel, (_) async => reply);
      await expectLater(protector.protect(key), fails(KeyStoreFailure.protect));
      await expectLater(
        protector.unprotect(frame()),
        fails(KeyStoreFailure.unprotect),
      );
    }
    messenger.setMockMethodCallHandler(channel, (_) async => Uint8List(5));
    await expectLater(file.read(), fails(KeyStoreFailure.format));
    await expectLater(file.create(framed), fails(KeyStoreFailure.create));
    messenger.setMockMethodCallHandler(channel, (_) async => true);
    await expectLater(file.read(), fails(KeyStoreFailure.read));
  });

  test(
    'only allowlisted operation errors escape as specific categories',
    () async {
      await expectLater(
        file.read(),
        fails(KeyStoreFailure.read),
      ); // missing plugin
      for (final (code, readFailure, createFailure) in [
        ('operation_failed', KeyStoreFailure.read, KeyStoreFailure.create),
        (
          'creation_pending',
          KeyStoreFailure.creationPending,
          KeyStoreFailure.creationPending,
        ),
        ('already_exists', KeyStoreFailure.read, KeyStoreFailure.alreadyExists),
        ('format', KeyStoreFailure.format, KeyStoreFailure.create),
      ]) {
        messenger.setMockMethodCallHandler(channel, (_) async {
          throw PlatformException(
            code: code,
            message: 'native diagnostic',
            details: 'native details',
          );
        });
        await expectLater(file.read(), fails(readFailure));
        await expectLater(file.create(framed), fails(createFailure));
        await expectLater(
          protector.protect(key),
          fails(KeyStoreFailure.protect),
        );
        await expectLater(
          protector.unprotect(frame()),
          fails(KeyStoreFailure.unprotect),
        );
      }
    },
  );

  test('protect, unprotect and file methods copy buffers', () async {
    final replies = {'protect': frame(), 'unprotect': key, 'read': framed};
    // Deliberately bypass the codec's own copying to test the adapters.
    final direct = _DirectChannel((method, arguments) {
      if (arguments is Uint8List) arguments.fillRange(0, arguments.length, 0);
      return replies[method];
    });
    final directProtector = AndroidKeyStoreProtector(channel: direct);
    final directFile = AndroidProtectedKeyFile(channel: direct);
    final input = Uint8List.fromList(key);
    final ciphertext = await directProtector.protect(input);
    expect(input, key);
    expect(ciphertext, frame());
    final recovered = await directProtector.unprotect(ciphertext);
    expect(ciphertext, frame());
    expect(recovered, key);
    final saved = await directFile.read();
    await directFile.create(saved!);
    expect(saved, framed);
    ciphertext.fillRange(0, ciphertext.length, 0);
    recovered.fillRange(0, recovered.length, 0);
    saved.fillRange(0, saved.length, 0);
    expect(replies['protect'], frame());
    expect(replies['unprotect'], [1, 2, 3, 4]);
    expect(replies['read'], [...ProtectedKeyStore.fileHeader, ...frame()]);
  });
}

class _DirectChannel extends MethodChannel {
  _DirectChannel(this.reply) : super('copy-test');

  final Object? Function(String, Object?) reply;

  @override
  Future<T?> invokeMethod<T>(String method, [dynamic arguments]) async =>
      reply(method, arguments) as T?;
}
