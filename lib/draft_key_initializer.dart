import 'dart:typed_data';

import 'protected_key_store.dart';

const _draftKeyLength = 32; // AES-256 key size in bytes.

/// Explicit first-use initialization. [generate] supplies cryptographically
/// secure random bytes; it is never called when loading an existing key fails.
/// The store must publish exclusively, never replacing a committed key.
Future<Uint8List> initializeDraftKey(
  ProtectedKeyStore store, {
  required Uint8List Function(int length) generate,
}) async {
  final committed = await _loadDraftKey(store);
  if (committed != null) return committed;

  final candidate = _generateDraftKey(generate);
  var retainCandidate = false;
  try {
    await store.create(candidate);
    retainCandidate = true;
    return candidate;
  } on ProtectedKeyStoreException catch (error) {
    switch (error.failure) {
      case KeyStoreFailure.alreadyExists:
      case KeyStoreFailure.creationPending:
      case KeyStoreFailure.create:
        // A peer may have committed, or this write may have succeeded despite
        // the error. Observe storage once; never retry generation or creation.
        final committed = await _loadDraftKey(store);
        if (committed != null) return committed;
      default:
        break;
    }
    rethrow;
  } finally {
    if (!retainCandidate) candidate.fillRange(0, candidate.length, 0);
  }
}

Future<Uint8List?> _loadDraftKey(ProtectedKeyStore store) async {
  final key = await store.load();
  if (key != null && key.length != _draftKeyLength) {
    throw const ProtectedKeyStoreException(KeyStoreFailure.format);
  }
  return key;
}

Uint8List _generateDraftKey(Uint8List Function(int length) generate) {
  final Uint8List key;
  try {
    key = generate(_draftKeyLength);
  } on Exception {
    throw const ProtectedKeyStoreException(KeyStoreFailure.generate);
  }
  if (key.length != _draftKeyLength) {
    key.fillRange(0, key.length, 0);
    throw const ProtectedKeyStoreException(KeyStoreFailure.generate);
  }
  return key;
}
