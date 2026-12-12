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

typedef SealedBackupCandidate = ({
  Uint8List salt,
  Uint8List nonce,
  Uint8List combined,
});

/// Seals buffered bytes under the trusted local profile only. Returns null on
/// rejection or sodium failure. The caller owns all input and output buffers.
SealedBackupCandidate? sealPortableBackupCandidate(
  SodiumSumo sodium, {
  required BackupLimits? local,
  required Uint8List password,
  required Uint8List associatedData,
  required Uint8List plaintext,
}) {
  if (local == null || password.isEmpty) return null;
  final saltBytes = sodium.crypto.pwhash.saltBytes;
  final aead = sodium.crypto.aeadXChaCha20Poly1305IETF;
  if (!admitsPortableBackup(
    sodium,
    local: local,
    requested: local.profile,
    passwordBytes: password.length,
    saltBytes: saltBytes,
    nonceBytes: aead.nonceBytes,
    associatedDataBytes: associatedData.length,
    combinedBytes: plaintext.length + aead.aBytes,
  )) {
    return null;
  }
  try {
    final salt = sodium.randombytes.buf(saltBytes);
    final nonce = sodium.randombytes.buf(aead.nonceBytes);
    final combined = _withBackupKey(
      sodium,
      local.profile,
      password,
      salt,
      (key) => aead.encrypt(
        message: plaintext,
        nonce: nonce,
        key: key,
        additionalData: associatedData,
      ),
    );
    return (salt: salt, nonce: nonce, combined: combined);
  } on SodiumException {
    return null;
  }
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
  try {
    return _withBackupKey(
      sodium,
      requested,
      password,
      salt,
      (key) => sodium.crypto.aeadXChaCha20Poly1305IETF.decrypt(
        cipherText: combined,
        nonce: nonce,
        key: key,
        additionalData: associatedData,
      ),
    );
  } on SodiumException {
    return null;
  }
}

Uint8List _withBackupKey(
  SodiumSumo sodium,
  BackupProfile profile,
  Uint8List password,
  Uint8List salt,
  Uint8List Function(SecureKey) use,
) {
  final key = sodium.crypto.pwhash(
    outLen: sodium.crypto.aeadXChaCha20Poly1305IETF.keyBytes,
    password: Int8List.sublistView(password),
    salt: salt,
    opsLimit: profile.passes,
    memLimit: profile.memoryBytes,
    alg: CryptoPwhashAlgorithm.argon2id13,
  );
  try {
    return use(key);
  } finally {
    key.dispose();
  }
}

/// Buffers exactly [combinedBytes] from [combined] under trusted [local] limits.
/// The source must bound its own chunks and finish; authentication waits for EOF.
Future<Uint8List?> openPortableBackupStream(
  SodiumSumo sodium, {
  required BackupLimits? local,
  required BackupProfile requested,
  required Uint8List password,
  required Uint8List salt,
  required Uint8List nonce,
  required Uint8List associatedData,
  required int combinedBytes,
  required Stream<List<int>> combined,
}) async {
  if (!admitsPortableBackup(
    sodium,
    local: local,
    requested: requested,
    passwordBytes: password.length,
    saltBytes: salt.length,
    nonceBytes: nonce.length,
    associatedDataBytes: associatedData.length,
    combinedBytes: combinedBytes,
  )) {
    return null;
  }
  final secret = Uint8List.fromList(password);
  try {
    final saltCopy = Uint8List.fromList(salt);
    final nonceCopy = Uint8List.fromList(nonce);
    final ad = Uint8List.fromList(associatedData);
    final bytes = Uint8List(combinedBytes);
    var offset = 0;
    try {
      await for (final chunk in combined) {
        if (chunk.length > combinedBytes - offset) return null;
        if (chunk is Uint8List) {
          bytes.setRange(offset, offset + chunk.length, chunk);
          offset += chunk.length;
        } else {
          for (final byte in chunk) {
            if (byte < 0 || byte > 255) return null;
            bytes[offset++] = byte;
          }
        }
      }
    } catch (_) {
      return null;
    }
    if (offset != combinedBytes) return null;
    return openPortableBackupCandidate(
      sodium,
      local: local,
      requested: requested,
      password: secret,
      salt: saltCopy,
      nonce: nonceCopy,
      associatedData: ad,
      combined: bytes,
    );
  } finally {
    secret.fillRange(0, secret.length, 0);
  }
}
