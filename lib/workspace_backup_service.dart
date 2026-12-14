import 'dart:async';
import 'dart:typed_data';

import 'package:file_selector_platform_interface/file_selector_platform_interface.dart';
import 'package:sodium/sodium_sumo.dart';

import 'portable_backup_preflight.dart';
import 'text_document_picker.dart';
import 'workspace.dart';
import 'workspace_backup.dart';

/// Authenticated portable-backup boundary for the text workspace.
///
/// The service owns the trusted sodium handle, limits and capability mask.
/// A null service means backup is unavailable: the UI shows no enabled
/// backup action and never falls back to plaintext.
abstract interface class WorkspaceBackupService {
  Future<Stream<Uint8List>?> sealEnvelope(
    TextWorkspaceDraft draft,
    String passphrase,
  );

  Future<TextWorkspaceDraft?> restoreEnvelope(
    Stream<List<int>> envelope,
    String passphrase,
  );
}

final class SodiumWorkspaceBackupService implements WorkspaceBackupService {
  const SodiumWorkspaceBackupService({
    required this.sodium,
    required this.local,
    required this.workspaceCapabilities,
  });

  final SodiumSumo sodium;
  final BackupLimits local;
  final int workspaceCapabilities;

  @override
  Future<Stream<Uint8List>?> sealEnvelope(
    TextWorkspaceDraft draft,
    String passphrase,
  ) => sealWorkspaceBackupEnvelope(
    sodium,
    local: local,
    workspaceCapabilities: workspaceCapabilities,
    passphrase: passphrase,
    draft: draft,
  );

  @override
  Future<TextWorkspaceDraft?> restoreEnvelope(
    Stream<List<int>> envelope,
    String passphrase,
  ) async {
    final candidate = await collectManifestBackupEnvelope(
      sodium,
      local: local,
      supportedCapabilities: workspaceCapabilities,
      envelope: envelope,
    );
    if (candidate == null) return null;
    return restoreWorkspaceBackupCandidate(
      sodium,
      local: local,
      workspaceCapabilities: workspaceCapabilities,
      passphrase: passphrase,
      candidate: candidate,
    );
  }
}

/// Production backup is unavailable: no KDF profile or capability assignment
/// is approved for release, so there is nothing to seal or open against.
/// Callers show no enabled backup action when this returns null.
WorkspaceBackupService? openProductionWorkspaceBackupService() => null;

/// Picks one backup file through the system picker and buffers it under the
/// shared document size bound. Returns null when the picker is cancelled.
/// Throws [TextDocumentTooLarge] before reading an oversized file.
Future<Stream<List<int>>?> pickBackupEnvelope() async {
  final file = await FileSelectorPlatform.instance.openFile(
    acceptedTypeGroups: const [
      XTypeGroup(
        label: 'Kotoha encrypted backup',
        extensions: ['kotoha-backup', 'bin'],
        uniformTypeIdentifiers: ['public.data'],
      ),
    ],
  );
  if (file == null) return null;
  if (await file.length() > maxTextImportBytes) {
    throw const TextDocumentTooLarge();
  }
  final bytes = BytesBuilder(copy: false);
  await for (final chunk in file.openRead()) {
    if (chunk.length > maxTextImportBytes - bytes.length) {
      throw const TextDocumentTooLarge();
    }
    bytes.add(chunk);
  }
  return Stream.value(bytes.takeBytes());
}
