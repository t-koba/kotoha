import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';

import 'draft_file_store.dart';
import 'src/posix_draft_file_backend.dart';

final class AppleDraftFileBackend extends PosixDraftFileBackend {
  AppleDraftFileBackend._(String root) : super(root, _preserve);

  static Future<AppleDraftFileBackend> open({Directory? directory}) async {
    if (!Platform.isIOS && !Platform.isMacOS) {
      throw const DraftFileStoreException(DraftFileFailure.unsupportedPlatform);
    }
    return AppleDraftFileBackend._(
      await PosixDraftFileBackend.prepare(directory),
    );
  }
}

Future<T> withAppleDraftLock<T>(
  String path,
  DraftFileFailure failure,
  Future<T> Function() operation,
) async {
  if (!Platform.isIOS && !Platform.isMacOS) {
    throw const DraftFileStoreException(DraftFileFailure.unsupportedPlatform);
  }
  return withPosixDraftLock(path, failure, operation);
}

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

final _rename = DynamicLibrary.process()
    .lookupFunction<
      Int32 Function(Pointer<Utf8>, Pointer<Utf8>, Uint32),
      int Function(Pointer<Utf8>, Pointer<Utf8>, int)
    >('renamex_np');
