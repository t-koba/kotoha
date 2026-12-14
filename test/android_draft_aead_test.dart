import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kotoha/android_draft_aead.dart';
import 'package:kotoha/draft_envelope.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('org.kotoha.app/draft_cipher');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  tearDown(() => messenger.setMockMethodCallHandler(channel, null));
  const cipher = AndroidDraftAead(channel: channel);
  final key = Uint8List(32)..[0] = 2;
  final nonce = cipher.next(12);
  final aad = Uint8List.fromList([3, 4]);
  final clear = Uint8List.fromList([5]);
  final sealed = Uint8List(17)..[0] = 6;
  Future<Uint8List> seal({Uint8List? secret, Uint8List? iv}) => cipher.seal(
    key: secret ?? key,
    nonce: iv ?? nonce,
    associatedData: aad,
    plaintext: clear,
  );
  Future<Uint8List?> open([Uint8List? input]) => cipher.open(
    key: key,
    nonce: nonce,
    associatedData: aad,
    ciphertextWithTag: input ?? sealed,
  );

  test(
    'production cipher refuses other platforms before sending bytes',
    () async {
      var calls = 0;
      messenger.setMockMethodCallHandler(channel, (call) async => ++calls);
      await expectLater(
        const AndroidDraftAead().seal(
          key: key,
          nonce: nonce,
          associatedData: aad,
          plaintext: clear,
        ),
        throwsA(isA<DraftEnvelopeException>()),
      );
      expect(calls, 0);
    },
    skip: Platform.isAndroid,
  );

  test(
    'passes typed bytes and reserves null for failed authentication',
    () async {
      expect(nonce.length, 12);
      expect(cipher.tagLength, 16);
      final calls = <MethodCall>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        return switch (calls.length) {
          1 => sealed,
          2 => clear,
          _ => null,
        };
      });
      expect(await seal(), sealed);
      expect(await open(), clear);
      expect(await open(), isNull);
      expect(calls.map((call) => call.method), ['seal', 'open', 'open']);
      for (final call in calls) {
        expect(call.arguments, {
          'key': key,
          'nonce': nonce,
          'aad': aad,
          if (call.method == 'seal')
            'plaintext': clear
          else
            'ciphertextWithTag': sealed,
        });
        expect((call.arguments as Map).values, everyElement(isA<Uint8List>()));
      }
    },
  );

  test('rejects misuse before invoking Android', () async {
    var calls = 0;
    messenger.setMockMethodCallHandler(channel, (call) async => ++calls);
    final fails = throwsA(isA<DraftEnvelopeException>());
    expect(() => cipher.next(11), fails);
    await expectLater(seal(secret: Uint8List(31)), fails);
    await expectLater(seal(iv: Uint8List(13)), fails);
    await expectLater(open(Uint8List(15)), fails);
    expect(calls, 0);
  });

  test(
    'missing plugin, malformed replies and platform errors fail closed',
    () async {
      final fails = throwsA(isA<DraftEnvelopeException>());
      await expectLater(open(), fails);
      messenger.setMockMethodCallHandler(channel, (call) async => null);
      await expectLater(seal(), fails);
      messenger.setMockMethodCallHandler(channel, (call) async => Uint8List(2));
      await expectLater(open(), fails);
      messenger.setMockMethodCallHandler(
        channel,
        (call) async =>
            throw PlatformException(code: 'private', message: 'private'),
      );
      await expectLater(
        open(),
        throwsA(
          isA<DraftEnvelopeException>().having(
            (e) => e.reason,
            'redacted failure',
            'draft cipher failed',
          ),
        ),
      );
    },
  );
}
