/// Explicit resource-control states. Only [active] admits jobs; [background]
/// is a caller-reported application lifecycle transition, not a platform
/// observation made here.
enum ResourceState { active, background }

/// Decisions reported by [ResourceController]. A decision is advice to the
/// caller: this module never loads or unloads bytes, cancels jobs, reads
/// sensors or files, uses timers, channels or networking, or renders widgets.
enum ResourceDecision { admit, hold, retreat, release, reloadNeeded }

/// Classification of a refused configuration or operation. Labels and budgets
/// are caller-supplied; no universal threshold is hidden in this module.
enum ResourceFailure {
  invalidConfiguration,
  invalidObservation,
  queueFull,
  budgetExceeded,
  invalidTransition,
}

/// A refused configuration or operation. [attempted] names only a field or
/// operation, and [from] names only a controller state, never a model identity,
/// path, sensor reading or other external detail.
class ResourceException implements Exception {
  const ResourceException(this.failure, this.attempted, [this.from]);

  final ResourceFailure failure;
  final String attempted;
  final ResourceState? from;

  @override
  String toString() => from == null
      ? 'ResourceException(${failure.name}: $attempted)'
      : 'ResourceException(${failure.name}: $attempted from ${from!.name})';
}

/// Caller-supplied classifications of advisory signals. [unknown] is the
/// explicit absence of an observation; no value is inferred from another.
enum AdvisoryThermal {
  unknown,
  nominal,
  light,
  moderate,
  severe,
  critical,
  emergency,
  shutdown,
}

/// Caller-supplied power classification; [normal] means power-save mode is
/// known to be off, not that the device is externally powered.
enum AdvisoryPower { unknown, normal, battery, external, lowPower }

/// Session-scoped choice for new Android translation calls when Android
/// reports Battery Saver (power-save mode). This does not change model or
/// generation settings and is not an energy-use measurement.
enum BatterySaverPolicy { allowRequestedTranslation, pauseNewTranslation }

/// Caller-supplied load classification; [unknown] means no observation.
enum AdvisoryLoad { unknown, light, moderate, saturated }

/// Caller-supplied priority classification; [unknown] means no observation.
enum AdvisoryPriority { unknown, background, normal, interactive }

/// Immutable advisory snapshot supplied by the caller. Null values and
/// [unknown] classifications mean "not observed"; nothing is fabricated for a
/// missing signal. Observed byte counts must be nonnegative. All fields are
/// advisory only.
class ResourceObservation {
  const ResourceObservation({
    this.hostMemoryBytes,
    this.acceleratorMemoryBytes,
    this.systemLowMemory,
    this.thermal = AdvisoryThermal.unknown,
    this.power = AdvisoryPower.unknown,
    this.load = AdvisoryLoad.unknown,
    this.priority = AdvisoryPriority.unknown,
  });

  /// Observed shared host memory in bytes, or null when not observed.
  final int? hostMemoryBytes;

  /// Observed shared accelerator memory in bytes, or null when not observed.
  final int? acceleratorMemoryBytes;

  /// Whether the Android OS reports system-wide low-memory pressure. Null
  /// means the platform could not provide this observation.
  final bool? systemLowMemory;

  final AdvisoryThermal thermal;
  final AdvisoryPower power;
  final AdvisoryLoad load;
  final AdvisoryPriority priority;
}

/// Required, caller-supplied deployment resource policy. Budgets are shared
/// ceilings for all jobs tracked by one controller, not per-job allowances;
/// they are not platform measurements or quality claims.
class ResourceConfig {
  ResourceConfig({
    required int hostMemoryBudgetBytes,
    required int acceleratorMemoryBudgetBytes,
    required int maxQueuedJobs,
    required Duration idleDuration,
    String thermalRetreatAt = 'critical',
    this.retreatInLowPower = false,
    this.retreatOnSaturatedLoad = true,
    this.retreatOnBackgroundPriority = true,
  }) : thermalRetreatAt = _thermalThreshold(thermalRetreatAt),
       hostMemoryBudgetBytes = _positive(
         hostMemoryBudgetBytes,
         'hostMemoryBudgetBytes',
       ),
       acceleratorMemoryBudgetBytes = _positive(
         acceleratorMemoryBudgetBytes,
         'acceleratorMemoryBudgetBytes',
       ),
       maxQueuedJobs = _positive(maxQueuedJobs, 'maxQueuedJobs'),
       idleDuration = _duration(idleDuration);

