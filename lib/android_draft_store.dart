import 'dart:io';
import 'dart:typed_data';

import 'android_draft_aead.dart';
import 'android_draft_file_backend.dart';
import 'android_protected_key_store.dart';
import 'draft_file_store.dart';
import 'src/draft_frame.dart';
import 'src/draft_operations.dart';
import 'src/posix_draft_store.dart';

final class AndroidDraftStore extends PosixDraftStore {
  const AndroidDraftStore({super.directory})
    : super(
        supported: _supported,
        backend: AndroidDraftFileBackend.open,
        keys: openAndroidProtectedKeyStore,
        generate: androidRandomBytes,
        borrow: _borrow,
      );

  static bool _supported() => Platform.isAndroid;

  static DraftOperations _borrow(DraftFileStore file, Uint8List key) =>
      DraftOperations(fileStore: file, key: key, seal: _seal, open: _open);

  static const _cipher = AndroidDraftAead();

  static Future<Uint8List> _seal({
    required Uint8List key,
    required Uint8List plaintext,
  }) async {
    final header = DraftFrame.header(key, _cipher.nonceLength, _cipher);
    final ciphertextWithTag = await _cipher.seal(
      key: key,
      nonce: Uint8List.sublistView(header, header.length - _cipher.nonceLength),
      associatedData: header,
      plaintext: plaintext,
    );
    return DraftFrame.finish(
      header,
      ciphertextWithTag,
      plaintext.length + _cipher.tagLength,
    );
  }

  static Future<Uint8List> _open({
    required Uint8List key,
    required Uint8List envelope,
  }) async {
    final headerLength = DraftFrame.validate(
      key,
      envelope,
      _cipher.nonceLength,
      _cipher.tagLength,
    );
    final plaintext = await _cipher.open(
      key: key,
      nonce: Uint8List.sublistView(
        envelope,
        headerLength - _cipher.nonceLength,
        headerLength,
      ),
      associatedData: Uint8List.sublistView(envelope, 0, headerLength),
      ciphertextWithTag: Uint8List.sublistView(envelope, headerLength),
    );
    return DraftFrame.authenticated(plaintext);
  }
}
