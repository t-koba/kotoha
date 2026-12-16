import 'draft_store.dart';
import 'workspace.dart';

/// Encrypted workspace persistence boundary for the text workspace.
///
/// Keep a platform facade, not a live key. Each operation runs under the
/// profile lock and clears its key afterwards.
/// Only the first explicit save may initialize a missing key.
abstract interface class WorkspaceDraftStore {
  Future<DraftSnapshot?> load();
  Future<DraftSnapshot?> inspectPending();
  Future<String?> pendingRevision();
  Future<bool> pendingIsEmpty();
  Future<String> save(
    TextWorkspaceDraft draft, {
    required String? expectedRevision,
  });
  Future<String> resumePending({
    required String pendingRevision,
    required String? expectedRevision,
  });
  Future<void> discardPending({
    required String pendingRevision,
    required String? expectedRevision,
  });
  Future<void> preservePending({required String pendingRevision});
}