  final int hostMemoryBudgetBytes;
  final int acceleratorMemoryBudgetBytes;
  final int maxQueuedJobs;
  final Duration idleDuration;

  /// Null disables thermal-based retreat; otherwise this exact observed level
  /// and every higher level request retreat.
  final AdvisoryThermal? thermalRetreatAt;

  /// Whether deployment policy requires retreat in OS power-save mode. When
  /// true, a user's session preference cannot allow translation in Battery
  /// Saver; false leaves that choice to the session.
  final bool retreatInLowPower;

  final bool retreatOnSaturatedLoad;
  final bool retreatOnBackgroundPriority;

  static AdvisoryThermal? _thermalThreshold(String value) => switch (value) {
    'off' => null,
    'light' => AdvisoryThermal.light,
    'moderate' => AdvisoryThermal.moderate,
    'severe' => AdvisoryThermal.severe,
    'critical' => AdvisoryThermal.critical,
    'emergency' => AdvisoryThermal.emergency,
    'shutdown' => AdvisoryThermal.shutdown,
    _ => throw ResourceException(
      ResourceFailure.invalidConfiguration,
      'ResourceConfig.thermalRetreatAt',
    ),
  };

  static int _positive(int value, String field) {
    if (value <= 0) {
      throw ResourceException(
        ResourceFailure.invalidConfiguration,
        'ResourceConfig.$field',
      );
    }
    return value;
  }

  static Duration _duration(Duration value) {
    if (value <= Duration.zero) {
      throw ResourceException(
        ResourceFailure.invalidConfiguration,
        'ResourceConfig.idleDuration',
      );
    }
    return value;
  }
}

/// Opaque per-job completion handle returned by an admitted
/// [ResourceController.requestJob] and required by
/// [ResourceController.completeJob].
///
/// Handles carry no job identity, model detail or other sensitive content:
/// the only valid handle for a job is the instance returned with its
/// admission. Handles are compared by identity, so a handle from another
/// controller never matches. Constructing one outside this module is not
/// possible.
final class ResourceJobHandle {
  ResourceJobHandle._();
}

/// Admission result for [ResourceController.requestJob]: the reported
/// decision plus the completion handle when the job was admitted. [handle]
/// is non-null if and only if [decision] is [ResourceDecision.admit].
final class ResourceAdmission {
  const ResourceAdmission._(this.decision, [this.handle]);

  /// The reported decision, with the same meaning as before.
  final ResourceDecision decision;

  /// The opaque handle identifying the admitted job, or null when the job
  /// was not admitted.
  final ResourceJobHandle? handle;
}

/// Pure in-memory resource-control contract: a first step for F34, not F34
/// closure. It records a logical model reference, handle-keyed admissions, a
/// caller-reported lifecycle state and a reload-needed flag, and reports
/// decisions. A release requested while a model-requiring job is admitted is
/// deferred until the last such job completes, so no caller is told to unload
/// bytes under a live job.
///
/// This contract does not measure memory, load or unload a model, cancel jobs,
/// read sensors or advertise platform support, adopt an engine or model, or
/// make responsiveness or quality claims. [ResourceConfig] supplies budgets,
/// thresholds and idle duration; the session Battery Saver preference affects
/// only retreat for an observed low-power signal. Observations are supplied by
/// the caller, and unknown signals never cause retreat. [observe] reports
/// pressure without changing state; the caller explicitly requests lifecycle,
/// idle or pressure handling. A reload requires explicit caller acknowledgement.
class ResourceController {
  ResourceController(this.config);

