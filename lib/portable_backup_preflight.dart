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
