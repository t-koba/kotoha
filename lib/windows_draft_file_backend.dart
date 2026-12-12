import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:ffi/ffi.dart';
import 'package:path_provider/path_provider.dart';
import 'package:win32/win32.dart';

import 'draft_file_store.dart';

/// Stores opaque bytes in the Windows app's user-profile support directory.
/// An injected directory is for isolated runtime tests. Inherited profile
/// ACLs are relied on; this is not protection against same-user tampering.
class WindowsDraftFileBackend implements DraftFileBackend {
  WindowsDraftFileBackend._(this._root);

  static Future<WindowsDraftFileBackend> open({Directory? directory}) async {
    if (!Platform.isWindows) {
      throw const DraftFileStoreException(DraftFileFailure.unsupportedPlatform);
    }
    try {
      final root =
          directory ??
          Directory('${(await getApplicationSupportDirectory()).path}\\drafts');
      final absolute = root.absolute;
      await absolute.create(recursive: true);
      return WindowsDraftFileBackend._(absolute.path);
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
    // surrogates. Windows filename case folding never sees the logical name.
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
    return '$_root\\$key';
  }

  // The support directory must already exist. PATH_NOT_FOUND, unlike a
  // missing leaf, is also a storage-location fault and is not treated as empty.
  @override
  Future<Uint8List?> readCommitted(String key) => _read(key, staging: false);

  @override
  Future<Uint8List?> readStaging(String key) => _read(key, staging: true);

  Future<Uint8List?> _read(String key, {required bool staging}) async {
    // Reject directories and reparse points before opening staging. A live
    // writer's no-sharing handle denies this read even outside the profile lock.
    if (staging && !await stagingExists(key)) return null;
    final stem = _stem(key, DraftFileFailure.read);
    final path = staging ? '$stem.pending' : '$stem.draft';
    try {
      return await File(path).readAsBytes();
    } on FileSystemException catch (error) {
      final code = error.osError?.errorCode;
      if (code == ERROR_FILE_NOT_FOUND) return null;
      throw DraftFileStoreException(
        staging && code == ERROR_SHARING_VIOLATION
            ? DraftFileFailure.savePending
            : DraftFileFailure.read,
        osError: code,
      );
    }
  }

  @override
  Future<bool> stagingExists(String key) async {
    const failure = DraftFileFailure.read;
    final path = '${_stem(key, failure)}.pending';
    return using((arena) {
      final result = GetFileAttributes(_nativePath(path, arena));
      // INVALID_FILE_ATTRIBUTES is a DWORD with all bits set.
      if (result.value == 0xffffffff) {
        if (result.error == ERROR_FILE_NOT_FOUND) return false;
        throw DraftFileStoreException(failure, osError: result.error.code);
      }
      if (result.value &
              (FILE_ATTRIBUTE_DIRECTORY | FILE_ATTRIBUTE_REPARSE_POINT) !=
          0) {
        throw const DraftFileStoreException(failure);
      }
      return true;
    });
  }

  @override
  Future<void> writeAndCommit(String key, Uint8List bytes) async {
    final stem = _stem(key, DraftFileFailure.stage);
    // Synchronous native operations keep one handle throughout, but the write
    // and flush must not block the calling isolate.
    await Isolate.run(() => _commit(stem, bytes, resume: false));
  }

  @override
  Future<void> commitStaging(String key, Uint8List expected) async {
    final stem = _stem(key, DraftFileFailure.commit);
    await Isolate.run(() => _commit(stem, expected, resume: true));
  }

  static void _commit(String stem, Uint8List bytes, {required bool resume}) {
    final failure = resume ? DraftFileFailure.commit : DraftFileFailure.stage;
    using((arena) {
      final opened = CreateFile(
        _nativePath('$stem.pending', arena),
        resume ? GENERIC_READ | GENERIC_WRITE | DELETE : GENERIC_WRITE | DELETE,
        FILE_SHARE_NONE,
        null,
        resume ? OPEN_EXISTING : CREATE_NEW,
        resume ? FILE_FLAG_OPEN_REPARSE_POINT : FILE_ATTRIBUTE_NORMAL,
        null,
      );
      final handle = opened.value;
      if (handle == INVALID_HANDLE_VALUE) {
        final code = opened.error;
        throw DraftFileStoreException(
          code == ERROR_FILE_EXISTS ||
                  code == ERROR_ALREADY_EXISTS ||
                  code == ERROR_SHARING_VIOLATION
              ? DraftFileFailure.savePending
              : failure,
          osError: code.code,
        );
      }
      try {
        try {
          if (resume) _checkStaging(handle, bytes.length, arena);
          _transfer(handle, bytes, arena, compare: resume);
          final flushed = FlushFileBuffers(handle);
          if (!flushed.value) {
            throw DraftFileStoreException(failure, osError: flushed.error.code);
          }
        } catch (_) {
          if (resume) rethrow;
          // FILE_DISPOSITION_INFO.DeleteFile is a BOOLEAN. Mark our open
          // file for deletion on close; never clean up by reopening a path.
          SetFileInformationByHandle(
            handle,
            FileDispositionInfo,
            arena<Uint8>()..value = 1,
            sizeOf<Uint8>(),
          );
          rethrow;
        }
        _replace(handle, '$stem.draft', arena);
      } finally {
        // A successful rename is already committed; closing the handle is
        // not a commit step and cannot turn success into a reported failure.
        CloseHandle(handle);
      }
    });
  }

  static void _checkStaging(HANDLE handle, int length, Arena arena) {
    const failure = DraftFileFailure.commit;
    final info = arena<BY_HANDLE_FILE_INFORMATION>();
    final result = GetFileInformationByHandle(handle, info);
    if (!result.value) {
      throw DraftFileStoreException(failure, osError: result.error.code);
    }
    final size = (info.ref.nFileSizeHigh << 32) | info.ref.nFileSizeLow;
    if (size != length ||
        size == 0 ||
        info.ref.dwFileAttributes &
                (FILE_ATTRIBUTE_DIRECTORY | FILE_ATTRIBUTE_REPARSE_POINT) !=
            0) {
      throw const DraftFileStoreException(failure);
    }
  }

  static void _transfer(
    HANDLE handle,
    Uint8List bytes,
    Arena arena, {
    required bool compare,
  }) {
    final failure = compare ? DraftFileFailure.commit : DraftFileFailure.stage;
    final capacity = min(bytes.length, 64 * 1024);
    final buffer = arena<Uint8>(capacity);
    final chunk = buffer.asTypedList(capacity);
    final transferred = arena<Uint32>();
    for (var offset = 0; offset < bytes.length;) {
      final count = min(capacity, bytes.length - offset);
      if (!compare) chunk.setRange(0, count, bytes, offset);
      final result = compare
          ? ReadFile(handle, buffer, count, transferred, null)
          : WriteFile(handle, buffer, count, transferred, null);
      if (!result.value) {
        throw DraftFileStoreException(failure, osError: result.error.code);
      }
      final n = transferred.value;
      if (n == 0) throw DraftFileStoreException(failure);
      if (compare) {
        for (var i = 0; i < n; i++) {
          if (chunk[i] != bytes[offset + i]) {
            throw DraftFileStoreException(failure);
          }
        }
      }
      offset += n;
    }
  }

  static void _replace(HANDLE handle, String destination, Arena arena) {
    final path = destination.codeUnits;
    final nameBytes = path.length * sizeOf<Uint16>();
    final size = sizeOf<_FileRenameInfo>() + nameBytes + sizeOf<Uint16>();
    final info = arena.allocate<_FileRenameInfo>(size);
    info.ref
      ..replaceIfExists = 1
      ..rootDirectory = nullptr
      ..fileNameLength = nameBytes;
    for (var i = 0; i < path.length; i++) {
      info.ref.fileName[i] = path[i];
    }
    info.ref.fileName[path.length] = 0;
    // A same-directory rename by source handle, not copy/delete and not
    // ReplaceFileW (which has documented partial-failure states).
    final result = SetFileInformationByHandle(
      handle,
      FileRenameInfo,
      info,
      size,
    );
    if (!result.value) {
      throw DraftFileStoreException(
        DraftFileFailure.commit,
        osError: result.error.code,
      );
    }
  }

  @override
  Future<void> discardStaging(String key) async {
    const failure = DraftFileFailure.discard;
    final path = '${_stem(key, failure)}.pending';
    using((arena) {
      // DeleteFile needs DELETE access. The live writer's CREATE_NEW handle
      // denies sharing, so this cannot delete its file in any process.
      final result = DeleteFile(_nativePath(path, arena));
      if (result.value || result.error == ERROR_FILE_NOT_FOUND) return;
      throw DraftFileStoreException(
        result.error == ERROR_SHARING_VIOLATION
            ? DraftFileFailure.savePending
            : failure,
        osError: result.error.code,
      );
    });
  }

  static PCWSTR _nativePath(String path, Arena arena) =>
      PCWSTR(path.toNativeUtf16(allocator: arena));
}

// FILE_RENAME_INFO, using the classic FileRenameInfo union member and an
// inline UTF-16 name. Pointer alignment and padding follow the Windows ABI.
final class _FileRenameInfo extends Struct {
  @Uint32()
  external int replaceIfExists; // BOOLEAN at byte zero in a DWORD-sized union.

  external Pointer rootDirectory;

  @Uint32()
  external int fileNameLength;

  @Array.variable()
  external Array<Uint16> fileName;
}
