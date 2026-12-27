import 'dart:async';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

import '../draft_envelope.dart';
import '../draft_file_store.dart';
import '../workspace.dart';
import '../workspace_payload.dart';

/// The backend reported success but the committed state is uncertain.
/// Neither preservation of the previous draft nor safe retry is implied.
enum DraftReadbackFailure implements Exception { missing, mismatch, unreadable }

typedef DraftSnapshot = ({TextWorkspaceDraft draft, String revision});

/// Reload and reconcile edits before trying again.
final class DraftConflict implements Exception {
  const DraftConflict();
}

String _revision(Uint8List sealed) => sha256.convert(sealed).toString();

/// Shared transaction logic for synchronous and platform-channel envelopes.
class DraftOperations {
  DraftOperations({
    required this.fileStore,
    required Uint8List key,
    required this._seal,
    required this._open,
  }) : _key = key.asUnmodifiableView();

  final DraftFileStore fileStore;
  final Uint8List _key;
  final FutureOr<Uint8List> Function({
    required Uint8List key,
    required Uint8List plaintext,
  })
  _seal;
  final FutureOr<Uint8List> Function({
    required Uint8List key,
    required Uint8List envelope,
  })
  _open;

  /// Captures [draft] immediately. Pass null for creation, otherwise the
  /// revision from [load] or the last successful save. A different authenticated
  /// state raises [DraftConflict]. Preflight and commit are
  /// not atomic: callers must serialize operations on the same file across
  /// stores, isolates and processes, through candidate verification, commit and readback.
  Future<String> save(
    TextWorkspaceDraft draft, {
    required String? expectedRevision,
  }) async {
    final captured = encodeWorkspacePayload(draft);
    final Uint8List sealed;
    Uint8List? input;
    try {
      _requireRevision(await _stored(await fileStore.load()), expectedRevision);
      // Keep the comparison bytes private even if the provider mutates its input.
      input = Uint8List.fromList(captured);
      sealed = (await _seal(key: _key, plaintext: input)).asUnmodifiableView();
      await _decode(sealed, expected: captured);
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
    _requireRevision(await _stored(await fileStore.readCommitted()), committed);
    final staged = await fileStore.inspectPending();
    if (staged == null) throw const DraftConflict();
    if (authenticate) await _decode(staged);
    if (_revision(staged) != pending) throw const DraftConflict();
    return staged;
  }

  static void _requireRevision(
    ({TextWorkspaceDraft draft, String revision, int formatVersion})? current,
    String? expected,
  ) {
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
  ///
  /// A committed payload in an older format is migrated to the current
  /// format through the same verified transaction as [save], before this
  /// returns, and the returned revision identifies the rewritten bytes.
  /// Migration therefore requires the same external serialization as
  /// [save]. It is opportunistic: if the rewrite fails, the authenticated
  /// legacy bytes stay committed and readable, the legacy revision is
  /// returned, and the next load retries. A rewrite that committed but
  /// failed readback reports uncertainty the same way [save] does, except
  /// the returned legacy revision makes the next save surface
  /// [DraftConflict] for a reload instead of overwriting blindly.
  Future<DraftSnapshot?> load() async {
    final stored = await _stored(await fileStore.load());
    if (stored == null ||
        stored.formatVersion >= TextWorkspaceDraft.currentFormatVersion) {
      return stored == null
          ? null
          : (draft: stored.draft, revision: stored.revision);
    }
    try {
      final revision = await save(
        stored.draft,
        expectedRevision: stored.revision,
      );
      return (draft: stored.draft, revision: revision);
    } catch (_) {
      return (draft: stored.draft, revision: stored.revision);
    }
  }

  /// Authenticate staging without resolving it. Its revision identifies only
  /// the pending bytes, not the committed revision required by [save].
  /// Staging is never migrated here: it is not committed data, and a later
  /// [load] after [resumePending] migrates it if it is legacy.
  Future<DraftSnapshot?> inspectPending() async {
    final stored = await _stored(await fileStore.inspectPending());
    return stored == null
        ? null
        : (draft: stored.draft, revision: stored.revision);
  }

  Future<({TextWorkspaceDraft draft, String revision, int formatVersion})?>
  _stored(Uint8List? sealed) async {
    if (sealed == null) return null;
    final decoded = await _decode(sealed);
    return (
      draft: decoded.draft,
      revision: _revision(sealed),
      formatVersion: decoded.formatVersion,
    );
  }

  Future<({TextWorkspaceDraft draft, int formatVersion})> _decode(
    Uint8List sealed, {
    Uint8List? expected,
  }) async {
    final plaintext = await _open(key: _key, envelope: sealed);
    try {
      if (expected != null && !_sameBytes(expected, plaintext)) {
        throw const DraftEnvelopeException('candidate payload mismatch');
      }
      return decodeWorkspacePayloadWithVersion(plaintext);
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