  /// The required caller-supplied deployment policy, exposed unchanged.
  final ResourceConfig config;

  BatterySaverPolicy _batterySaverPolicy =
      BatterySaverPolicy.allowRequestedTranslation;

  /// Effective session policy. Deployment-enforced retreat always wins.
  BatterySaverPolicy get batterySaverPolicy => config.retreatInLowPower
      ? BatterySaverPolicy.pauseNewTranslation
      : _batterySaverPolicy;

  /// Whether deployment policy fixes the Battery Saver choice.
  bool get batterySaverPolicyLocked => config.retreatInLowPower;

  /// Set the session's Battery Saver choice unless deployment policy requires
  /// a pause. Returns false when the deployment policy is locked. This choice
  /// affects the next admission or pre-dispatch observation only.
  bool setBatterySaverPolicy(BatterySaverPolicy policy) {
    if (batterySaverPolicyLocked) return false;
    _batterySaverPolicy = policy;
    return true;
  }

  /// Whether [observation] includes the selected, observed Battery Saver
  /// reason for retreat. Callers can use this to explain a refusal; the final
  /// decision still belongs to [observe] or [requestJob].
  bool wouldRetreatForBatterySaver(ResourceObservation observation) =>
      observation.power == AdvisoryPower.lowPower &&
      batterySaverPolicy == BatterySaverPolicy.pauseNewTranslation;

  ResourceState _state = ResourceState.active;
  bool _holdsModelReference = false;
  bool _reloadNeeded = false;
  bool _releasePending = false;

  /// One entry per admitted job, keyed by its opaque completion handle.
  /// [completeJob] removes only the entry for the presented handle, in any
  /// order; model entries identify jobs that a pending release must wait for.
  final Map<ResourceJobHandle, bool> _admissions =
      Map<ResourceJobHandle, bool>.identity();

  ResourceState get state => _state;

  /// Whether this controller currently records a held model reference. It is
  /// set when a model-requiring job is admitted or a reload is acknowledged,
  /// and cleared only by a release: an immediate [enterBackground] or
  /// [observeIdle], or [completeJob] finishing the last admitted
  /// model-requiring job after a deferred release request.
  bool get holdsModelReference => _holdsModelReference;

  /// Whether the model must be reloaded by the caller before another
  /// model-requiring job is admitted.
  bool get reloadNeeded => _reloadNeeded;

  /// Whether this exact admitted model-requiring job may submit another
  /// native call. A foreign, completed or non-model handle fails closed. This
  /// is not evidence that native model bytes are loaded; a deferred release
  /// blocks continuation until a fresh job is admitted after reload
  /// acknowledgement.
  bool canContinueModelJob(ResourceJobHandle? handle) =>
      handle != null &&
      _admissions[handle] == true &&
      _state == ResourceState.active &&
      !_releasePending &&
      !_reloadNeeded;

  /// Number of admitted, not yet completed jobs, equal to the number of
  /// outstanding admission records.
  int get queuedJobs => _admissions.length;

  /// Report advisory inputs without acting on them. Known pressure returns
  /// [ResourceDecision.retreat]; unknown signals never contribute to a
  /// retreat or a release. Negative memory counts throw
  /// [ResourceFailure.invalidObservation]. This never changes state, the
  /// reference or a job.
  ResourceDecision observe(ResourceObservation observation) {
    _validateObservation(observation, 'observe');
    if (_overBudget(observation) || _hasCallerReportedPressure(observation)) {
      return ResourceDecision.retreat;
    }
    return ResourceDecision.admit;
  }

  void _validateObservation(ResourceObservation observation, String attempted) {
    if ((observation.hostMemoryBytes != null &&
            observation.hostMemoryBytes! < 0) ||
        (observation.acceleratorMemoryBytes != null &&
            observation.acceleratorMemoryBytes! < 0)) {
      throw ResourceException(
        ResourceFailure.invalidObservation,
        attempted,
        _state,
      );
    }
  }

