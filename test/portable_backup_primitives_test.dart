import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:sodium/sodium_sumo.dart';

// Public libsodium test/default data only. See design/sqlcipher_audit.md.
Uint8List _hex(String value) => Uint8List.fromList([
  for (var i = 0; i < value.length; i += 2)
    int.parse(value.substring(i, i + 2), radix: 16),
]);

void main() {
  late SodiumSumo sodium;
  setUpAll(() async {
    sodium = await SodiumSumoInit.init();
  });

  test('Argon2id v1.3 matches pwhash_argon2id tv[6]', () {
    final password = _hex(
      'b540beb016a5366524d4605156493f9874514a5aa58818cd0c6dfffaa9e90205f17b',
    );
    final expected = _hex(
      '7fb72409b0987f8190c3729710e98c3f80c5a8727d425fdcde7f3644d467fe97'
      '3f5b5fee683bd3fce812cb9ae5e9921a2d06c2f1905e4e839692f2b934b682f1'
      '1a2fe2b90482ea5dd234863516dba6f52dc0702d324ec77d860c2e181f84472b'
      'd7104fedce071ffa93c5309494ad51623d214447a7b2b1462dc7d5d55a1f6fd5'
      'b54ce024118d86f0c6489d16545aaa87b6689dad9f2fb47fda9894f8e12b87d9'
      '78b483ccd4cc5fd9595cdc7a818452f915ce2f7df95ec12b1c72e3788d473441'
      'd884f9748eb14703c21b45d82fd667b85f5b2d98c13303b3fe76285531a826b6'
      'fc0fe8e3dddecf',
    );
    final derived = sodium.crypto.pwhash(
      outLen: 231,
      password: Int8List.sublistView(password),
      // crypto_pwhash consumes only the first 16 bytes of the fixture salt.
      salt: _hex('44071f6d181561670bda728d43fb79b4'),
      opsLimit: 1,
      memLimit: 1631659,
      alg: CryptoPwhashAlgorithm.argon2id13,
    );
    try {
      derived.runUnlockedSync((bytes) => expect(bytes, expected));
    } finally {
      derived.dispose();
    }
  });

  test('XChaCha20-Poly1305 IETF matches first combined vector with AD', () {
    final aead = sodium.crypto.aeadXChaCha20Poly1305IETF;
    final message = ascii.encode(
      "Ladies and Gentlemen of the class of '99: If I could offer you "
      'only one tip for the future, sunscreen would be it.',
    );
    final nonce = _hex('07000000404142434445464748494a4b4c4d4e4f50515253');
    final ad = _hex('50515253c0c1c2c3c4c5c6c7');
    final expected = _hex(
      'f8ebea4875044066fc162a0604e171feecfb3d20425248563bcfd5a155dcc47b'
      'bda70b86e5ab9b55002bd1274c02db35321acd7af8b2e2d25015e136b7679458'
      'e9f43243bf719d639badb5feac03f80a19a96ef10cb1d15333a837b90946ba38'
      '54ee74da3f2585efc7e1e170e17e15e563e77601f4f85cafa8e5877614e143e6'
      '8420',
    );
    final key = sodium.secureCopy(
      _hex('808182838485868788898a8b8c8d8e8f909192939495969798999a9b9c9d9e9f'),
    );
    try {
      Uint8List decrypt(Uint8List combined, Uint8List data) => aead.decrypt(
        cipherText: combined,
        nonce: nonce,
        key: key,
        additionalData: data,
      );
      expect(
        aead.encrypt(
          message: message,
          nonce: nonce,
          key: key,
          additionalData: ad,
        ),
        expected,
      );
      expect(decrypt(expected, ad), message);
      final rejected = throwsA(isA<SodiumException>());
      expect(
        () => decrypt(expected, Uint8List.fromList(ad)..[0] ^= 1),
        rejected,
      );
      for (final index in [0, expected.length - 1]) {
        final changed = Uint8List.fromList(expected)..[index] ^= 1;
        expect(() => decrypt(changed, ad), rejected);
      }
    } finally {
      key.dispose();
    }
  });
}
