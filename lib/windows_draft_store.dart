import 'dart:io';

import 'package:path_provider/path_provider.dart';

import 'draft_envelope.dart';
import 'draft_file_store.dart';
import 'draft_key_initializer.dart';
import 'draft_store.dart';
import 'src/draft_operations.dart';
import 'src/locked_draft_store.dart';
import 'windows_draft_aead.dart';
import 'windows_draft_file_backend.dart';
import 'windows_protected_key_store.dart';

/// One workspace and DPAPI key per private application support directory.
/// Tests may supply an isolated support directory, not a draft subdirectory.
final class WindowsDraftStore extends LockedDraftStore {
  const WindowsDraftStore({this._directory});

  final Directory? _directory;

  @override
  Future<T> runLocked<T>(
    Future<T> Function(DraftOperations? operation) operation, {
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
    Future<T> Function(DraftOperations?) operation,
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