  /// Whether an observed memory reading exceeds its shared budget. Null
  /// readings mean "not observed" and never exceed a budget.
  bool _overBudget(ResourceObservation observation) =>
      (observation.hostMemoryBytes != null &&
          observation.hostMemoryBytes! > config.hostMemoryBudgetBytes) ||
      (observation.acceleratorMemoryBytes != null &&
          observation.acceleratorMemoryBytes! >
              config.acceleratorMemoryBudgetBytes);

  /// Whether the caller supplied a known pressure signal. Unknown signals are
  /// never inferred from another field or from controller state.
  bool _hasCallerReportedPressure(ResourceObservation observation) =>
      observation.systemLowMemory == true ||
      _thermalExceedsThreshold(observation.thermal) ||
      wouldRetreatForBatterySaver(observation) ||
      (config.retreatOnSaturatedLoad &&
          observation.load == AdvisoryLoad.saturated) ||
      (config.retreatOnBackgroundPriority &&
          observation.priority == AdvisoryPriority.background);

  bool _thermalExceedsThreshold(AdvisoryThermal observed) {
    final threshold = config.thermalRetreatAt;
    return threshold != null &&
        _thermalRank(observed) >= _thermalRank(threshold);
  }

  int _thermalRank(AdvisoryThermal thermal) => switch (thermal) {
    AdvisoryThermal.unknown => -1,
    AdvisoryThermal.nominal => 0,
    AdvisoryThermal.light => 1,
    AdvisoryThermal.moderate => 2,
    AdvisoryThermal.severe => 3,
    AdvisoryThermal.critical => 4,
    AdvisoryThermal.emergency => 5,
    AdvisoryThermal.shutdown => 6,
  };

  /// Record a caller-reported transition to the background. While a
  /// model-requiring job is admitted the release is deferred and [hold] is
  /// reported; otherwise a held reference is released and a reload is marked
  /// needed. No bytes are freed here and no job is cancelled.
  ResourceDecision enterBackground() {
    _state = ResourceState.background;
    return _releaseOrReport();
  }

  /// Record a caller-reported return to the foreground. This reports a
  /// pending reload or a still-deferred release; it acknowledges nothing and
  /// loads nothing.
  ResourceDecision returnToForeground() {
    _state = ResourceState.active;
    if (_releasePending) {
      if (_hasAdmittedModelJob) return ResourceDecision.hold;
      _releaseReference();
      return ResourceDecision.reloadNeeded;
    }
    return _reloadNeeded
        ? ResourceDecision.reloadNeeded
        : ResourceDecision.admit;
  }

  /// Record an elapsed idle interval supplied by the caller; no timer is
  /// started or read here. At or beyond the configured duration a held model
  /// reference is released and a reload is marked needed, unless a
  /// model-requiring job is admitted, in which case the release is deferred.
  ResourceDecision observeIdle(Duration elapsed) {
    if (elapsed < config.idleDuration) return ResourceDecision.hold;
    return _releaseOrReport();
  }

  /// Act on a caller-reported resource-pressure event. If a model is held
  /// and no model job is active, [ResourceDecision.release] is returned so
  /// the caller can release it immediately. If model work is active, release
  /// is deferred until the last admitted model job completes; that job cannot
  /// continue to another native call after this request.
  ///
  /// This is separate from [observe], which only reports what an observation
  /// means and does not change controller state.
  ResourceDecision requestRetreat() => _pressureDecision();

