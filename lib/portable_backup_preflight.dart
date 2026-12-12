import 'dart:typed_data';

import 'package:sodium/sodium_sumo.dart';

typedef BackupProfile = ({String id, int passes, int memoryBytes});

typedef BackupLimits = ({
  BackupProfile profile,
  int maxPasswordBytes,
  int maxAssociatedDataBytes,
  int maxCombinedBytes,
});

/// Argon2id13 + XChaCha20-Poly1305 IETF only. Supply [local] from trusted
/// configuration, never from the input. Null disables this path.
/// Check declared byte counts before buffering, then enforce those exact
/// lengths while reading. Admission does not authenticate the input.
bool admitsPortableBackup(
  SodiumSumo sodium, {
  required BackupLimits? local,
  required BackupProfile requested,
  required int passwordBytes,
  required int saltBytes,
  required int nonceBytes,
  required int associatedDataBytes,
  required int combinedBytes,
}) {
  if (local == null || requested != local.profile || requested.id.isEmpty) {
    return false;
  }
  final kdf = sodium.crypto.pwhash;
  final aead = sodium.crypto.aeadXChaCha20Poly1305IETF;
  return requested.passes >= kdf.opsLimitMin &&
      requested.passes <= kdf.opsLimitMax &&
      requested.memoryBytes >= kdf.memLimitMin &&
      requested.memoryBytes <= kdf.memLimitMax &&
      passwordBytes >= kdf.passwdMin &&
      passwordBytes <= kdf.passwdMax &&
      passwordBytes <= local.maxPasswordBytes &&
      saltBytes == kdf.saltBytes &&
      nonceBytes == aead.nonceBytes &&
      associatedDataBytes >= 0 &&
      associatedDataBytes <= local.maxAssociatedDataBytes &&
      combinedBytes >= aead.aBytes &&
      combinedBytes <= local.maxCombinedBytes;
}

/// Opens one already buffered candidate using trusted [local] limits.
/// Returns null on rejection or sodium failure. The caller owns all buffers.
Uint8List? openPortableBackupCandidate(
  SodiumSumo sodium, {
  required BackupLimits? local,
  required BackupProfile requested,
  required Uint8List password,
  required Uint8List salt,
  required Uint8List nonce,
  required Uint8List associatedData,
  required Uint8List combined,
}) {
  if (!admitsPortableBackup(
    sodium,
    local: local,
    requested: requested,
    passwordBytes: password.length,
    saltBytes: salt.length,
    nonceBytes: nonce.length,
    associatedDataBytes: associatedData.length,
    combinedBytes: combined.length,
  )) {
    return null;
  }
  final aead = sodium.crypto.aeadXChaCha20Poly1305IETF;
  try {
    final key = sodium.crypto.pwhash(
      outLen: aead.keyBytes,
      password: Int8List.sublistView(password),
      salt: salt,
      opsLimit: requested.passes,
      memLimit: requested.memoryBytes,
      alg: CryptoPwhashAlgorithm.argon2id13,
    );
    try {
      return aead.decrypt(
        cipherText: combined,
        nonce: nonce,
        key: key,
        additionalData: associatedData,
      );
    } finally {
      key.dispose();
    }
  } on SodiumException {
    return null;
  }
}
