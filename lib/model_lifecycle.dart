/// Model states of design §10.3, in the order of the import-and-use flow of
/// §7.2: a candidate is selected, terms are reviewed and consented, content is
/// acquired and inspected, then the model is registered, loaded and becomes
/// available. A loaded model whose terms changed while loaded waits as
/// [ModelState.releaseRequired]: still loaded but no longer job-available, so
/// only release (never load or a new consent cycle) is reachable. A released
/// model waits before deletion. A release that fails enters an uncertain
/// non-usable state that allows only a fresh release attempt until a
/// confirmed release returns the model to installed.
enum ModelState {
  candidate,
  awaitingConsent,
  acquiring,
  inspecting,
  installed,
  loading,
  available,
  releaseRequired,
  releasing,
  releaseFailed,
  pendingDeletion;

  /// Whether this state ends the lifecycle. No transition leaves a terminal
  /// state; a model in a terminal state is reported only, never changed here.
  bool get isTerminal => this == ModelState.pendingDeletion;
}

/// Classification of a refused lifecycle operation. Deliberately carries no
/// path, provider, digest, content, engine or network detail.
enum ModelLifecycleFailure { invalidTransition }

/// A refused transition. [from] and [attempted] name only a state and the
/// caller-supplied operation label, never an identity, content or external
/// identifier.
class ModelLifecycleException implements Exception {
  const ModelLifecycleException(this.failure, this.from, this.attempted);

  final ModelLifecycleFailure failure;
  final ModelState from;
  final String attempted;

  @override
  String toString() =>
      'ModelLifecycleException(${failure.name}: $attempted from ${from.name})';
}

/// Kind of asynchronous lifecycle operation tracked by a handle. Each kind
/// corresponds to one pending phase: consent presentation, acquisition,
/// inspection, load or release.
enum _ModelOperationKind { consent, acquisition, inspection, load, release }

/// Unique unforgeable completion handle for one asynchronous lifecycle
/// operation. Handles are created only by [ModelLifecycle] when an operation
/// starts and must be presented to the matching completion method. A handle is
/// valid only while it is the current pending handle of its owning lifecycle;
/// any state change (including a retry that starts the same phase again)
/// invalidates prior handles. A stale, reused or foreign-instance handle is
/// refused without changing state or load eligibility. The handle carries no
/// model identity, digest or content; its description names only the kind.
final class ModelOperationHandle {
  const ModelOperationHandle._(this._owner, this._kind);

  final Object _owner;
  final _ModelOperationKind _kind;

  @override
  String toString() => 'ModelOperationHandle(${_kind.name})';
}

/// In-memory lifecycle state machine for one model identity (design §10.3).
///
/// This reports the reported status of a user-managed model as it moves through
/// selection, consent, acquisition, inspection, registration, load, use,
/// release and pending deletion. It is a state machine only: it never reads a
/// file, invokes an engine, uses networking or persistence, wires any UI,
/// deletes bytes or cancels jobs. Format, signature, provenance and content
/// checks belong to manifest inspection and the ModelRegistry install path;
/// actual reference-safe removal belongs to ModelRegistry.remove and job
/// pinning to JobLifecycle. Deletion requires the released [ModelState.installed]
/// state. Changed-terms invalidation is immediate: from [ModelState.installed]
/// or a pending consent cycle it starts a fresh consent cycle, while from a
/// loaded phase ([ModelState.loading], [ModelState.available],
/// [ModelState.releaseRequired], [ModelState.releasing] or
/// [ModelState.releaseFailed]) it revokes load eligibility at once without
/// disturbing any pending load or release handle. A late load success after
/// invalidation lands in [ModelState.releaseRequired] (never [ModelState.available])
/// and a confirmed release returns to [ModelState.installed] still
/// ineligible. A changed-terms re-consent that is declined or fails returns an
/// already-installed model to [ModelState.installed], keeping [requestDeletion]
/// and [requestConsent] reachable; only a never-registered candidate is
/// discarded. Such a fallback keeps the registered bytes but is not loadable:
/// [beginLoad] fails closed until a full consent, acquisition and inspection
/// cycle succeeds again. No state here is a support, availability or quality
/// claim.
///
/// Asynchronous phases are guarded by [ModelOperationHandle]: starting a phase
/// returns the handle that completes it, and each completion requires and
/// consumes that exact current handle. Delayed completions from a superseded
/// attempt (for example a late acquisition callback after a failure and a new
/// consent cycle) therefore cannot be accepted by checking the state alone.
final class ModelLifecycle {
  ModelLifecycle(this.manifestDigest);

