import 'dart:typed_data';

import 'package:sodium/sodium_sumo.dart';

import 'portable_backup_preflight.dart';
import 'workspace.dart';
import 'workspace_payload.dart';

// A nonempty identity in the experimental manifest's uint32 field.
bool _validIdentity(int bits) => bits > 0 && bits <= 0xffffffff;

/// Experimental only. Returns null on policy, recovery or crypto rejection.
/// Encoding failures (including oversized drafts) throw a sanitized FormatException.
Future<Stream<Uint8List>?> sealWorkspaceBackupEnvelope(
  SodiumSumo sodium, {
  required BackupLimits? local,
  required int workspaceCapabilities,
  required String passphrase,
  required TextWorkspaceDraft draft,
}) async {
  if (local == null || !_validIdentity(workspaceCapabilities)) return null;
  final tagBytes = sodium.crypto.aeadXChaCha20Poly1305IETF.aBytes;
  if (local.maxCombinedBytes <= tagBytes) return null;
  return withRecoveryPassphrase<Stream<Uint8List>?>(
    sodium,
    local: local,
    passphrase: passphrase,
    use: (password) {
      final bytes = encodeWorkspacePayload(
        draft,
        maxBytes: local.maxCombinedBytes - tagBytes,
      );
      try {
        return sealManifestBackupEnvelope(
          sodium,
          local: local,
          supportedCapabilities: workspaceCapabilities,
          requiredCapabilities: workspaceCapabilities,
          password: password,
          plaintext: bytes,
        );
      } finally {
        bytes.fillRange(0, bytes.length, 0);
      }
    },
  );
}

/// Experimental only. Finish [collectManifestBackupEnvelope] before calling.
/// Returns null on rejection; malformed authenticated workspace payloads
/// throw a sanitized FormatException.
Future<TextWorkspaceDraft?> restoreWorkspaceBackupCandidate(
  SodiumSumo sodium, {
  required BackupLimits? local,
  required int workspaceCapabilities,
  required String passphrase,
  required ManifestBackupCandidate candidate,
}) async {
  if (local == null || !_validIdentity(workspaceCapabilities)) return null;
  final opened = await withRecoveryPassphrase<OpenedManifest?>(
    sodium,
    local: local,
    passphrase: passphrase,
    use: (password) => openManifestBackupCandidate(
      sodium,
      local: local,
      supportedCapabilities: workspaceCapabilities,
      password: password,
      candidate: candidate,
    ),
  );
  if (opened == null) return null;
  final bytes = opened.plaintext;
  try {
    if (opened.requiredCapabilities != workspaceCapabilities) return null;
    return decodeWorkspacePayload(bytes);
  } finally {
    bytes.fillRange(0, bytes.length, 0);
  }
}
