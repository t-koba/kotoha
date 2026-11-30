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
enum AdvisoryThermal { unknown, nominal, warm, critical }

/// Caller-supplied power classification; [unknown] means no observation.
enum AdvisoryPower { unknown, battery, external, lowPower }

/// Caller-supplied load classification; [unknown] means no observation.
enum AdvisoryLoad { unknown, light, moderate, saturated }

/// Caller-supplied priority classification; [unknown] means no observation.
enum AdvisoryPriority { unknown, background, normal, interactive }

/// Immutable advisory snapshot supplied by the caller. Nullable byte counts
/// and [unknown] classifications mean "not observed"; nothing is fabricated
/// for a missing signal. All fields are advisory only.
class ResourceObservation {
  const ResourceObservation({
    this.hostMemoryBytes,
    this.acceleratorMemoryBytes,
    this.thermal = AdvisoryThermal.unknown,
    this.power = AdvisoryPower.unknown,
    this.load = AdvisoryLoad.unknown,
    this.priority = AdvisoryPriority.unknown,
  });

  /// Observed shared host memory in bytes, or null when not observed.
  final int? hostMemoryBytes;

  /// Observed shared accelerator memory in bytes, or null when not observed.
  final int? acceleratorMemoryBytes;

  final AdvisoryThermal thermal;
  final AdvisoryPower power;
  final AdvisoryLoad load;
  final AdvisoryPriority priority;
}

/// Required, caller-supplied resource policy. Budgets are shared ceilings for
/// all jobs tracked by one controller, not per-job allowances. The quality
/// policy is an opaque caller label reported back unchanged; it is not a
/// quality, support or availability claim.
class ResourceConfig {
  ResourceConfig({
    required int hostMemoryBudgetBytes,
    required int acceleratorMemoryBudgetBytes,
    required int maxQueuedJobs,
    required Duration idleDuration,
    required String qualityPolicy,
  }) : hostMemoryBudgetBytes = _positive(
         hostMemoryBudgetBytes,
         'hostMemoryBudgetBytes',
       ),
       acceleratorMemoryBudgetBytes = _positive(
         acceleratorMemoryBudgetBytes,
         'acceleratorMemoryBudgetBytes',
       ),
       maxQueuedJobs = _positive(maxQueuedJobs, 'maxQueuedJobs'),
       idleDuration = _duration(idleDuration),
       qualityPolicy = _label(qualityPolicy);

  final int hostMemoryBudgetBytes;
  final int acceleratorMemoryBudgetBytes;
  final int maxQueuedJobs;
  final Duration idleDuration;
  final String qualityPolicy;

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

  static String _label(String value) {
    if (value.trim().isEmpty) {
      throw ResourceException(
        ResourceFailure.invalidConfiguration,
        'ResourceConfig.qualityPolicy',
      );
    }
    return value;
  }
}

/// Pure in-memory resource-control contract: a first step for F34, not F34
/// closure. It records a logical model reference, a queue depth, a caller-
/// reported lifecycle state and a reload-needed flag, and reports decisions.
///
/// This is a contract only. It does not measure memory before or after a
/// release, load or unload a model, cancel jobs, read/advertise platform
/// support or thermal/power sensors, adopt an engine or model, or make any
/// responsiveness or quality claim. Every threshold and the idle duration come
/// from [ResourceConfig]; advisory signals come from the caller in
/// [ResourceObservation]. Unknown signals never cause a release here: only an
/// explicit background transition or an observed idle interval at or beyond
/// the configured duration does. A reload always requires explicit
/// acknowledgement from the caller.
class ResourceController {
  ResourceController(this.config);

  /// The required caller-supplied policy, exposed unchanged.
  final ResourceConfig config;

  ResourceState _state = ResourceState.active;
  bool _holdsModelReference = false;
  bool _reloadNeeded = false;
  int _queuedJobs = 0;

  ResourceState get state => _state;

  /// Whether this controller currently records a held model reference. It is
  /// set when a model-requiring job is admitted or a reload is acknowledged,
  /// and cleared only by [enterBackground] or [observeIdle].
  bool get holdsModelReference => _holdsModelReference;

  /// Whether the model must be reloaded by the caller before another
  /// model-requiring job is admitted.
  bool get reloadNeeded => _reloadNeeded;

  /// Number of admitted, not yet completed jobs.
  int get queuedJobs => _queuedJobs;