  /// Opaque identity label for the model this lifecycle tracks. It is stored
  /// only to be reported back and is not itself a verification, availability
  /// or quality claim; its format and provenance are established elsewhere.
  final String manifestDigest;

  final Object _ownerToken = Object();
  ModelState _state = ModelState.candidate;

  /// Whether content has passed inspection and is registered in the management
  /// area. This stays true across a changed-terms re-consent cycle so a decline
  /// or a failed re-acquisition/re-inspection returns the model to
  /// [ModelState.installed] (still registered, still deletable) rather than
  /// discarding it as a never-registered candidate.
  bool _registered = false;

  /// Whether current consent has passed acquisition and inspection. A consent
  /// cycle revokes this; registration alone never authorizes a load after
  /// changed terms or a failed or declined re-consent.
  bool _loadEligible = false;

  ModelOperationHandle? _pending;

  ModelState get state => _state;

  bool get isTerminal => _state.isTerminal;

  ModelOperationHandle _issue(_ModelOperationKind kind) {
    final handle = ModelOperationHandle._(_ownerToken, kind);
    _pending = handle;
    return handle;
  }

  void _require(
    ModelOperationHandle handle,
    String op,
    _ModelOperationKind kind,
  ) {
    if (!identical(_pending, handle) ||
        !identical(handle._owner, _ownerToken) ||
        handle._kind != kind) {
      throw ModelLifecycleException(
        ModelLifecycleFailure.invalidTransition,
        _state,
        op,
      );
    }
  }

  Never _refuse(String op) {
    throw ModelLifecycleException(
      ModelLifecycleFailure.invalidTransition,
      _state,
      op,
    );
  }

  /// Shared completion: the handle must be the current pending handle of this
  /// lifecycle with the expected kind, and the state must be [expected].
  /// Only a valid transition moves to [next] and clears the pending handle,
  /// so a refused completion changes neither state nor load eligibility.
  void _finish(
    ModelOperationHandle handle,
    String op,
    _ModelOperationKind kind,
    ModelState expected,
    ModelState next,
  ) {
    _require(handle, op, kind);
    if (_state != expected) {
      _refuse(op);
    }
    _state = next;
    _pending = null;
  }

  /// Present the terms and request explicit consent. Starting a cycle revokes
  /// load eligibility until acquisition and inspection succeed again. Returns
  /// the consent handle that [grantConsent] or [declineConsent] must present.
  ModelOperationHandle requestConsent() {
    if (_state != ModelState.candidate && _state != ModelState.installed) {
      _refuse('requestConsent');
    }
    _state = ModelState.awaitingConsent;
    _loadEligible = false;
    return _issue(_ModelOperationKind.consent);
  }

  /// Explicit consent was granted; acquisition or local import may begin.
  /// Consumes the current consent handle and returns the acquisition handle.
  ModelOperationHandle grantConsent(ModelOperationHandle handle) {
    _finish(
      handle,
      'grantConsent',
      _ModelOperationKind.consent,
      ModelState.awaitingConsent,
      ModelState.acquiring,
    );
    return _issue(_ModelOperationKind.acquisition);
  }

  /// Consent was declined. A never-registered candidate is discarded; an
  /// already-installed model stays installed (registered, still deletable).
  /// Consumes the current consent handle.
  void declineConsent(ModelOperationHandle handle) {
    _finish(
      handle,
      'declineConsent',
      _ModelOperationKind.consent,
      ModelState.awaitingConsent,
      _registered ? ModelState.installed : ModelState.candidate,
    );
  }

