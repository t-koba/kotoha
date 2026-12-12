import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart' show listEquals;
import 'package:kotoha/draft_file_store.dart';

class MemoryDraftBackend implements DraftFileBackend {
  final committed = <String, Uint8List>{};
  final retained = <(String, String), Uint8List>{};
  final pending = <String, Uint8List>{};
  bool failRead = false;
  Object? saveError;
  Object? discardError;
  Future<bool> Function(String)? onPendingCheck;

  @override
  String canonicalKey(String name) => name.toLowerCase();

  @override
  Future<Uint8List?> readCommitted(String key) async {
    if (failRead) throw StateError('synthetic private path');
    return committed[key];
  }

  @override
  Future<Uint8List?> readStaging(String key) async {
    if (failRead) throw StateError('synthetic private path');
    return pending[key];
  }

  @override
  Future<bool> stagingExists(String key) async =>
      await onPendingCheck?.call(key) ?? pending.containsKey(key);

  @override
  Future<void> writeAndCommit(String key, Uint8List bytes) async {
    if (saveError case final error?) throw error;
    if (pending.containsKey(key)) {
      throw const DraftFileStoreException(DraftFileFailure.savePending);
    }
    committed[key] = bytes;
  }

  @override
  Future<void> commitStaging(String key, Uint8List expected) async {
    if (!listEquals(pending[key], expected)) {
      throw const DraftFileStoreException(DraftFileFailure.commit);
    }
    committed[key] = pending.remove(key)!;
  }

  @override
  Future<void> preserveStaging(String key, Uint8List expected) async {
    final leaf = (key, sha256.convert(expected).toString());
    if (expected.isEmpty ||
        committed.containsKey(key) ||
        retained.containsKey(leaf) ||
        !listEquals(pending[key], expected)) {
      throw const DraftFileStoreException(DraftFileFailure.preserve);
    }
    retained[leaf] = pending.remove(key)!;
  }

  @override
  Future<void> discardStaging(String key, {Uint8List? expected}) async {
    if (discardError case final error?) throw error;
    if (expected != null && !listEquals(pending[key], expected)) {
      throw const DraftFileStoreException(DraftFileFailure.discard);
    }
    pending.remove(key);
  }
}
