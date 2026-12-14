import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';

import 'draft_file_store.dart';
import 'src/posix_draft_file_backend.dart';

final class AndroidDraftFileBackend extends PosixDraftFileBackend {
  AndroidDraftFileBackend._(String root) : super(root, _preserve);

  static Future<AndroidDraftFileBackend> open({Directory? directory}) async {
    if (!Platform.isAndroid) {
      throw const DraftFileStoreException(DraftFileFailure.unsupportedPlatform);
    }
    return AndroidDraftFileBackend._(
      await PosixDraftFileBackend.prepare(directory),
    );
  }
}

Future<T> withAndroidDraftLock<T>(
  String path,
  DraftFileFailure failure,
  Future<T> Function() operation,
) async {
  if (!Platform.isAndroid) {
    throw const DraftFileStoreException(DraftFileFailure.unsupportedPlatform);
  }
  return withPosixDraftLock(path, failure, operation);
}

// Bionic does not consistently export a renameat2 wrapper. Call the Linux
// syscall via libc; never substitute a check followed by a replacing rename.
void _preserve(String pending, String recovery) {
  const atFdcwd = -100;
  const renameNoReplace = 1;
  final renameat2 = switch (Abi.current()) {
    Abi.androidArm => 382,
    Abi.androidArm64 => 276,
    Abi.androidIA32 => 353,
    Abi.androidX64 => 316,
    _ => throw const DraftFileStoreException(DraftFileFailure.preserve),
  };
  using((arena) {
    if (_syscall(
          renameat2,
          atFdcwd,
          pending.toNativeUtf8(allocator: arena),
          atFdcwd,
          recovery.toNativeUtf8(allocator: arena),
          renameNoReplace,
        ) !=
        0) {
      throw const DraftFileStoreException(DraftFileFailure.preserve);
    }
  });
}

final _syscall = DynamicLibrary.open('libc.so')
    .lookupFunction<
      Long Function(
        Long,
        VarArgs<(Long, Pointer<Utf8>, Long, Pointer<Utf8>, Long)>,
      ),
      int Function(int, int, Pointer<Utf8>, int, Pointer<Utf8>, int)
    >('syscall');
