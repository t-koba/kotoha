import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:ffi/ffi.dart';
import 'package:flutter/foundation.dart' show listEquals;
import 'package:path_provider/path_provider.dart';

import 'draft_file_store.dart';

/// Private application support storage. All writers must use this backend:
/// Darwin locks are advisory, not protection against same-user tampering.
final class AppleDraftFileBackend implements DraftFileBackend {
  AppleDraftFileBackend._(this._root);

  static Future<AppleDraftFileBackend> open({Directory? directory}) async {
    if (!Platform.isIOS && !Platform.isMacOS) {
      throw const DraftFileStoreException(DraftFileFailure.unsupportedPlatform);
    }
    try {
      final root =
          directory ??
          Directory('${(await getApplicationSupportDirectory()).path}/drafts');
      final absolute = root.absolute;
      await absolute.create(recursive: true);
      return AppleDraftFileBackend._(absolute.path);
    } on FileSystemException catch (error) {
      throw DraftFileStoreException(
        DraftFileFailure.location,
        osError: error.osError?.errorCode,
      );
    } catch (_) {
      throw const DraftFileStoreException(DraftFileFailure.location);
    }
  }

  final String _root;
  static final _keyPattern = RegExp(r'^[0-9a-f]{64}$');

  @override
  String canonicalKey(String name) {
    if (name.isEmpty) throw ArgumentError('Draft name must not be empty');
    // Hash exact UTF-16 code units in a fixed byte order, including unpaired
    // surrogates. Apple filename case folding never sees the logical name.
    final encoded = ByteData(name.length * 2);
    for (var i = 0; i < name.length; i++) {
      encoded.setUint16(i * 2, name.codeUnitAt(i), Endian.little);
    }
    return sha256.convert(encoded.buffer.asUint8List()).toString();
  }

  String _stem(String key, DraftFileFailure failure) {
    if (key.length != 64 || !_keyPattern.hasMatch(key)) {
      throw DraftFileStoreException(failure);
    }
    return '$_root/$key';
  }

  @override
  Future<Uint8List?> readCommitted(String key) => _read(key, staging: false);

  @override
  Future<Uint8List?> readStaging(String key) => _read(key, staging: true);

  Future<Uint8List?> _read(String key, {required bool staging}) async {
    const failure = DraftFileFailure.read;
    final stem = _stem(key, failure);
    final file = File(staging ? '$stem.pending' : '$stem.draft');
    Future<Uint8List?> read() async {
      if (!await _regular(file, failure)) return null;
      return file.readAsBytes();
    }

    try {
      return await (staging
          ? withAppleDraftLock('$stem.lock', failure, read)
          : read());
    } on FileSystemException catch (error) {
      throw _failure(failure, error);
    }
  }

  @override
  Future<bool> stagingExists(String key) async {
    const failure = DraftFileFailure.read;
    try {
      return await _regular(File('${_stem(key, failure)}.pending'), failure);
    } on FileSystemException catch (error) {
      throw _failure(failure, error);
    }
  }

  Future<bool> _regular(File file, DraftFileFailure failure) async {
    final type = await FileSystemEntity.type(file.path, followLinks: false);
    if (type == FileSystemEntityType.file) return true;
    if (type == FileSystemEntityType.notFound) {
      // type() can hide permission errors. Confirm a missing leaf, not a
      // missing support directory, before allowing initialization.
      try {
        await file.length();
        return await FileSystemEntity.type(file.path, followLinks: false) ==
                FileSystemEntityType.file
            ? true
            : throw DraftFileStoreException(failure);
      } on PathNotFoundException {
        if (await Directory(_root).exists()) return false;
      }
    }
    throw DraftFileStoreException(failure);
  }

  @override
  Future<void> writeAndCommit(String key, Uint8List bytes) =>
      _stage(key, bytes, DraftFileFailure.stage);

  @override
  Future<void> commitStaging(String key, Uint8List expected) =>
      _stage(key, expected, DraftFileFailure.commit);

  @override
  Future<void> preserveStaging(String key, Uint8List expected) =>
      _stage(key, expected, DraftFileFailure.preserve);

  @override
  Future<void> discardStaging(String key, {Uint8List? expected}) =>
      _stage(key, expected, DraftFileFailure.discard);

