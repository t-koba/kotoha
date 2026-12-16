import 'dart:io';

import 'package:path_provider/path_provider.dart';

import 'draft_envelope.dart';
import 'draft_file_store.dart';
import 'draft_key_initializer.dart';
import 'draft_store.dart';
import 'windows_draft_aead.dart';
import 'windows_draft_file_backend.dart';
import 'windows_protected_key_store.dart';
import 'workspace.dart';
import 'workspace_draft_store.dart';

/// One workspace and DPAPI key per private application support directory.
/// Tests may supply an isolated support directory, not a draft subdirectory.
final class WindowsDraftStore implements WorkspaceDraftStore {
  const WindowsDraftStore({this._directory});

  final Directory? _directory;

  @override
  Future<DraftSnapshot?> load() => _run((store) async => store?.load());

  /// Inspect staging under the profile lock without initializing a key.
  @override
  Future<DraftSnapshot?> inspectPending() =>
      _run((store) async => store?.inspectPending());

  /// Unauthenticated identity for review, including malformed staging.
  @override
  Future<String?> pendingRevision() =>
      _run((store) async => store?.pendingRevision());

  /// Whether staging exists and is zero bytes. Recovery needs this because
  /// preserve rejects empty staging while discard permits reviewed empty
  /// staging; the identity alone cannot distinguish the two.
  @override
  Future<bool> pendingIsEmpty() => _run(
    (store) async =>
        (await store?.fileStore.inspectPending())?.isEmpty ?? false,
  );

  /// Retain a reviewed nonempty first save, even if incomplete, without
  /// authenticating it or replacing any existing recovery file.
  @override
  Future<void> preservePending({required String pendingRevision}) =>
      _run((store) {
        if (store == null) throw const DraftConflict();
        return store.preservePending(pendingRevision: pendingRevision);
      });

  /// Reject only reviewed staging, keeping the authenticated committed draft.
  /// Null requires committed absence and permits only reviewed empty staging.
  @override
  Future<void> discardPending({
    required String pendingRevision,
    required String? expectedRevision,
  }) => _run((store) {
    if (store == null) throw const DraftConflict();
    return store.discardPending(
      pendingRevision: pendingRevision,
      expectedRevision: expectedRevision,
    );
  });

  /// Publish reviewed staging under the profile lock, without creating a key.
  @override
  Future<String> resumePending({
    required String pendingRevision,
    required String? expectedRevision,
  }) => _run((store) {
    if (store == null) throw const DraftConflict();
    return store.resumePending(
      pendingRevision: pendingRevision,
      expectedRevision: expectedRevision,
    );
  });

  /// Null expects absence. Only creation can initialize a missing key.
  @override
  Future<String> save(
    TextWorkspaceDraft draft, {
    required String? expectedRevision,
  }) async {
    final captured = draft.copyWith();
    return _run((store) {
      if (store == null) throw const DraftConflict();
      return store.save(captured, expectedRevision: expectedRevision);
    }, create: expectedRevision == null);
  }

  Future<T> _run<T>(
    Future<T> Function(DraftStore?) operation, {
    bool create = false,
  }) async {
    if (!Platform.isWindows) {
      throw const DraftFileStoreException(DraftFileFailure.unsupportedPlatform);
    }
    final Directory support;
    try {
      support = (_directory ?? await getApplicationSupportDirectory()).absolute;
      await support.create(recursive: true);
    } on Exception {
      throw const DraftFileStoreException(DraftFileFailure.location);
    }

    // Ownership is the Windows byte lock, never the existence of this file.
    // Never truncate or unlink it: another handle may already be open.
    try {
      final handle = await File('${support.path}\\draft.lock')
          .open(mode: FileMode.append);
      try {
        await handle.lock(FileLock.exclusive, 0, 1);
        try {
          return await _locked(support, operation, create);
        } finally {
          await handle.unlock(0, 1);
        }
      } finally {
        await handle.close();
      }
    } on FileSystemException catch (error) {
      throw DraftFileStoreException(
        DraftFileFailure.lock,
        osError: error.osError?.errorCode,
      );
    }
  }

  Future<T> _locked<T>(
    Directory support,
    Future<T> Function(DraftStore?) operation,
    bool create,
  ) async {
    final file = DraftFileStore(
      backend: await WindowsDraftFileBackend.open(
        directory: Directory('${support.path}\\drafts'),
      ),
      name: 'draft',
    );
    final key = !create
        ? await loadDraftKey(
            await openWindowsProtectedKeyStore(directory: support),
            file,
          )
        : await initializeWindowsDraftKey(directory: support, draft: file);
    if (key == null) return operation(null);
    try {
      const cng = WindowsDraftAead();
      final store = DraftStore.borrowingKey(
        fileStore: file,
        envelope: const DraftEnvelopeCodec(aead: cng, nonce: cng),
        key: key,
      );
      return await operation(store);
    } finally {
      key.fillRange(0, key.length, 0);
    }
  }
}
