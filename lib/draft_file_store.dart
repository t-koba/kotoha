import 'dart:async';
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
///
/// Mutating operations ([save], [resumePending], [preservePending],
/// [discardPending]) on one instance run one at a time in call order through
/// a chained-future tail, so they never overlap each other. Read paths
/// ([load], [inspectPending], [readCommitted]) stay unserialized.
/// Serialization is per instance only: excluding writers in other
/// instances/processes sharing the path remains the backend's contract
/// (live-writer savePending refusal in [DraftFileBackend] docs). A discard
/// issued during an in-flight save therefore waits for that save and then
/// applies to whatever staging exists afterwards (usually a no-op, since a
/// committed save leaves no staging behind). An unconditional discard
/// issued while a mutation is busy refuses with [DraftFileFailure.savePending]
/// when the preceding queued mutation failed, leaving any staging it retained
/// for recovery untouched; discards with an expected snapshot keep the
/// backend byte comparison, and a discard issued while idle remains the
/// explicit abandoned-staging path.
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
  Future<void> _tail = Future<void>.value();
  int _busyCount = 0;
  bool _lastMutationFailed = false;

  /// Runs [operation] after every previously queued mutating operation on
  /// this instance. The tail swallows its own errors so one failure never
  /// blocks later operations; the caller's result is returned unchanged.
  Future<T> _serialized<T>(Future<T> Function() operation) {
    _busyCount++;
    final prior = _tail;
    final result = prior.then((_) => operation(), onError: (_) => operation());
    // Record outcome and release the busy count in chain order, before any
    // queued successor (or caller continuation registered later) can run.
    _tail = result.then<void>(
      (_) {
        _lastMutationFailed = false;
        _busyCount--;
      },
      onError: (_) {
        _lastMutationFailed = true;
        _busyCount--;
      },
    );
    return result;
  }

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
  Future<void> discardPending({Uint8List? expected}) {
    // Copy eagerly at call time so later caller-buffer mutation cannot leak
    // into the queued operation.
    final Uint8List? snapshot = expected == null
        ? null
        : Uint8List.fromList(expected);
    // An unconditional discard queued behind a busy mutation must not delete
    // staging that mutation retained after failing (see class doc).
    final queuedBehindBusy = snapshot == null && _busyCount > 0;
    return _serialized(() async {
      if (queuedBehindBusy && _lastMutationFailed) {
        throw const DraftFileStoreException(DraftFileFailure.savePending);
      }
      try {
        await _backend.discardStaging(_key, expected: snapshot);
      } catch (error) {
        throw _failure(DraftFileFailure.discard, error, allowPending: true);
      }
    });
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
  ) {
    if (bytes.isEmpty) {
      // Fail fast without touching the chain, preserving the previous
      // immediate rejection mapping.
      return Future<void>.error(
        DraftFileStoreException(
          phase == DraftFileFailure.commit ? DraftFileFailure.stage : phase,
        ),
      );
    }
    // Copy eagerly at call time so later caller-buffer mutation cannot leak
    // into the queued operation.
    final snapshot = Uint8List.fromList(bytes);
    return _serialized(() async {
      try {
        await operation(_key, snapshot);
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
    });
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
