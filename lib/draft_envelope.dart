import 'dart:typed_data';

import 'src/draft_frame.dart';

/// The injected cipher boundary. Lengths are fixed; inputs must not be mutated.
abstract interface class DraftEnvelopeAead {
  int get nonceLength;
  int get tagLength;

  /// Returns ciphertext followed by the authentication tag.
  Uint8List seal({
    required Uint8List key,
    required Uint8List nonce,
    required Uint8List associatedData,
    required Uint8List plaintext,
  });

  /// Returns null if and only if authentication fails. A bad tag must not throw.
  Uint8List? open({
    required Uint8List key,
    required Uint8List nonce,
    required Uint8List associatedData,
    required Uint8List ciphertextWithTag,
  });
}

/// Supplies nonces of the requested length. The caller is responsible for
/// freshness under each key; the codec derives neither keys nor nonces from
/// implicit state.
abstract interface class DraftNonceGenerator {
  Uint8List next(int length);
}

class DraftEnvelopeException implements Exception {
  const DraftEnvelopeException(this.reason);

  final String reason;

  @override
  String toString() => 'DraftEnvelopeException($reason)';
}

/// Frames raw bytes; all encryption and authentication are delegated to [aead].
/// V1 is `KDRE | version | nonce length | nonce | ciphertext | tag`, with the
/// entire header (through the nonce) passed as associated data.
class DraftEnvelopeCodec {
  const DraftEnvelopeCodec({required this.aead, required this.nonce});

  static const int formatVersion = DraftFrame.formatVersion;

  final DraftEnvelopeAead aead;
  final DraftNonceGenerator nonce;

  Uint8List seal({required Uint8List key, required Uint8List plaintext}) {
    final header = DraftFrame.header(key, aead.nonceLength, nonce);
    final ciphertextWithTag = aead.seal(
      key: key,
      nonce: Uint8List.sublistView(header, header.length - aead.nonceLength),
      associatedData: header,
      plaintext: plaintext,
    );
    return DraftFrame.finish(
      header,
      ciphertextWithTag,
      plaintext.length + aead.tagLength,
    );
  }

  Uint8List open({required Uint8List key, required Uint8List envelope}) {
    final headerLength = DraftFrame.validate(
      key,
      envelope,
      aead.nonceLength,
      aead.tagLength,
    );
    final plaintext = aead.open(
      key: key,
      nonce: Uint8List.sublistView(
        envelope,
        headerLength - aead.nonceLength,
        headerLength,
      ),
      associatedData: Uint8List.sublistView(envelope, 0, headerLength),
      ciphertextWithTag: Uint8List.sublistView(envelope, headerLength),
    );
    return DraftFrame.authenticated(plaintext);
  }
}
