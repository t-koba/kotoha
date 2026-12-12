import 'dart:convert';
import 'dart:typed_data';

import 'draft_envelope.dart';
import 'draft_file_store.dart';
import 'workspace.dart';

/// The backend reported success but the committed state is uncertain.
/// Neither preservation of the previous draft nor safe retry is implied.
enum DraftReadbackFailure implements Exception { missing, mismatch, unreadable }

/// Composes the envelope and file layers into a full draft save/reopen path.
/// The default constructor takes an immutable copy of the supplied key for its lifetime.
/// It never generates or persists keys. It is framing/composition only: no cryptography, filesystem,
/// native or cross-platform behavior is implemented or claimed here.
class DraftStore {
  DraftStore({
    required this.fileStore,
    required this.envelope,
    required Uint8List key,
  }) : _key = Uint8List.fromList(key).asUnmodifiableView();

  /// For a scoped operation whose owner keeps the bytes unchanged until all
  /// calls finish, then clears them. No second key copy outlives that scope.
  DraftStore.borrowingKey({
    required this.fileStore,
    required this.envelope,
    required Uint8List key,
  }) : _key = key.asUnmodifiableView();

  final DraftFileStore fileStore;
  final DraftEnvelopeCodec envelope;
  final Uint8List _key;

  /// Captures [draft] immediately. Writes only if [load] confirms absence or
  /// authenticates and decodes the committed draft. Preflight and commit are
  /// not atomic: callers must serialize operations on the same file across
  /// stores, isolates and processes, through candidate verification, commit and readback.
  Future<void> save(TextWorkspaceDraft draft) async {
    final captured = utf8.encode(jsonEncode(draft.toJson()));
    final Uint8List sealed;
    Uint8List? input;
    try {
      await load();
      // Keep the comparison bytes private even if the provider mutates its input.
      input = Uint8List.fromList(captured);
      sealed = envelope.seal(key: _key, plaintext: input).asUnmodifiableView();
      _decode(sealed, expected: captured);
    } finally {
      captured.fillRange(0, captured.length, 0);
      if (input != null) input.fillRange(0, input.length, 0);
    }
    await fileStore.save(sealed);

    final Uint8List? committed;
    try {
      committed = await fileStore.load();
    } on DraftFileStoreException {
      throw DraftReadbackFailure.unreadable;
    }
    if (committed == null) throw DraftReadbackFailure.missing;
    if (!_sameBytes(sealed, committed)) throw DraftReadbackFailure.mismatch;
  }

  /// Explicitly clears an interrupted pending save so this store can be
  /// reopened or saved again. Does not load, authenticate or delete committed
  /// data; the caller decides the pending bytes are not worth recovering.
  Future<void> discardPending() => fileStore.discardPending();

  /// Returns null when nothing has been saved. Authentication, file and format
  /// failures propagate to the caller as the typed exceptions of the layers.
  Future<TextWorkspaceDraft?> load() async {
    final sealed = await fileStore.load();
    return sealed == null ? null : _decode(sealed);
  }

  TextWorkspaceDraft _decode(Uint8List sealed, {Uint8List? expected}) {
    final plaintext = envelope.open(key: _key, envelope: sealed);
    try {
      if (expected != null && !_sameBytes(expected, plaintext)) {
        throw const DraftEnvelopeException('candidate payload mismatch');
      }
      return TextWorkspaceDraft.fromJson(jsonDecode(utf8.decode(plaintext)));
    } finally {
      plaintext.fillRange(0, plaintext.length, 0);
    }
  }

  static bool _sameBytes(Uint8List a, Uint8List b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }
}