  /// Acquisition or local import completed; inspection may begin. Consumes
  /// the current acquisition handle and returns the inspection handle.
  ModelOperationHandle acquisitionSucceeded(ModelOperationHandle handle) {
    _finish(
      handle,
      'acquisitionSucceeded',
      _ModelOperationKind.acquisition,
      ModelState.acquiring,
      ModelState.inspecting,
    );
    return _issue(_ModelOperationKind.inspection);
  }

  /// Acquisition was interrupted or failed. A never-registered candidate is
  /// discarded; an already-installed model stays installed and deletable.
  /// Consumes the current acquisition handle.
  void acquisitionFailed(ModelOperationHandle handle) {
    _finish(
      handle,
      'acquisitionFailed',
      _ModelOperationKind.acquisition,
      ModelState.acquiring,
      _registered ? ModelState.installed : ModelState.candidate,
    );
  }

  /// Inspection passed; the model is registered as installed. Consumes the
  /// current inspection handle.
  void inspectionSucceeded(ModelOperationHandle handle) {
    _finish(
      handle,
      'inspectionSucceeded',
      _ModelOperationKind.inspection,
      ModelState.inspecting,
      ModelState.installed,
    );
    _registered = true;
    _loadEligible = true;
  }

  /// Inspection rejected the content. A never-registered candidate is
  /// discarded; an already-installed model stays installed and deletable.
  /// Consumes the current inspection handle.
  void inspectionFailed(ModelOperationHandle handle) {
    _finish(
      handle,
      'inspectionFailed',
      _ModelOperationKind.inspection,
      ModelState.inspecting,
      _registered ? ModelState.installed : ModelState.candidate,
    );
  }

  /// Changed terms or revocation invalidate the old eligibility immediately
  /// while preserving pending load/release completion handles for cleanup.
  /// From [ModelState.installed] or a pending consent cycle
  /// ([ModelState.awaitingConsent], [ModelState.acquiring] or
  /// [ModelState.inspecting]) it moves to [ModelState.awaitingConsent],
  /// revokes load eligibility, and supersedes any pending consent,
  /// acquisition or inspection handle with a fresh consent handle, which is
  /// returned for [grantConsent] or [declineConsent]. Completions presenting
  /// a superseded handle are refused without changing state or load
  /// eligibility. From [ModelState.loading] it keeps the loading state and
  /// the current load handle, revokes load eligibility, and returns null: a
  /// later load success lands in [ModelState.releaseRequired] (never
  /// [ModelState.available]) while a load failure returns to
  /// [ModelState.installed] still ineligible. From [ModelState.available] it
  /// moves immediately to [ModelState.releaseRequired], revokes load
  /// eligibility, and returns null. From [ModelState.releaseRequired],
  /// [ModelState.releasing] or [ModelState.releaseFailed] it keeps the state
  /// and any pending release handle, permanently clears old load eligibility,
  /// and returns null; a successful release then returns to
  /// [ModelState.installed] still ineligible, and a failed release stays
  /// retryable with no re-consent until a successful release. Refused from
  /// [ModelState.candidate] and [ModelState.pendingDeletion].
  ModelOperationHandle? termsChanged() {
    switch (_state) {
      case ModelState.installed:
      case ModelState.awaitingConsent:
      case ModelState.acquiring:
      case ModelState.inspecting:
        _state = ModelState.awaitingConsent;
        _loadEligible = false;
        return _issue(_ModelOperationKind.consent);
      case ModelState.loading:
        _loadEligible = false;
        return null;
      case ModelState.available:
        _state = ModelState.releaseRequired;
        _loadEligible = false;
        return null;
      case ModelState.releaseRequired:
      case ModelState.releasing:
      case ModelState.releaseFailed:
        _loadEligible = false;
        return null;
      case ModelState.candidate:
      case ModelState.pendingDeletion:
        _refuse('termsChanged');
    }
  }

