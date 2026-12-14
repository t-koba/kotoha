import 'dart:io';
import 'dart:typed_data';

import 'apple_draft_aead.dart';
import 'apple_draft_file_backend.dart';
import 'apple_protected_key_store.dart';
import 'draft_envelope.dart';
import 'draft_file_store.dart';
import 'draft_store.dart';
import 'src/posix_draft_store.dart';

final class AppleDraftStore extends PosixDraftStore {
  const AppleDraftStore({super.directory})
    : super(
        supported: _supported,
        backend: AppleDraftFileBackend.open,
        keys: openAppleProtectedKeyStore,
        generate: appleRandomBytes,
        borrow: _borrow,
      );

  static bool _supported() => Platform.isMacOS || Platform.isIOS;

  static DraftStore _borrow(DraftFileStore file, Uint8List key) {
    const cipher = AppleDraftAead();
    return DraftStore.borrowingKey(
      fileStore: file,
      envelope: const DraftEnvelopeCodec(aead: cipher, nonce: cipher),
      key: key,
    );
  }
}