  Future<void> _stage(
    String key,
    Uint8List? bytes,
    DraftFileFailure phase,
  ) async {
    final stem = _stem(key, phase);
    final pending = File('$stem.pending');
    final committed = File('$stem.draft');
    try {
      await withAppleDraftLock('$stem.lock', phase, () async {
        final create = phase == DraftFileFailure.stage;
        final discard = phase == DraftFileFailure.discard;
        if (create) {
          try {
            await pending.create(exclusive: true);
          } on PathExistsException catch (error) {
            throw _failure(DraftFileFailure.savePending, error);
          }
        } else if (!await _regular(pending, phase)) {
          if (discard && bytes == null) return;
          throw DraftFileStoreException(phase);
        }

        RandomAccessFile? handle;
        try {
          // Retain one handle through comparison, flush and publication.
          // POSIX names the source by path, so the guard spans rename too.
          handle = await pending.open(
            mode: discard ? FileMode.read : FileMode.append,
          );
          if (create) {
            await handle.writeFrom(bytes!);
          } else if (bytes != null) {
            await handle.setPosition(0);
            if ((!discard && bytes.isEmpty) ||
                await handle.length() != bytes.length ||
                !listEquals(await handle.read(bytes.length), bytes)) {
              throw DraftFileStoreException(phase);
            }
          }
          if (discard) {
            await pending.delete();
          } else {
            await handle.flush();
            if (create) phase = DraftFileFailure.commit;
            final exists = await _regular(committed, phase);
            if (phase == DraftFileFailure.preserve) {
              if (exists) throw DraftFileStoreException(phase);
              _preserve(
                pending.path,
                '$stem.${sha256.convert(bytes!)}.recovery',
              );
            } else {
              await pending.rename(committed.path);
            }
          }
          _syncDirectory(_root);
        } on FileSystemException {
          if (phase == DraftFileFailure.stage) {
            try {
              await pending.delete();
            } on FileSystemException {
              // Only clean up our own failed write, best effort.
            }
          }
          rethrow;
        } finally {
          try {
            await handle?.close();
          } on FileSystemException {
            // A successful rename or unlink cannot now be rolled back.
          }
        }
      });
    } on FileSystemException catch (error) {
      throw _failure(phase, error);
    }
  }
}

DraftFileStoreException _failure(
  DraftFileFailure phase,
  FileSystemException error,
) => DraftFileStoreException(phase, osError: error.osError?.errorCode);

// File.rename replaces the destination on POSIX. Recovery must not.
void _preserve(String pending, String recovery) {
  using((arena) {
    const renameExcl = 0x4; // Darwin RENAME_EXCL
    if (_rename(
          pending.toNativeUtf8(allocator: arena),
          recovery.toNativeUtf8(allocator: arena),
          renameExcl,
        ) !=
        0) {
      throw const DraftFileStoreException(DraftFileFailure.preserve);
    }
  });
}

// dart:io has no directory handles. Sync metadata where the filesystem
// permits it; a post-rename sync failure cannot mean staging is pending.
void _syncDirectory(String path) {
  final fd = using((arena) => _open(path.toNativeUtf8(allocator: arena), 0));
  if (fd < 0) return;
  try {
    _fsync(fd);
  } finally {
    _close(fd);
  }
}

final _fsync = _libc.lookupFunction<Int32 Function(Int32), int Function(int)>(
  'fsync',
);
final _libc = DynamicLibrary.process();
final _rename = _libc
    .lookupFunction<
      Int32 Function(Pointer<Utf8>, Pointer<Utf8>, Uint32),
      int Function(Pointer<Utf8>, Pointer<Utf8>, int)
    >('renamex_np');
final _open = _libc
    .lookupFunction<
      Int32 Function(Pointer<Utf8>, Int32),
      int Function(Pointer<Utf8>, int)
    >('open');
final _close = _libc.lookupFunction<Int32 Function(Int32), int Function(int)>(
  'close',
);
final _flock = _libc
    .lookupFunction<Int32 Function(Int32, Int32), int Function(int, int)>(
      'flock',
    );

/// Unlike POSIX File.lock, flock belongs to an open file description and
/// excludes other isolates in the same process too. Never unlink a lock
/// file: contenders must all lock the same inode, even across renames.
Future<T> withAppleDraftLock<T>(
  String path,
  DraftFileFailure failure,
  Future<T> Function() operation,
) async {
  if (!Platform.isIOS && !Platform.isMacOS) {
    throw const DraftFileStoreException(DraftFileFailure.unsupportedPlatform);
  }
  await File(path).create();
  const flags = 0x100 | 0x4; // O_NOFOLLOW | O_NONBLOCK, read-only
  final fd = using(
    (arena) => _open(path.toNativeUtf8(allocator: arena), flags),
  );
  if (fd < 0) throw DraftFileStoreException(failure);
  try {
    const exclusiveNonblocking = 2 | 4; // LOCK_EX | LOCK_NB
    if (_flock(fd, exclusiveNonblocking) != 0) {
      throw DraftFileStoreException(
        failure == DraftFileFailure.lock
            ? failure
            : DraftFileFailure.savePending,
      );
    }
    return await operation();
  } finally {
    _close(fd);
  }
}
