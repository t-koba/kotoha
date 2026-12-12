import 'dart:typed_data';

enum DraftFileFailure {
  unsupportedPlatform,
  location,
  lock,
  read,
  stage,
  savePending,
  commit,
  discard,
  preserve,
}

/// Deliberately excludes paths, native messages, and key or content bytes.
class DraftFileStoreException implements Exception {
  const DraftFileStoreException(this.failure, {this.osError});

  final DraftFileFailure failure;
  final int? osError;

  @override
  String toString() => 'DraftFileStoreException(${failure.name}, $osError)';
}

/// Platform boundary for opaque bytes. Committed and staging entries cannot
/// alias across namespaces. Every file operation takes a canonical key, not
/// the logical name.
abstract interface class DraftFileBackend {
  /// Stable, non-I/O key for a nonempty logical [name]. Keys are equal if and
  /// only if this backend aliases the names.
  String canonicalKey(String name);

  /// Returns null only for confirmed absence; throws for other I/O failures.
  Future<Uint8List?> readCommitted(String key);

  /// Returns false only for confirmed absence; never reads uncommitted bytes.
  Future<bool> stagingExists(String key);

  /// Reads staging only, refusing live writers with [DraftFileFailure.savePending].
  /// Null means confirmed absence, not an unreadable or unsafe entry.
  Future<Uint8List?> readStaging(String key);

  /// Exclusively creates staging, writes and flushes it, and atomically moves
  /// that very entry over the committed entry on the same volume. Ownership
  /// spans all steps, including any best-effort cleanup on a stage failure.
  /// Reports [DraftFileFailure.savePending] for existing staging, and
  /// [DraftFileFailure.stage] or [DraftFileFailure.commit] for the respective
  /// failures. In either case the previous committed entry is unchanged; a
  /// failed commit leaves the staging entry pending.
  Future<void> writeAndCommit(String key, Uint8List bytes);

  /// Compare the entire regular staging file to [expected] under exclusive
  /// ownership, flush and rename that same handle. Never clean up on failure.
  Future<void> commitStaging(String key, Uint8List expected);

  /// Compare and flush as for [commitStaging], but require committed absence
  /// and move nonempty staging to a revision-specific recovery leaf without
  /// replacement. Never delete on failure.
  Future<void> preserveStaging(String key, Uint8List expected);

  /// With [expected], require exact bytes (including empty) under exclusive
  /// ownership through deletion; absence fails. Otherwise absence is a no-op.
  /// Refuses with [DraftFileFailure.savePending] while a live writer owns the entry, even
  /// across backend instances, isolates and processes.
  Future<void> discardStaging(String key, {Uint8List? expected});
}

/// File-commit framing only: does not parse, encrypt or generate keys.
class DraftFileStore {
  DraftFileStore({required DraftFileBackend backend, required String name})
    : _backend = backend,
      _key = backend.canonicalKey(_nonEmptyName(name));

  static String _nonEmptyName(String name) {
    if (name.isEmpty) throw ArgumentError('Draft name must not be empty');
    return name;
  }

  final DraftFileBackend _backend;
  final String _key;

  /// Prefer the committed bytes. Staging alone is not a new or empty store.
  Future<Uint8List?> load() async {
    final bool pending;
    try {
      final bytes = await _backend.readCommitted(_key);
      if (bytes != null) return Uint8List.fromList(bytes);
      pending = await _backend.stagingExists(_key);
      // A save can move staging to committed between the two observations.
      final committed = await _backend.readCommitted(_key);
      if (committed != null) return Uint8List.fromList(committed);
    } catch (error) {
      throw _failure(DraftFileFailure.read, error);
    }
    if (pending) {
      throw const DraftFileStoreException(DraftFileFailure.savePending);
    }
    return null;
  }

  /// Check committed state independently when resolving a pending save.
  Future<Uint8List?> readCommitted() => _snapshot(_backend.readCommitted);

  Future<Uint8List?> inspectPending() => _snapshot(_backend.readStaging);

  Future<Uint8List?> _snapshot(Future<Uint8List?> Function(String) read) async {
    try {
      final bytes = await read(_key);
      return bytes == null ? null : Uint8List.fromList(bytes);
    } catch (error) {
      throw _failure(DraftFileFailure.read, error, allowPending: true);
    }
  }

  /// Explicitly discards abandoned staging, leaving committed bytes alone.
  /// The caller decides whether to discard; [load] never does so on its own.
  Future<void> discardPending({Uint8List? expected}) async {
    try {
      await _backend.discardStaging(
        _key,
        expected: expected == null ? null : Uint8List.fromList(expected),
      );
    } catch (error) {
      throw _failure(DraftFileFailure.discard, error, allowPending: true);
    }
  }

  Future<void> resumePending(Uint8List expected) =>
      _write(expected, _backend.commitStaging, DraftFileFailure.commit);

  Future<void> preservePending(Uint8List expected) =>
      _write(expected, _backend.preserveStaging, DraftFileFailure.preserve);

  Future<void> save(Uint8List envelope) =>
      _write(envelope, _backend.writeAndCommit, DraftFileFailure.stage);

  Future<void> _write(
    Uint8List bytes,
    Future<void> Function(String, Uint8List) operation,
    DraftFileFailure phase,
  ) async {
    if (bytes.isEmpty) {
      throw DraftFileStoreException(
        phase == DraftFileFailure.commit ? DraftFileFailure.stage : phase,
      );
    }
    try {
      await operation(_key, Uint8List.fromList(bytes));
    } catch (error) {
      throw _failure(
        phase == DraftFileFailure.stage &&
                error is DraftFileStoreException &&
                error.failure == DraftFileFailure.commit
            ? DraftFileFailure.commit
            : phase,
        error,
        allowPending: true,
      );
    }
  }

  static DraftFileStoreException _failure(
    DraftFileFailure failure,
    Object error, {
    bool allowPending = false,
  }) {
    if (error is! DraftFileStoreException) {
      return DraftFileStoreException(failure);
    }
    return DraftFileStoreException(
      allowPending && error.failure == DraftFileFailure.savePending
          ? DraftFileFailure.savePending
          : failure,
      osError: error.osError,
    );
  }
}