  /// The caller-selected quality policy label, reported verbatim.
  String get qualityPolicy => config.qualityPolicy;

  /// Report advisory inputs without acting on them. Known pressure returns
  /// [ResourceDecision.retreat]; unknown signals never contribute to a
  /// retreat or a release. This never changes state, the reference or a job.
  ResourceDecision observe(ResourceObservation observation) {
    final hostOverBudget =
        observation.hostMemoryBytes != null &&
        observation.hostMemoryBytes! > config.hostMemoryBudgetBytes;
    final acceleratorOverBudget =
        observation.acceleratorMemoryBytes != null &&
        observation.acceleratorMemoryBytes! >
            config.acceleratorMemoryBudgetBytes;
    if (hostOverBudget ||
        acceleratorOverBudget ||
        _hasCallerReportedPressure(observation)) {
      return ResourceDecision.retreat;
    }
    return ResourceDecision.admit;
  }

  /// Whether the caller supplied a known pressure signal. Unknown signals are
  /// never inferred from another field or from controller state.
  bool _hasCallerReportedPressure(ResourceObservation observation) =>
      observation.thermal == AdvisoryThermal.critical ||
      observation.power == AdvisoryPower.lowPower ||
      observation.load == AdvisoryLoad.saturated ||
      observation.priority == AdvisoryPriority.background;

  /// Record a caller-reported transition to the background. A held model
  /// reference is released and a reload is marked needed. No bytes are freed
  /// here and no job is cancelled.
  ResourceDecision enterBackground() {
    _state = ResourceState.background;
    return _releaseOrReport();
  }

  /// Record a caller-reported return to the foreground. This reports a pending
  /// reload; it does not acknowledge one or load anything.
  ResourceDecision returnToForeground() {
    _state = ResourceState.active;
    return _reloadNeeded
        ? ResourceDecision.reloadNeeded
        : ResourceDecision.admit;
  }

  /// Record an elapsed idle interval supplied by the caller; no timer is
  /// started or read here. At or beyond the configured duration a held model
  /// reference is released and a reload is marked needed.
  ResourceDecision observeIdle(Duration elapsed) {
    if (elapsed < config.idleDuration) return ResourceDecision.hold;
    return _releaseOrReport();
  }

  /// Request admission for one job. [requiresModel] selects whether the job
  /// needs the model reference. A full queue or a caller-observed memory
  /// reading above a shared budget is refused without changing state. Known
  /// caller-reported pressure returns [ResourceDecision.retreat] without
  /// admitting; unknown signals do not affect admission.
  ResourceDecision requestJob({
    required bool requiresModel,
    ResourceObservation observation = const ResourceObservation(),
  }) {
    if (_queuedJobs >= config.maxQueuedJobs) {
      throw ResourceException(ResourceFailure.queueFull, 'requestJob', _state);
    }
    final hostOverBudget =
        observation.hostMemoryBytes != null &&
        observation.hostMemoryBytes! > config.hostMemoryBudgetBytes;
    final acceleratorOverBudget =
        observation.acceleratorMemoryBytes != null &&
        observation.acceleratorMemoryBytes! >
            config.acceleratorMemoryBudgetBytes;
    if (hostOverBudget || acceleratorOverBudget) {
      throw ResourceException(
        ResourceFailure.budgetExceeded,
        'requestJob',
        _state,
      );
    }
    if (_state == ResourceState.background) return ResourceDecision.hold;
    if (_hasCallerReportedPressure(observation)) {
      return ResourceDecision.retreat;
    }
    if (requiresModel && _reloadNeeded) return ResourceDecision.reloadNeeded;
    _queuedJobs += 1;
    if (requiresModel) _holdsModelReference = true;
    return ResourceDecision.admit;
  }

  /// Record completion of one admitted job. Only the queue depth changes;
  /// model release remains an explicit background or idle decision.
  ResourceDecision completeJob() {
    if (_queuedJobs == 0) {
      throw ResourceException(
        ResourceFailure.invalidTransition,
        'completeJob',
        _state,
      );
    }
    _queuedJobs -= 1;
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

  ResourceDecision _releaseOrReport() {
    if (_holdsModelReference) {
      _holdsModelReference = false;
      _reloadNeeded = true;
      return ResourceDecision.release;
    }
    return _reloadNeeded
        ? ResourceDecision.reloadNeeded
        : ResourceDecision.hold;
  }
}
