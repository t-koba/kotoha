import 'dart:io';

import 'package:flutter/services.dart';

import 'protected_key_store.dart';

const _channel = MethodChannel(protectedKeyChannelName);

/// Opens the gated Android provider without asking native code to generate a
/// key or touch storage. No app workflow calls this opener.
ProtectedKeyStore openAndroidProtectedKeyStore() {
  if (!Platform.isAndroid) {
    throw const ProtectedKeyStoreException(KeyStoreFailure.unsupportedPlatform);
  }
  return ProtectedKeyStore(
    file: AndroidProtectedKeyFile(),
    protector: AndroidKeyStoreProtector(),
  );
}

// Android ciphertext v1: version, u8 plaintext length, 12-byte nonce,
// ciphertext, 16-byte tag. The length field sets the format's key-size bound.
const _maxKeyBytes = 255;
const _frameOverhead = 2 + 12 + 16;
bool _keyLength(int length) => length > 0 && length <= _maxKeyBytes;

bool _frame(Uint8List bytes, [int start = 0]) {
  final length = bytes.length - start - _frameOverhead;
  return _keyLength(length) && bytes[start] == 1 && bytes[start + 1] == length;
}

bool _fileFrame(Uint8List bytes) {
  const header = ProtectedKeyStore.fileHeader;
  return _frame(bytes, header.length) &&
      Iterable<int>.generate(header.length).every((i) => bytes[i] == header[i]);
}

final class AndroidKeyStoreProtector implements KeyProtector {
  AndroidKeyStoreProtector({MethodChannel channel = _channel})
    : _methods = channel;

  final MethodChannel _methods;

  @override
  Future<Uint8List> protect(Uint8List key) async {
    const failure = KeyStoreFailure.protect;
    if (!_keyLength(key.length)) {
      throw const ProtectedKeyStoreException(failure);
    }
    final reply = await _invoke(_methods, 'protect', failure, key);
    if (reply is! Uint8List || !_frame(reply) || reply[1] != key.length) {
      throw const ProtectedKeyStoreException(failure);
    }
    return Uint8List.fromList(reply);
  }

  @override
  Future<Uint8List> unprotect(Uint8List ciphertext) async {
    const failure = KeyStoreFailure.unprotect;
    if (!_frame(ciphertext)) throw const ProtectedKeyStoreException(failure);
    final expectedLength = ciphertext[1];
    final reply = await _invoke(_methods, 'unprotect', failure, ciphertext);
    if (reply is! Uint8List || reply.length != expectedLength) {
      throw const ProtectedKeyStoreException(failure);
    }
    return Uint8List.fromList(reply);
  }
}

/// The Android plugin owns the private location, absence checks and no-replace
/// publication. There is no channel argument for a filename or directory.
final class AndroidProtectedKeyFile implements ProtectedKeyFile {
  AndroidProtectedKeyFile({MethodChannel channel = _channel})
    : _methods = channel;

  final MethodChannel _methods;

  @override
  Future<Uint8List?> read() async {
    const failure = KeyStoreFailure.read;
    final reply = await _invoke(_methods, 'read', failure);
    if (reply == null) return null;
    if (reply is! Uint8List) throw const ProtectedKeyStoreException(failure);
    if (!_fileFrame(reply)) {
      throw const ProtectedKeyStoreException(KeyStoreFailure.format);
    }
    return Uint8List.fromList(reply);
  }

  @override
  Future<void> create(Uint8List ciphertext) async {
    const failure = KeyStoreFailure.create;
    if (!_fileFrame(ciphertext)) {
      throw const ProtectedKeyStoreException(failure);
    }
    if (await _invoke(_methods, 'create', failure, ciphertext) != null) {
      throw const ProtectedKeyStoreException(failure);
    }
  }
}

Future<Object?> _invoke(
  MethodChannel channel,
  String method,
  KeyStoreFailure failure, [
  Uint8List? bytes,
]) async {
  try {
    return await channel.invokeMethod<Object?>(
      method,
      bytes == null ? null : Uint8List.fromList(bytes),
    );
  } on PlatformException catch (error) {
    throw ProtectedKeyStoreException(switch ((failure, error.code)) {
      (KeyStoreFailure.create, 'already_exists') =>
        KeyStoreFailure.alreadyExists,
      (KeyStoreFailure.read || KeyStoreFailure.create, 'creation_pending') =>
        KeyStoreFailure.creationPending,
      (KeyStoreFailure.read, 'format') => KeyStoreFailure.format,
      _ => failure,
    });
  } catch (_) {
    // Includes an absent plugin or a malformed platform-codec envelope.
    throw ProtectedKeyStoreException(failure);
  }
}
