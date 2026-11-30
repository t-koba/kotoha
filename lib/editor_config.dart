/// Output budget for editor operations that grow text.
///
/// The unit is UTF-16 code units, matching Dart string lengths. This is
/// deployment policy rather than a document-format limit: callers pass it to the
/// operation so other configurations can choose a different budget. Deployments
/// can override the default at build time with
/// `--dart-define=KOTOHA_REPLACE_ALL_OUTPUT_LIMIT=<code units>`.
const int replaceAllOutputLimit = int.fromEnvironment(
  'KOTOHA_REPLACE_ALL_OUTPUT_LIMIT',
  defaultValue: 8 * 1024 * 1024,
);

/// Deployment policy inputs for `ResourceConfig` in `resource_controller.dart`.
///
/// These are configuration defaults chosen for a build, not measured memory
/// limits, universal thresholds, platform support, thermal or power readings,
/// or F34 acceptance evidence. The resource controller only records decisions;
/// it does not measure bytes, load a model or claim a capability. Each default
/// can be overridden at build time with the named `--dart-define` below.
/// Invalid overrides are rejected by `ResourceConfig` when it is constructed.

/// Shared host-memory ceiling in bytes, passed to `hostMemoryBudgetBytes`.
///
/// Override with
/// `--dart-define=KOTOHA_RESOURCE_HOST_MEMORY_BUDGET_BYTES=<bytes>`.
const int resourceHostMemoryBudgetBytes = int.fromEnvironment(
  'KOTOHA_RESOURCE_HOST_MEMORY_BUDGET_BYTES',
  defaultValue: 512 * 1024 * 1024,
);

/// Shared accelerator-memory ceiling in bytes, passed to
/// `acceleratorMemoryBudgetBytes`.
///
/// Override with
/// `--dart-define=KOTOHA_RESOURCE_ACCELERATOR_MEMORY_BUDGET_BYTES=<bytes>`.
const int resourceAcceleratorMemoryBudgetBytes = int.fromEnvironment(
  'KOTOHA_RESOURCE_ACCELERATOR_MEMORY_BUDGET_BYTES',
  defaultValue: 256 * 1024 * 1024,
);

/// Maximum admitted, not yet completed jobs, passed to `maxQueuedJobs`.
///
/// Override with `--dart-define=KOTOHA_RESOURCE_MAX_QUEUED_JOBS=<count>`.
const int resourceMaxQueuedJobs = int.fromEnvironment(
  'KOTOHA_RESOURCE_MAX_QUEUED_JOBS',
  defaultValue: 4,
);

/// Caller-supplied idle interval in seconds, converted to `idleDuration`.
///
/// Override with `--dart-define=KOTOHA_RESOURCE_IDLE_SECONDS=<seconds>`.
const int resourceIdleSeconds = int.fromEnvironment(
  'KOTOHA_RESOURCE_IDLE_SECONDS',
  defaultValue: 30,
);

/// Opaque quality-policy label, passed to `qualityPolicy` and reported back
/// unchanged. It is not a quality, support or availability claim.
///
/// Override with `--dart-define=KOTOHA_RESOURCE_QUALITY_POLICY=<label>`.
const String resourceQualityPolicy = String.fromEnvironment(
  'KOTOHA_RESOURCE_QUALITY_POLICY',
  defaultValue: 'balanced-v1',
);
