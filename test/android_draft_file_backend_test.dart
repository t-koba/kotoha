import 'dart:io';

import 'package:kotoha/android_draft_file_backend.dart';

import 'posix_draft_files.dart';

void main() {
  checkPosixDraftFiles(
    'Android',
    Platform.isAndroid,
    AndroidDraftFileBackend.open,
    withAndroidDraftLock,
  );
}
