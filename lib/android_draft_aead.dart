import 'dart:io';
import 'dart:math';

import 'package:flutter/services.dart';

import 'draft_envelope.dart';

const draftCipherChannelName = 'org.kotoha.app/draft_cipher';

/// MethodChannel is asynchronous, unlike the synchronous [DraftEnvelopeAead].
/// Only tests inject a channel; the production plugin requires Android.
final class AndroidDraftAead implements DraftNonceGenerator {
  const AndroidDraftAead({this._channel});

  final MethodChannel? _channel;
  MethodChannel get _methods {
    if (_channel case final channel?) return channel;
    if (!Platform.isAndroid) {
      throw const DraftEnvelopeException('unsupported platform');
    }
    return const MethodChannel(draftCipherChannelName);
  }

  int get nonceLength => 12;
  int get tagLength => 16;

  @override
  Uint8List next(int length) {
    if (length != nonceLength) {
      throw const DraftEnvelopeException('invalid nonce length');
    }
    return androidRandomBytes(length);
  }

  Future<Uint8List> seal({
    required Uint8List key,
    required Uint8List nonce,
    required Uint8List associatedData,
    required Uint8List plaintext,
  }) async =>
      (await _crypt(key, nonce, associatedData, plaintext, decrypt: false))!;

  Future<Uint8List?> open({
    required Uint8List key,
    required Uint8List nonce,
    required Uint8List associatedData,
    required Uint8List ciphertextWithTag,
  }) => _crypt(key, nonce, associatedData, ciphertextWithTag, decrypt: true);

  Future<Uint8List?> _crypt(
    Uint8List key,
    Uint8List nonce,
    Uint8List aad,
    Uint8List input, {
    required bool decrypt,
  }) async {
    if (decrypt && input.length < tagLength) {
      throw const DraftEnvelopeException('truncated tag');
    }
    if (key.length != 32) {
      throw const DraftEnvelopeException('invalid AES-256 key length');
    }
    if (nonce.length != nonceLength) {
      throw const DraftEnvelopeException('invalid nonce length');
    }
    final methods = _methods;
    final Object? reply;
    try {
      reply = await methods.invokeMethod<Object?>(decrypt ? 'open' : 'seal', {
        'key': key,
        'nonce': nonce,
        'aad': aad,
        (decrypt ? 'ciphertextWithTag' : 'plaintext'): input,
      });
    } catch (_) {
      throw const DraftEnvelopeException('draft cipher failed');
    }
    if (decrypt && reply == null) return null;
    final expected = input.length + (decrypt ? -tagLength : tagLength);
    if (reply is! Uint8List || reply.length != expected) {
      throw const DraftEnvelopeException('invalid draft cipher response');
    }
    return reply;
  }
}

Uint8List androidRandomBytes(int length) {
  if (length <= 0) throw const DraftEnvelopeException('invalid random length');
  try {
    final random = Random.secure();
    final bytes = Uint8List(length);
    for (var i = 0; i < length; i++) {
      bytes[i] = random.nextInt(256);
    }
    return bytes;
  } on UnsupportedError {
    throw const DraftEnvelopeException('secure random unavailable');
  }
}
