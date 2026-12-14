import 'dart:typed_data';

import '../draft_envelope.dart';

/// V1 framing is identical for synchronous and platform-channel ciphers.
abstract final class DraftFrame {
  static const int formatVersion = 1;
  static const _magic = [0x4b, 0x44, 0x52, 0x45];
  static const _prefixLength = 6;

  static Uint8List header(
    Uint8List key,
    int length,
    DraftNonceGenerator nonce,
  ) {
    final nonceLength = _checkedNonceLength(key, length);
    final nonceBytes = nonce.next(nonceLength);
    if (nonceBytes.length != nonceLength) {
      throw const DraftEnvelopeException('invalid nonce length');
    }
    final header = Uint8List(_prefixLength + nonceLength)
      ..setAll(0, _magic)
      ..[4] = formatVersion
      ..[5] = nonceLength
      ..setAll(_prefixLength, nonceBytes);
    return header;
  }

  static Uint8List finish(
    Uint8List header,
    Uint8List ciphertextWithTag,
    int expectedLength,
  ) {
    if (ciphertextWithTag.length != expectedLength) {
      throw const DraftEnvelopeException('truncated tag');
    }
    return Uint8List(header.length + ciphertextWithTag.length)
      ..setAll(0, header)
      ..setAll(header.length, ciphertextWithTag);
  }

  static int validate(
    Uint8List key,
    Uint8List envelope,
    int length,
    int tagLength,
  ) {
    final nonceLength = _checkedNonceLength(key, length);
    final headerLength = _prefixLength + nonceLength;
    if (envelope.length < headerLength + tagLength) {
      throw const DraftEnvelopeException('truncated envelope');
    }
    for (var i = 0; i < _magic.length; i++) {
      if (envelope[i] != _magic[i]) {
        throw const DraftEnvelopeException('invalid magic');
      }
    }
    if (envelope[4] != formatVersion) {
      throw const DraftEnvelopeException('unsupported version');
    }
    if (envelope[5] != nonceLength) {
      throw const DraftEnvelopeException('invalid nonce length');
    }
    return headerLength;
  }

  static Uint8List authenticated(Uint8List? plaintext) {
    if (plaintext == null) {
      throw const DraftEnvelopeException('authentication failed');
    }
    return Uint8List.fromList(plaintext);
  }

  static int _checkedNonceLength(Uint8List key, int length) {
    if (key.isEmpty) throw const DraftEnvelopeException('empty key');
    if (length < 1 || length > 255) {
      throw const DraftEnvelopeException('invalid nonce length');
    }
    return length;
  }
}
