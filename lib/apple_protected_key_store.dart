import 'dart:io';

import 'package:flutter/services.dart';

import 'protected_key_store.dart';

/// Channel shared by the iOS and macOS Keychain plugins.
///
/// The native side fixes the generic-password service/account, accessibility
/// and synchronizability; Dart never supplies them, so there is no arbitrary
/// native message to inject.
const appleProtectedKeyChannelName = 'org.kotoha/protected_key';

/// Opens the shared Apple Keychain draft-key store.
///
/// No Keychain item is created merely by opening the store. Callers perform
/// explicit first-use initialization with [initializeDraftKey] from
/// `draft_key_initializer.dart`; opening, loading, or starting the app never
/// generates a key.
///
/// Keychain protection is device-bound (`WhenUnlockedThisDeviceOnly`,
/// non-synchronizable, macOS Data Protection Keychain). This states storage
/// attributes only; it is not a claim about device recovery, migration, or
/// backup behavior.
ProtectedKeyStore openAppleProtectedKeyStore({MethodChannel? channel}) {
  if (!Platform.isIOS && !Platform.isMacOS) {
    throw const ProtectedKeyStoreException(
      KeyStoreFailure.unsupportedPlatform,
    );
  }
  return ProtectedKeyStore(
    file: AppleKeychainKeyFile(channel: channel),
    protector: AppleKeychainProtector(),
  );
}

/// Keychain is the protection: Data Protection encrypts the stored bytes at
/// rest, so this protector is an explicit copying identity. It never mutates
/// its input and never logs key material. Empty inputs fail closed because
/// the store boundary never publishes empty ciphertext.
final class AppleKeychainProtector implements KeyProtector {
  @override
  Uint8List protect(Uint8List key) {
    if (key.isEmpty) {
      throw const ProtectedKeyStoreException(KeyStoreFailure.protect);
    }
    return Uint8List.fromList(key);
  }

  @override
  Uint8List unprotect(Uint8List ciphertext) {
    if (ciphertext.isEmpty) {
      throw const ProtectedKeyStoreException(KeyStoreFailure.unprotect);
    }
    return Uint8List.fromList(ciphertext);
  }
}

/// Keychain-backed [ProtectedKeyFile] shared by iOS and macOS.
///
/// The native plugin stores the complete framed bytes (header plus key
/// material) as one generic-password item with a stable service/account and
/// creates it with non-replacing `SecItemAdd`:
/// * confirmed absence (`errSecItemNotFound`) returns null,
/// * a duplicate item (`errSecDuplicateItem`) maps to [KeyStoreFailure.alreadyExists],
/// * any other native failure maps to [KeyStoreFailure.read] or
///   [KeyStoreFailure.create] without key bytes, paths, raw status codes, or
///   native messages.
///
/// [channel] is an isolated-testing seam; production uses the shared channel
/// name. Failures never imply absence: after an uncertain create, callers must
/// load rather than assume nothing was stored.
final class AppleKeychainKeyFile implements ProtectedKeyFile {
  AppleKeychainKeyFile({MethodChannel? channel})
    : _channel = channel ?? const MethodChannel(appleProtectedKeyChannelName);

  final MethodChannel _channel;

  @override
  Future<Uint8List?> read() async {
    final Object? reply;
    try {
      reply = await _channel.invokeMethod<Object?>('read');
    } on ProtectedKeyStoreException {
      rethrow;
    } on Exception {
      throw const ProtectedKeyStoreException(KeyStoreFailure.read);
    }
    if (reply == null) return null;
    if (reply is Uint8List) return Uint8List.fromList(reply);
    throw const ProtectedKeyStoreException(KeyStoreFailure.read);
  }

  @override
  Future<void> create(Uint8List ciphertext) async {
    if (ciphertext.isEmpty) {
      throw const ProtectedKeyStoreException(KeyStoreFailure.create);
    }
    try {
      await _channel.invokeMethod<Object?>('create', {
        'data': Uint8List.fromList(ciphertext),
      });
    } on ProtectedKeyStoreException {
      rethrow;
    } on PlatformException catch (error) {
      if (error.code == 'already_exists') {
        throw const ProtectedKeyStoreException(KeyStoreFailure.alreadyExists);
      }
      throw const ProtectedKeyStoreException(KeyStoreFailure.create);
    } on Exception {
      throw const ProtectedKeyStoreException(KeyStoreFailure.create);
    }
  }
}