  /// Request admission for one job. [requiresModel] selects whether the job
  /// needs the model reference. A full queue or a caller-observed memory
  /// reading above a shared budget is refused. Known caller-reported pressure
  /// returns [ResourceDecision.retreat] without admitting; if a model
  /// reference is held, pressure requests its release now or after admitted
  /// model jobs drain. A release decision is returned when the caller can act
  /// immediately. Unknown signals do not affect admission. While a release is
  /// pending a model-requiring job is refused with [hold], and once the
  /// reference is actually released with [reloadNeeded], so a refused job
  /// cannot extend the reference.
  ///
  /// An admitted job returns its opaque completion handle in
  /// [ResourceAdmission.handle]; any other decision returns a null handle.
  /// The caller presents that exact handle to [completeJob], in any order.
  ResourceAdmission requestJob({
    required bool requiresModel,
    ResourceObservation observation = const ResourceObservation(),
  }) {
    if (queuedJobs >= config.maxQueuedJobs) {
      throw ResourceException(ResourceFailure.queueFull, 'requestJob', _state);
    }
    _validateObservation(observation, 'requestJob');
    if (_overBudget(observation)) {
      if (requiresModel && _holdsModelReference && !_releasePending) {
        return ResourceAdmission._(_pressureDecision());
      }
      throw ResourceException(
        ResourceFailure.budgetExceeded,
        'requestJob',
        _state,
      );
    }
    if (_state == ResourceState.background) {
      return const ResourceAdmission._(ResourceDecision.hold);
    }
    if (_hasCallerReportedPressure(observation)) {
      final decision = requiresModel && _holdsModelReference
          ? _pressureDecision()
          : ResourceDecision.retreat;
      return ResourceAdmission._(decision);
    }
    if (requiresModel) {
      if (_reloadNeeded) {
        return const ResourceAdmission._(ResourceDecision.reloadNeeded);
      }
      if (_releasePending) {
        return const ResourceAdmission._(ResourceDecision.hold);
      }
    }
    final handle = ResourceJobHandle._();
    _admissions[handle] = requiresModel;
    if (requiresModel) _holdsModelReference = true;
    return ResourceAdmission._(ResourceDecision.admit, handle);
  }

  ResourceDecision _pressureDecision() {
    final release = _releaseOrReport();
    return release == ResourceDecision.release
        ? release
        : ResourceDecision.retreat;
  }

  /// Record completion of one admitted job identified by its [handle].
  /// Completions may arrive in any order. Normally only the queue depth
  /// changes. If a deferred release is pending and this completion is the
  /// last admitted model-requiring job, the reference is released, a reload
  /// is marked needed and [ResourceDecision.release] is returned so the
  /// caller can act on it.
  ///
  /// A null, foreign, already-completed or otherwise unknown handle throws
  /// [ResourceFailure.invalidTransition] without changing state.
  ResourceDecision completeJob(ResourceJobHandle? handle) {
    final requiresModel = _admissions[handle];
    if (handle == null || requiresModel == null) {
      throw ResourceException(
        ResourceFailure.invalidTransition,
        'completeJob',
        _state,
      );
    }
    _admissions.remove(handle);
    if (_releasePending && requiresModel && !_hasAdmittedModelJob) {
      return _releaseReference();
    }
    return ResourceDecision.admit;
  }

  /// Explicit acknowledgement that the caller reloaded the model after a
  /// release. This records the reference as held again; it performs no load.
  ResourceDecision acknowledgeReload() {
    if (_state == ResourceState.background || !_reloadNeeded) {
      throw ResourceException(
        ResourceFailure.invalidTransition,
        'acknowledgeReload',
        _state,
      );
    }
    _reloadNeeded = false;
    _holdsModelReference = true;
    return ResourceDecision.admit;
  }

  bool get _hasAdmittedModelJob => _admissions.values.contains(true);

  ResourceDecision _releaseOrReport() {
    if (_releasePending) return ResourceDecision.hold;
    if (!_holdsModelReference) {
      return _reloadNeeded
          ? ResourceDecision.reloadNeeded
          : ResourceDecision.hold;
    }
    if (_hasAdmittedModelJob) {
      _releasePending = true;
      return ResourceDecision.hold;
    }
    return _releaseReference();
  }

  ResourceDecision _releaseReference() {
    _holdsModelReference = false;
    _reloadNeeded = true;
    _releasePending = false;
    return ResourceDecision.release;
  }
}
