import 'dart:typed_data';

import '../draft_envelope.dart';

/// The fixed AES-256-GCM draft envelope boundary shared by platform providers.
///
/// The nonce is 12 bytes and the tag 16 bytes on every platform. A subclass
/// supplies only secure random bytes and the native authenticated encryption,
/// so the envelope shape and its length checks cannot drift between platforms.
abstract base class AesGcmDraftAead
    implements DraftEnvelopeAead, DraftNonceGenerator {
  const AesGcmDraftAead();

  @override
  int get nonceLength => 12;

  @override
  int get tagLength => 16;

  /// Platform secure random bytes of exactly [length].
  Uint8List randomBytes(int length);

  @override
  Uint8List next(int length) {
    if (length != nonceLength) {
      throw const DraftEnvelopeException('invalid nonce length');
    }
    return randomBytes(length);
  }

  @override
  Uint8List seal({
    required Uint8List key,
    required Uint8List nonce,
    required Uint8List associatedData,
    required Uint8List plaintext,
  }) => crypt(
    key: key,
    nonce: nonce,
    aad: associatedData,
    input: plaintext,
    inputTag: null,
  )!;

  @override
  Uint8List? open({
    required Uint8List key,
    required Uint8List nonce,
    required Uint8List associatedData,
    required Uint8List ciphertextWithTag,
  }) {
    final length = ciphertextWithTag.length - tagLength;
    if (length < 0) throw const DraftEnvelopeException('truncated tag');
    return crypt(
      key: key,
      nonce: nonce,
      aad: associatedData,
      input: Uint8List.sublistView(ciphertextWithTag, 0, length),
      inputTag: Uint8List.sublistView(ciphertextWithTag, length),
    );
  }

  /// Encrypts [input] when [inputTag] is null; otherwise decrypts it and
  /// verifies [inputTag], returning null only for an authentication failure.
  ///
  /// Implementations call [validateKeyAndNonce] before native use.
  Uint8List? crypt({
    required Uint8List key,
    required Uint8List nonce,
    required Uint8List aad,
    required Uint8List input,
    required Uint8List? inputTag,
  });

  /// Rejects any key or nonce outside the fixed AES-256-GCM shape.
  void validateKeyAndNonce(Uint8List key, Uint8List nonce) {
    if (key.length != 32) {
      throw const DraftEnvelopeException('invalid AES-256 key length');
    }
    if (nonce.length != nonceLength) {
      throw const DraftEnvelopeException('invalid nonce length');
    }
  }
}