  /// Begin loading the installed model into the runtime. A new or changed
  /// consent must pass acquisition and inspection again before a load.
  /// Rejected from [ModelState.releaseRequired]: a model invalidated while
  /// loaded must be released first. Returns the load handle that
  /// [loadSucceeded] or [loadFailed] must present.
  ModelOperationHandle beginLoad() {
    if (_state != ModelState.installed || !_loadEligible) {
      _refuse('beginLoad');
    }
    _state = ModelState.loading;
    return _issue(_ModelOperationKind.load);
  }

  /// Load succeeded. Consumes the current load handle. When load eligibility
  /// still holds the model becomes [ModelState.available] for jobs; when
  /// terms changed during loading (eligibility revoked) it becomes
  /// [ModelState.releaseRequired] instead, never [ModelState.available], so
  /// an old load cannot preserve old eligibility.
  void loadSucceeded(ModelOperationHandle handle) {
    _require(handle, 'loadSucceeded', _ModelOperationKind.load);
    if (_state != ModelState.loading) {
      _refuse('loadSucceeded');
    }
    _state = _loadEligible ? ModelState.available : ModelState.releaseRequired;
    _pending = null;
  }

  /// Load failed; the model stays installed and can be reloaded when still
  /// eligible. Consumes the current load handle; load eligibility is
  /// preserved, so a failure after invalidation stays ineligible.
  void loadFailed(ModelOperationHandle handle) {
    _finish(
      handle,
      'loadFailed',
      _ModelOperationKind.load,
      ModelState.loading,
      ModelState.installed,
    );
  }

  /// Begin releasing the loaded model so it can be reloaded or deleted.
  /// Accepted from [ModelState.available], from
  /// [ModelState.releaseRequired] after a terms invalidation, or from
  /// [ModelState.releaseFailed] to retry an uncertain release. A model in
  /// [ModelState.releaseRequired] cannot be loaded or re-consented until this
  /// release succeeds. Returns the release handle that [releaseSucceeded] or
  /// [releaseFailed] must present.
  ModelOperationHandle beginRelease() {
    if (_state != ModelState.available &&
        _state != ModelState.releaseRequired &&
        _state != ModelState.releaseFailed) {
      _refuse('beginRelease');
    }
    _state = ModelState.releasing;
    return _issue(_ModelOperationKind.release);
  }

  /// Release completed; the model is installed but not loaded. Consumes the
  /// current release handle. This is the only transition that returns a
  /// release (including a retry started from [ModelState.releaseFailed]) to
  /// [ModelState.installed]. Load eligibility is preserved: without a terms
  /// event it stays eligible, after an invalidation it stays ineligible.
  void releaseSucceeded(ModelOperationHandle handle) {
    _finish(
      handle,
      'releaseSucceeded',
      _ModelOperationKind.release,
      ModelState.releasing,
      ModelState.installed,
    );
  }

  /// Release failed; the runtime state is uncertain. The model enters the
  /// non-usable [ModelState.releaseFailed] state; load, deletion and fresh
  /// consent are unavailable until a confirming release. [termsChanged] still
  /// records invalidation without bypassing that release. Registration remains,
  /// and load eligibility stays as-is or is permanently cleared by invalidation.
  /// A fresh [beginRelease] can retry; only a confirming [releaseSucceeded]
  /// returns to [ModelState.installed]. Requires and consumes the exact current
  /// release handle; a stale, reused or foreign handle is refused without
  /// changing state. A repeated failure returns to [ModelState.releaseFailed]
  /// for another retry.
  void releaseFailed(ModelOperationHandle handle) {
    _finish(
      handle,
      'releaseFailed',
      _ModelOperationKind.release,
      ModelState.releasing,
      ModelState.releaseFailed,
    );
  }

  /// Deletion was requested for a released model. This only reports the
  /// terminal state; it removes no bytes and refuses to bypass release.
  void requestDeletion() {
    if (_state != ModelState.installed) {
      _refuse('requestDeletion');
    }
    _state = ModelState.pendingDeletion;
    _pending = null;
  }
}
