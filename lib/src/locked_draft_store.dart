import '../workspace.dart';
import '../workspace_draft_store.dart';
import 'draft_operations.dart';

/// The [WorkspaceDraftStore] protocol shared by every platform facade.
///
/// A subclass supplies only [runLocked]: the platform profile lock, key
/// store, file backend and envelope. Keeping the protocol here means each
/// platform owns just its locking and key material, not a second copy of the
/// operation contract.
abstract base class LockedDraftStore implements WorkspaceDraftStore {
  const LockedDraftStore();

  /// Runs [operation] under the platform profile lock and clears the key
  /// afterwards.
  ///
  /// [operation] receives null when no key exists. A missing key is
  /// initialized only for a first save, that is when [create] is true.
  /// Subclasses implement this; the protocol below is its only caller.
  Future<T> runLocked<T>(
    Future<T> Function(DraftOperations? operation) operation, {
    bool create = false,
  });

  @override
  Future<DraftSnapshot?> load() => runLocked((store) async => store?.load());

  /// Inspect staging under the profile lock without initializing a key.
  @override
  Future<DraftSnapshot?> inspectPending() =>
      runLocked((store) async => store?.inspectPending());

  /// Unauthenticated identity for review, including malformed staging.
  @override
  Future<String?> pendingRevision() =>
      runLocked((store) async => store?.pendingRevision());

  /// Whether staging exists and is zero bytes. Recovery needs this because
  /// preserve rejects empty staging while discard permits reviewed empty
  /// staging; the identity alone cannot distinguish the two.
  @override
  Future<bool> pendingIsEmpty() => runLocked(
    (store) async =>
        (await store?.fileStore.inspectPending())?.isEmpty ?? false,
  );

  /// Retain a reviewed nonempty first save, even if incomplete, without
  /// authenticating it or replacing any existing recovery file.
  @override
  Future<void> preservePending({required String pendingRevision}) =>
      runLocked((store) {
        if (store == null) throw const DraftConflict();
        return store.preservePending(pendingRevision: pendingRevision);
      });

  /// Reject only reviewed staging, keeping the authenticated committed draft.
  /// Null requires committed absence and permits only reviewed empty staging.
  @override
  Future<void> discardPending({
    required String pendingRevision,
    required String? expectedRevision,
  }) => runLocked((store) {
    if (store == null) throw const DraftConflict();
    return store.discardPending(
      pendingRevision: pendingRevision,
      expectedRevision: expectedRevision,
    );
  });

  /// Publish reviewed staging under the profile lock, without creating a key.
  @override
  Future<String> resumePending({
    required String pendingRevision,
    required String? expectedRevision,
  }) => runLocked((store) {
    if (store == null) throw const DraftConflict();
    return store.resumePending(
      pendingRevision: pendingRevision,
      expectedRevision: expectedRevision,
    );
  });

  /// Null expects absence. Only creation can initialize a missing key.
  @override
  Future<String> save(
    TextWorkspaceDraft draft, {
    required String? expectedRevision,
  }) async {
    final captured = draft.copyWith();
    return runLocked((store) {
      if (store == null) throw const DraftConflict();
      return store.save(captured, expectedRevision: expectedRevision);
    }, create: expectedRevision == null);
  }
}
