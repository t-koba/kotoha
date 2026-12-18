import 'dart:async';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:file_selector_platform_interface/file_selector_platform_interface.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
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
  /// Cheap readiness check: verifies the crypto worker/provider can run
  /// (worker spawn plus sodium init for production). Performs NO KDF
  /// derivation and never falls back to plaintext.
  Future<bool> probeReady();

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

  /// The sodium handle is already constructed, so the service is ready:
  /// handle presence is its readiness.
  @override
  Future<bool> probeReady() async => true;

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

/// Approved production backup profile: Argon2id13 at libsodium interactive
/// limits (2 passes, 64 MiB), chosen because the sodium/libsodium dependency
/// is already reviewed and pinned (see design/sqlcipher_audit.md §9.5).
const productionBackupProfile = (
  id: 'argon2id13-interactive-v1',
  passes: 2,
  memoryBytes: 64 * 1024 * 1024,
);

/// Approved production backup limits: at most 1024 passphrase bytes, a
/// 256-byte header AD bound covering the 55-byte production manifest header
/// with headroom, and a combined cap of the 8 MiB document bound plus 1 MiB
/// of format/JSON overhead allowance.
const productionBackupLimits = (
  profile: productionBackupProfile,
  maxPasswordBytes: 1024,
  maxAssociatedDataBytes: 256,
  maxCombinedBytes: 8 * 1024 * 1024 + 1024 * 1024,
);

/// Production workspace capability identity for portable backup.
const productionWorkspaceBackupCapabilities = 1;

/// Largest manifest header any profile ID allows: the fixed 31-byte framing
/// plus the longest admissible 255-byte profile ID. The calling isolate
/// buffers at most the combined ciphertext cap plus this header.
const _maxManifestHeaderBytes = 31 + 255;

/// Largest accepted production backup envelope file: the combined ciphertext
/// cap plus the largest possible manifest header (the slack also covers the
/// 16-byte salt and 24-byte nonce). The restore picker and the production
/// restore buffer share this cap, so every envelope the production export
/// can create remains restorable through the UI picker.
final maxProductionBackupEnvelopeBytes =
    productionBackupLimits.maxCombinedBytes + _maxManifestHeaderBytes;

/// Production backup service. Argon2id13 derivation runs in a worker isolate
/// (`Isolate.run` from `dart:isolate`): the worker initializes its own sodium
/// handle with `SodiumSumoInit.init()` and uses the existing manifest backup
/// helpers under [productionBackupLimits] with [productionWorkspaceBackupCapabilities].
/// Only plain Dart data crosses the isolate boundary. Failures and
/// rejections return null without throwing raw details; there is never a
/// plaintext fallback.
final class _ProductionWorkspaceBackupService
    implements WorkspaceBackupService {
  const _ProductionWorkspaceBackupService();

  @override
  Future<bool> probeReady() async {
    try {
      return await Isolate.run(() async {
        await SodiumSumoInit.init();
        return true;
      });
    } catch (_) {
      return false;
    }
  }

  @override
  Future<Stream<Uint8List>?> sealEnvelope(
    TextWorkspaceDraft draft,
    String passphrase,
  ) async {
    try {
      final bytes = await Isolate.run(
        () => _sealProductionBackup(draft, passphrase),
      );
      if (bytes == null) return null;
      return Stream.value(bytes);
    } catch (_) {
      return null;
    }
  }

  @override
  Future<TextWorkspaceDraft?> restoreEnvelope(
    Stream<List<int>> envelope,
    String passphrase,
  ) async {
    final bytes = await _collectBoundedProductionEnvelope(envelope);
    if (bytes == null) return null;
    try {
      return await Isolate.run(
        () => _restoreProductionBackup(bytes, passphrase),
      );
    } catch (_) {
      return null;
    }
  }
}

/// Buffers [envelope] on the calling isolate under a hard byte cap: the
/// production combined ciphertext limit plus the largest possible manifest
/// header. Returns null beyond the cap instead of buffering unbounded input.
Future<Uint8List?> _collectBoundedProductionEnvelope(
  Stream<List<int>> envelope,
) async {
  final cap = maxProductionBackupEnvelopeBytes;
  final bytes = BytesBuilder(copy: false);
  try {
    await for (final chunk in envelope) {
      if (chunk.length > cap - bytes.length) return null;
      bytes.add(chunk);
    }
  } catch (_) {
    return null;
  }
  return bytes.takeBytes();
}

