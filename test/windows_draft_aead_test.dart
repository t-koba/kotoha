import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:kotoha/draft_envelope.dart';
import 'package:kotoha/windows_draft_aead.dart';

Matcher _throwsEnvelope(String reason) => throwsA(
  isA<DraftEnvelopeException>().having((e) => e.reason, 'reason', reason),
);

Uint8List _hex(String hex) => Uint8List.fromList([
  for (var i = 0; i < hex.length; i += 2)
    int.parse(hex.substring(i, i + 2), radix: 16),
]);

void main() {
  const aead = WindowsDraftAead();
  const codec = DraftEnvelopeCodec(aead: aead, nonce: aead);

  test('fails closed off Windows without loading the CNG provider', () {
    expect(
      () => aead.next(aead.nonceLength),
      _throwsEnvelope('CNG requires Windows'),
    );
  }, skip: Platform.isWindows);

  test('bounds CNG random requests to draft nonce and key sizes', () {
    for (final length in [0, 33, 0xffffffff + 1]) {
      expect(
        () => windowsCngRandomBytes(length),
        _throwsEnvelope('CNG RNG length out of range'),
      );
    }
  });

  group('Windows CNG draft AEAD', () {
    test('round-trips synthetic drafts with fresh nonces and rejects corrupt envelopes', () {
      const headerLength = 6 + 12;
      final key = Uint8List.fromList(List.generate(32, (i) => i));
      final plaintext = utf8.encode('月がきれいです。🌙');
      final first = codec.seal(key: key, plaintext: plaintext);
      final second = codec.seal(key: key, plaintext: plaintext);
      expect(first, hasLength(headerLength + plaintext.length + 16));
      expect(
        first.sublist(6, headerLength),
        isNot(second.sublist(6, headerLength)),
      );
      expect(codec.open(key: key, envelope: first), plaintext);
      expect(codec.open(key: key, envelope: second), plaintext);

      final empty = codec.seal(key: key, plaintext: Uint8List(0));
      expect(empty, hasLength(headerLength + 16));
      expect(codec.open(key: key, envelope: empty), isEmpty);
      empty[empty.length - 1] ^= 1;
      expect(
        () => codec.open(key: key, envelope: empty),
        _throwsEnvelope('authentication failed'),
      );

      final badMagic = Uint8List.fromList(first)..[0] ^= 1;
      expect(
        () => codec.open(key: key, envelope: badMagic),
        _throwsEnvelope('invalid magic'),
      );
      expect(
        () =>
            codec.open(key: key, envelope: first.sublist(0, headerLength + 15)),
        _throwsEnvelope('truncated envelope'),
      );
    });

    test('preserves buffers and distinguishes authentication failure from malformed input', () {
      // NIST AES-256-GCM example: zero key, IV and 16-byte plaintext, no AAD.
      expect(
        aead.seal(
          key: Uint8List(32),
          nonce: Uint8List(12),
          associatedData: Uint8List(0),
          plaintext: Uint8List(16),
        ),
        _hex(
          'cea7403d4d606b6e074ec5d3baf39d18d0d1c8a799996bf0265b98b5d48ab919',
        ),
      );
      final key = Uint8List.fromList(List.filled(32, 7));
      final nonce = Uint8List.fromList(List.filled(12, 3));
      final plaintext = utf8.encode('synthetic payload');
      final associatedData = utf8.encode('synthetic header');
      final sealed = aead.seal(
        key: key,
        nonce: nonce,
        associatedData: associatedData,
        plaintext: plaintext,
      );
      final snapshot = Uint8List.fromList(sealed);
      final badTag = Uint8List.fromList(sealed)..[sealed.length - 1] ^= 1;
      final badTagSnapshot = Uint8List.fromList(badTag);
      final wrongKey = Uint8List(32)..[0] = 1;
      final wrongHeader = Uint8List.fromList(associatedData)..[0] ^= 1;
      Uint8List? open(
        Uint8List candidateKey,
        Uint8List header,
        Uint8List bytes,
      ) => aead.open(
        key: candidateKey,
        nonce: nonce,
        associatedData: header,
        ciphertextWithTag: bytes,
      );
      expect(
        open(key, associatedData, sealed),
        utf8.encode('synthetic payload'),
      );
      expect(open(wrongKey, associatedData, sealed), isNull);
      expect(open(key, associatedData, badTag), isNull);
      expect(open(key, wrongHeader, sealed), isNull);
      expect(
        () => open(key, associatedData, Uint8List(15)),
        _throwsEnvelope('truncated tag'),
      );
      expect(
        () => open(Uint8List(31), associatedData, sealed),
        _throwsEnvelope('invalid AES-256 key length'),
      );
      expect(key, List.filled(32, 7));
      expect(wrongKey, Uint8List(32)..[0] = 1);
      expect(nonce, List.filled(12, 3));
      expect(associatedData, utf8.encode('synthetic header'));
      expect(plaintext, utf8.encode('synthetic payload'));
      expect(sealed, snapshot);
      expect(badTag, badTagSnapshot);
    });
  }, skip: !Platform.isWindows);
}
