import 'dart:convert';
import 'dart:typed_data';

import 'draft_envelope.dart';
import 'draft_file_store.dart';
import 'workspace.dart';

/// Composes the envelope and file layers into a full draft save/reopen path.
/// The store takes an immutable copy of the supplied key for its lifetime.
/// It never generates or persists keys. It is framing/composition only: no cryptography, filesystem,
/// native or cross-platform behavior is implemented or claimed here.
class DraftStore {
  DraftStore({
    required this.fileStore,
    required this.envelope,
    required Uint8List key,
  }) : key = Uint8List.fromList(key).asUnmodifiableView();

  final DraftFileStore fileStore;
  final DraftEnvelopeCodec envelope;
  final Uint8List key;

  /// Captures [draft] immediately. Writes only if [load] confirms absence or
  /// authenticates and decodes the committed draft. Preflight and commit are
  /// not atomic: callers must serialize operations on the same file across
  /// stores, isolates and processes, including the entire save.
  Future<void> save(TextWorkspaceDraft draft) async {
    final plaintext = Uint8List.fromList(
      utf8.encode(jsonEncode(draft.toJson())),
    );
    await load();
    final sealed = envelope.seal(key: key, plaintext: plaintext);
    await fileStore.save(sealed);
  }

  /// Explicitly clears an interrupted pending save so this store can be
  /// reopened or saved again. Does not load, authenticate or delete committed
  /// data; the caller decides the pending bytes are not worth recovering.
  Future<void> discardPending() => fileStore.discardPending();

  /// Returns null when nothing has been saved. Authentication, file and format
  /// failures propagate to the caller as the typed exceptions of the layers.
  Future<TextWorkspaceDraft?> load() async {
    final sealed = await fileStore.load();
    if (sealed == null) return null;
    final plaintext = envelope.open(key: key, envelope: sealed);
    return TextWorkspaceDraft.fromJson(jsonDecode(utf8.decode(plaintext)));
  }
}
