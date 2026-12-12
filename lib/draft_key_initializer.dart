import 'dart:typed_data';

import 'draft_file_store.dart';
import 'protected_key_store.dart';

const _draftKeyLength = 32; // AES-256 key size in bytes.

/// Returns an owned key or null only for an empty pair. Never generates a key.
Future<Uint8List?> loadDraftKey(
  ProtectedKeyStore store,
  DraftFileStore draft,
) async {
  final committed = await _loadDraftKey(store);
  if (committed != null) return committed;

  if (await draft.load() != null) {
    throw const ProtectedKeyStoreException(KeyStoreFailure.draftExists);
  }

  return null;
}

/// Explicit first-use initialization. [generate] supplies cryptographically
/// secure random bytes; it is never called when loading an existing key fails.
/// Only absence of both key and paired [draft] permits generation. Callers
/// must serialize this check and publication with draft writes and restores,
/// and authenticate any existing draft before treating the pair as usable.
/// The store must publish exclusively, never replacing a committed key.
/// [generate] transfers ownership. A successful create must round-trip the
/// original bytes through protected storage before the key can be used.
Future<Uint8List> initializeDraftKey(
  ProtectedKeyStore store, {
  required DraftFileStore draft,
  required Uint8List Function(int length) generate,
}) async {
  final committed = await loadDraftKey(store, draft);
  if (committed != null) return committed;

  final candidate = _generateDraftKey(generate);
  // Keep the comparison target private even if create mutates its input.
  final expected = Uint8List.fromList(candidate);
  Uint8List? loaded;
  try {
    ProtectedKeyStoreException? uncertain;
    try {
      await store.create(candidate);
    } on ProtectedKeyStoreException catch (error) {
      switch (error.failure) {
        case KeyStoreFailure.alreadyExists:
        case KeyStoreFailure.creationPending:
        case KeyStoreFailure.create:
          // A peer's committed key may legitimately differ from ours.
          uncertain = error;
        default:
          rethrow;
      }
    }

    loaded = await _loadDraftKey(store);
    if (loaded == null) {
      throw uncertain ??
          const ProtectedKeyStoreException(KeyStoreFailure.create);
    }
    if (uncertain == null) {
      var difference = 0;
      for (var i = 0; i < _draftKeyLength; i++) {
        difference |= expected[i] ^ loaded[i];
      }
      if (difference != 0) {
        throw const ProtectedKeyStoreException(KeyStoreFailure.create);
      }
    }
    return Uint8List.fromList(loaded);
  } finally {
    _wipe(candidate);
    _wipe(expected);
    if (loaded != null) _wipe(loaded);
  }
}

void _wipe(Uint8List bytes) {
  try {
    bytes.fillRange(0, bytes.length, 0);
  } on UnsupportedError {
    // A read-only view cannot be cleared. Preserve the operation's result.
  }
}

Future<Uint8List?> _loadDraftKey(ProtectedKeyStore store) async {
  final key = await store.load();
  if (key != null && key.length != _draftKeyLength) {
    _wipe(key);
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
    _wipe(key);
    throw const ProtectedKeyStoreException(KeyStoreFailure.generate);
  }
  return key;
}
