import 'dart:io';

import 'package:kotoha/apple_draft_file_backend.dart';

import 'posix_draft_files.dart';

void main() {
  checkPosixDraftFiles(
    'Apple',
    Platform.isIOS || Platform.isMacOS,
    AppleDraftFileBackend.open,
    withAppleDraftLock,
  );
}
