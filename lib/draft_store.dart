import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

import 'draft_envelope.dart';
import 'draft_file_store.dart';
import 'unique_json.dart';
import 'workspace.dart';

/// The backend reported success but the committed state is uncertain.
/// Neither preservation of the previous draft nor safe retry is implied.
enum DraftReadbackFailure implements Exception { missing, mismatch, unreadable }

typedef DraftSnapshot = ({TextWorkspaceDraft draft, String revision});

/// Reload and reconcile edits before trying again.
final class DraftConflict implements Exception {
  const DraftConflict();
}

String _revision(Uint8List sealed) => sha256.convert(sealed).toString();

/// Composes the envelope and file layers into a full draft save/reopen path.
/// The default constructor takes an immutable copy of the supplied key for its lifetime.
/// It never generates or persists keys. Encryption and storage are delegated to the supplied layers.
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

  /// Captures [draft] immediately. Pass null for creation, otherwise the
  /// revision from [load] or the last successful save. A different authenticated
  /// state raises [DraftConflict]. Preflight and commit are
  /// not atomic: callers must serialize operations on the same file across
  /// stores, isolates and processes, through candidate verification, commit and readback.
  Future<String> save(
    TextWorkspaceDraft draft, {
    required String? expectedRevision,
  }) async {
    final captured = utf8.encode(jsonEncode(draft.toJson()));
    final Uint8List sealed;
    Uint8List? input;
    try {
      _requireRevision(await load(), expectedRevision);
      // Keep the comparison bytes private even if the provider mutates its input.
      input = Uint8List.fromList(captured);
      sealed = envelope.seal(key: _key, plaintext: input).asUnmodifiableView();
      _decode(sealed, expected: captured);
    } finally {
      captured.fillRange(0, captured.length, 0);
      if (input != null) input.fillRange(0, input.length, 0);
    }
    await fileStore.save(sealed);
    return _readback(sealed);
  }

  /// Requires the same external serialization as [save]. Null expects no
  /// committed entry; [pendingRevision] comes from [inspectPending].
  Future<String> resumePending({
    required String pendingRevision,
    required String? expectedRevision,
  }) async {
    final staged = await _reviewed(
      expectedRevision,
      pendingRevision,
      authenticate: true,
    );
    await fileStore.resumePending(staged);
    return _readback(staged);
  }

  /// Content identity only, even for empty or invalid staging. Unlike
  /// [inspectPending], this does not establish authenticity or validity.
  Future<String?> pendingRevision() async {
    final bytes = await fileStore.inspectPending();
    return bytes == null ? null : _revision(bytes);
  }

  /// Set aside the sole nonempty staged copy without authenticating it.
  /// Serialize as for [save]; the retained bytes are not a committed draft.
  Future<void> preservePending({required String pendingRevision}) async {
    final staged = await _reviewed(null, pendingRevision, authenticate: false);
    if (staged.isEmpty) throw const DraftConflict();
    await fileStore.preservePending(staged);
  }

  /// Keep a reviewed, authenticated committed draft. Serialize as for [save].
  /// Null requires committed absence and permits only reviewed empty staging.
  Future<void> discardPending({
    required String pendingRevision,
    required String? expectedRevision,
  }) async {
    final staged = await _reviewed(
      expectedRevision,
      pendingRevision,
      authenticate: false,
    );
    if (expectedRevision == null && staged.isNotEmpty) {
      throw const DraftConflict();
    }
    await fileStore.discardPending(expected: staged);
  }

  Future<Uint8List> _reviewed(
    String? committed,
    String pending, {
    required bool authenticate,
  }) async {
    _requireRevision(_snapshot(await fileStore.readCommitted()), committed);
    final staged = await fileStore.inspectPending();
    if (staged == null) throw const DraftConflict();
    if (authenticate) _decode(staged);
    if (_revision(staged) != pending) throw const DraftConflict();
    return staged;
  }

  static void _requireRevision(DraftSnapshot? current, String? expected) {
    if (current?.revision != expected) throw const DraftConflict();
  }

  Future<String> _readback(Uint8List sealed) async {
    final Uint8List? committed;
    try {
      committed = await fileStore.load();
    } on DraftFileStoreException {
      throw DraftReadbackFailure.unreadable;
    }
    if (committed == null) throw DraftReadbackFailure.missing;
    if (!_sameBytes(sealed, committed)) throw DraftReadbackFailure.mismatch;
    return _revision(committed);
  }

  /// Returns null when nothing has been saved. Authentication, file and format
  /// failures propagate to the caller as the typed exceptions of the layers.
  Future<DraftSnapshot?> load() async => _snapshot(await fileStore.load());

  /// Authenticate staging without resolving it. Its revision identifies only
  /// the pending bytes, not the committed revision required by [save].
  Future<DraftSnapshot?> inspectPending() async =>
      _snapshot(await fileStore.inspectPending());

  DraftSnapshot? _snapshot(Uint8List? sealed) => sealed == null
      ? null
      : (draft: _decode(sealed), revision: _revision(sealed));

  TextWorkspaceDraft _decode(Uint8List sealed, {Uint8List? expected}) {
    final plaintext = envelope.open(key: _key, envelope: sealed);
    try {
      if (expected != null && !_sameBytes(expected, plaintext)) {
        throw const DraftEnvelopeException('candidate payload mismatch');
      }
      return TextWorkspaceDraft.fromJson(
        decodeUniqueJson(utf8.decode(plaintext)),
      );
    } on FormatException {
      throw const FormatException('Invalid draft payload.');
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
