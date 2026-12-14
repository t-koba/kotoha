import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:ffi/ffi.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;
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
    // Reject directories and reparse points before opening either entry. A live
    // writer's no-sharing handle denies this read even outside the profile lock.
    final stem = _stem(key, DraftFileFailure.read);
    final path = staging ? '$stem.pending' : '$stem.draft';
    if (!_regularEntry(path)) return null;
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
    return _regularEntry('${_stem(key, DraftFileFailure.read)}.pending');
  }

  static bool _regularEntry(
    String path, [
    DraftFileFailure failure = DraftFileFailure.read,
  ]) {
    return using((arena) {
      final native = _nativePath(path, arena);
      return regularEntryFromProbe(() => GetFileAttributes(native), failure);
    });
  }

  @visibleForTesting
  static bool regularEntryFromProbe(
    Win32Result<int> Function() probe,
    DraftFileFailure failure,
  ) {
    const invalidAttributes = 0xffffffff; // INVALID_FILE_ATTRIBUTES (DWORD)
    var result = probe();
    // win32 reads thread-local last error in a separate FFI call. Recheck
    // only a contradictory result, never infer absence from a zero code.
    if (result.value == invalidAttributes && result.error == ERROR_SUCCESS) {
      result = probe();
    }
    if (result.value == invalidAttributes) {
      if (result.error == ERROR_FILE_NOT_FOUND) return false;
      throw DraftFileStoreException(failure, osError: result.error.code);
    }
    if (result.value &
            (FILE_ATTRIBUTE_DIRECTORY | FILE_ATTRIBUTE_REPARSE_POINT) !=
        0) {
      throw DraftFileStoreException(failure);
    }
    return true;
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
    await Isolate.run(() => _operate(stem, bytes, phase));
  }

  @visibleForTesting
  static Win32Result<HANDLE> openWithRecheck(
    Win32Result<HANDLE> Function() open,
  ) {
    var opened = open();
    // win32 reads thread-local last error in a separate FFI call. Recheck
    // only a contradictory result (invalid handle, ERROR_SUCCESS), never
    // infer the outcome from a zero code; see regularEntryFromProbe.
    if (opened.value == INVALID_HANDLE_VALUE && opened.error == ERROR_SUCCESS) {
      opened = open();
    }
    return opened;
  }

  @visibleForTesting
  static void handleOpenFailure(
    DraftFileFailure failure,
    Uint8List? bytes,
    WIN32_ERROR code,
    Win32Result<int> Function() probe,
  ) {
    // Only an unreviewed discard can succeed without an open handle.
    if (failure == DraftFileFailure.discard && bytes == null) {
      if (code == ERROR_FILE_NOT_FOUND) return;
      if (code == ERROR_SUCCESS && !regularEntryFromProbe(probe, failure)) {
        return;
      }
    }
    throw DraftFileStoreException(
      code == ERROR_FILE_EXISTS ||
              code == ERROR_ALREADY_EXISTS ||
              code == ERROR_SHARING_VIOLATION
          ? DraftFileFailure.savePending
          : failure,
      osError: code.code,
    );
  }

  static void _operate(
    String stem,
    Uint8List? bytes,
    DraftFileFailure failure,
  ) {
    final create = failure == DraftFileFailure.stage;
    final discard = failure == DraftFileFailure.discard;
    using((arena) {
      final path = _nativePath('$stem.pending', arena);
      var access = DELETE;
      if (!create) access |= GENERIC_READ;
      if (!discard) access |= GENERIC_WRITE;
      final opened = openWithRecheck(
        () => CreateFile(
          path,
          access,
          FILE_SHARE_NONE,
          null,
          create ? CREATE_NEW : OPEN_EXISTING,
          create ? FILE_ATTRIBUTE_NORMAL : FILE_FLAG_OPEN_REPARSE_POINT,
          null,
        ),
      );
      final handle = opened.value;
      if (handle == INVALID_HANDLE_VALUE) {
        return handleOpenFailure(
          failure,
          bytes,
          opened.error,
          () => GetFileAttributes(path),
        );
      }
      try {
        if (!create) _checkStaging(handle, bytes?.length, arena, failure);
        try {
          if (bytes != null && bytes.isNotEmpty) {
            _transfer(handle, bytes, arena, failure);
          }
          if (!discard) {
            final flushed = FlushFileBuffers(handle);
            if (!flushed.value) {
              throw DraftFileStoreException(
                failure,
                osError: flushed.error.code,
              );
            }
          }
        } catch (_) {
          if (create) _deleteOnClose(handle, arena, bestEffort: true);
          rethrow;
        }
        if (discard) {
          _deleteOnClose(handle, arena);
        } else {
          final preserve = failure == DraftFileFailure.preserve;
          if (preserve && _regularEntry('$stem.draft', failure)) {
            throw DraftFileStoreException(failure);
          }
          _rename(
            handle,
            preserve
                ? '$stem.${sha256.convert(bytes!)}.recovery'
                : '$stem.draft',
            arena,
            preserve: preserve,
          );
        }
      } finally {
        final closed = CloseHandle(handle);
        // Rename already committed, but disposition requires a successful close.
        if (discard && !closed.value) {
          throw DraftFileStoreException(failure, osError: closed.error.code);
        }
      }
      if (discard && _regularEntry('$stem.pending', failure)) {
        throw DraftFileStoreException(failure);
      }
    });
  }

  static void _deleteOnClose(
    HANDLE handle,
    Arena arena, {
    bool bestEffort = false,
  }) {
    // Pass a zero-padded true flag for FILE_DISPOSITION_INFO.DeleteFile.
    final result = SetFileInformationByHandle(
      handle,
      FileDispositionInfo,
      arena<Int32>()..value = 1,
      sizeOf<Int32>(),
    );
    if (!result.value && !bestEffort) {
      throw DraftFileStoreException(
        DraftFileFailure.discard,
        osError: result.error.code,
      );
    }
  }

  static void _checkStaging(
    HANDLE handle,
    int? length,
    Arena arena,
    DraftFileFailure failure,
  ) {
    final info = arena<BY_HANDLE_FILE_INFORMATION>();
    final result = GetFileInformationByHandle(handle, info);
    if (!result.value) {
      throw DraftFileStoreException(failure, osError: result.error.code);
    }
    final size = (info.ref.nFileSizeHigh << 32) | info.ref.nFileSizeLow;
    if ((length != null && size != length) ||
        (size == 0 && failure != DraftFileFailure.discard) ||
        info.ref.nNumberOfLinks != 1 ||
        info.ref.dwFileAttributes &
                (FILE_ATTRIBUTE_DIRECTORY | FILE_ATTRIBUTE_REPARSE_POINT) !=
            0) {
      throw DraftFileStoreException(failure);
    }
  }

  static void _transfer(
    HANDLE handle,
    Uint8List bytes,
    Arena arena,
    DraftFileFailure failure,
  ) {
    final compare = failure != DraftFileFailure.stage;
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

  static void _rename(
    HANDLE handle,
    String destination,
    Arena arena, {
    required bool preserve,
  }) {
    final path = destination.codeUnits;
    final nameBytes = path.length * sizeOf<Uint16>();
    final size = sizeOf<_FileRenameInfo>() + nameBytes + sizeOf<Uint16>();
    final info = arena.allocate<_FileRenameInfo>(size);
    info.ref
      ..replaceIfExists = preserve ? 0 : 1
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
        preserve ? DraftFileFailure.preserve : DraftFileFailure.commit,
        osError: result.error.code,
      );
    }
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