/// Worker entry: seals [draft] under the production profile and returns the
/// collected envelope bytes (Dart-owned; no native views cross isolates).
Future<Uint8List?> _sealProductionBackup(
  TextWorkspaceDraft draft,
  String passphrase,
) async {
  final sodium = await SodiumSumoInit.init();
  try {
    final envelope = await sealWorkspaceBackupEnvelope(
      sodium,
      local: productionBackupLimits,
      workspaceCapabilities: productionWorkspaceBackupCapabilities,
      passphrase: passphrase,
      draft: draft,
    );
    if (envelope == null) return null;
    final bytes = BytesBuilder(copy: false);
    await for (final chunk in envelope) {
      bytes.add(chunk);
    }
    return bytes.takeBytes();
  } catch (_) {
    return null;
  }
}

/// Worker entry: collects [bytes] and restores the draft under the
/// production profile. Returns the plain Dart draft on success, null on any
/// rejection or failure.
Future<TextWorkspaceDraft?> _restoreProductionBackup(
  Uint8List bytes,
  String passphrase,
) async {
  final sodium = await SodiumSumoInit.init();
  try {
    final candidate = await collectManifestBackupEnvelope(
      sodium,
      local: productionBackupLimits,
      supportedCapabilities: productionWorkspaceBackupCapabilities,
      envelope: Stream.value(bytes),
    );
    if (candidate == null) return null;
    return await restoreWorkspaceBackupCandidate(
      sodium,
      local: productionBackupLimits,
      workspaceCapabilities: productionWorkspaceBackupCapabilities,
      passphrase: passphrase,
      candidate: candidate,
    );
  } catch (_) {
    return null;
  }
}

/// Production backup on native platforms, where worker isolates can derive
/// the production KDF profile. Null on web, where `Isolate.run` derivation
/// is unavailable. Callers show no enabled backup action when this returns
/// null and never fall back to plaintext.
WorkspaceBackupService? openProductionWorkspaceBackupService() {
  if (kIsWeb) return null;
  return const _ProductionWorkspaceBackupService();
}

/// Document bridge for the mobile backup route (Android SAF / iOS document flow).
const _mobileBackupChannel = MethodChannel('org.kotoha/text_import');

/// Picks one backup file through the system picker and buffers it under
/// [maxProductionBackupEnvelopeBytes], the same cap the production restore
/// buffer enforces. Returns null when the picker is cancelled.
/// Throws [TextDocumentTooLarge] before reading an oversized file.
Future<Stream<List<int>>?> pickBackupEnvelope() async {
  if (!kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS)) {
    Object? reply;
    try {
      reply = await _mobileBackupChannel.invokeMethod<Object?>('openBackup', {
        'maxBytes': maxProductionBackupEnvelopeBytes,
      });
    } on PlatformException catch (e) {
      // The native bridge enforces maxBytes and reports an oversized backup
      // as too_large. Preserve the size cause; other codes stay distinct.
      if (e.code == 'too_large') throw const TextDocumentTooLarge();
      rethrow;
    }
    if (reply == null) return null;
    if (reply is! Map ||
        reply['name'] is! String ||
        (reply['name'] as String).isEmpty ||
        reply['bytes'] is! Uint8List) {
      throw const FormatException('Invalid backup response.');
    }
    final bytes = reply['bytes'] as Uint8List;
    if (bytes.length > maxProductionBackupEnvelopeBytes) {
      throw const FormatException('Invalid backup response.');
    }
    return Stream.value(bytes) as Stream<List<int>>;
  }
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
  if (await file.length() > maxProductionBackupEnvelopeBytes) {
    throw const TextDocumentTooLarge();
  }
  final bytes = BytesBuilder(copy: false);
  await for (final chunk in file.openRead()) {
    if (chunk.length > maxProductionBackupEnvelopeBytes - bytes.length) {
      throw const TextDocumentTooLarge();
    }
    bytes.add(chunk);
  }
  return Stream.value(bytes.takeBytes());
}

/// Writes [bytes] through the mobile document bridge (Android SAF /
/// iOS document flow). Returns
/// false when the user cancels. Throws [FormatException] for an empty or
/// oversized payload, and lets [PlatformException] propagate.
Future<bool> saveMobileBackupEnvelope(
  Uint8List bytes,
  String suggestedName,
) async {
  if (bytes.isEmpty || bytes.length > maxProductionBackupEnvelopeBytes) {
    throw const FormatException('Invalid backup payload.');
  }
  final reply = await _mobileBackupChannel.invokeMethod<Object?>(
    'createBackup',
    {'name': suggestedName, 'bytes': bytes},
  );
  if (reply == null) return false;
  if (reply is! Map || reply['name'] is! String) {
    throw const FormatException('Invalid backup response.');
  }
  return true;
}
