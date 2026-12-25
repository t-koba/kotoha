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

/// Source-length budget for one on-device translation pass, in UTF-16 code
/// units. Longer card sources are split at paragraph and sentence
/// boundaries into chunks of at most this size and submitted in bounded
/// on-device batches, with the chunks translated sequentially, so an
/// ordinary paragraph fits the runtime's fixed output ceiling instead of
/// failing as too long. Code units are a heuristic budget, not a token
/// count: a chunk whose output still exceeds the runtime ceiling is halved
/// and retried by the caller. Deployment policy, not a format limit;
/// override with `--dart-define=KOTOHA_TRANSLATION_CHUNK_CODE_UNITS=<code
/// units>`.
const int translationChunkCodeUnits = int.fromEnvironment(
  'KOTOHA_TRANSLATION_CHUNK_CODE_UNITS',
  defaultValue: 300,
);

/// Automatic generation policy for an on-device translation job. These are
/// deployment settings, not model-context limits or quality claims; the native
/// runtime still checks prompt tokens and clamps output to available context.
/// Build-time overrides use `--dart-define` for these keys:
/// `KOTOHA_TRANSLATION_MAX_PROMPT_TOKENS`,
/// `KOTOHA_TRANSLATION_MINIMUM_OUTPUT_TOKENS`, and
/// `KOTOHA_TRANSLATION_OUTPUT_TOKENS_PER_PROMPT_TOKEN`.
/// Defaults preserve the 2048/128/8 evidence policy. Invalid values become
/// zero and are rejected before a job is dispatched.
int _positiveTranslationTokenSetting(String value) {
  final parsed = int.tryParse(value);
  if (parsed == null || parsed < 1 || parsed > 0x7fffffff) return 0;
  return parsed;
}

final int translationMaxPromptTokens = _positiveTranslationTokenSetting(
  const String.fromEnvironment(
    'KOTOHA_TRANSLATION_MAX_PROMPT_TOKENS',
    defaultValue: '2048',
  ),
);

final int translationMinimumOutputTokens = _positiveTranslationTokenSetting(
  const String.fromEnvironment(
    'KOTOHA_TRANSLATION_MINIMUM_OUTPUT_TOKENS',
    defaultValue: '128',
  ),
);

final int translationOutputTokensPerPromptToken =
    _positiveTranslationTokenSetting(
      const String.fromEnvironment(
        'KOTOHA_TRANSLATION_OUTPUT_TOKENS_PER_PROMPT_TOKEN',
        defaultValue: '8',
      ),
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

/// Model-file limits for Android integrity verification and package copying.
///
/// These are deployment resource policy, not format limits, device storage
/// capacity, runtime support or readiness evidence. A declared file set that
/// exceeds them cannot be verified or copied through this Android path.
/// Defaults preserve current behavior; deployments may override them at build
/// time. Empty, malformed, non-positive or unrepresentable numeric values
/// become invalid policy and fail closed.
///
/// - `--dart-define=KOTOHA_MODEL_VERIFY_MAX_FILES=<count>` (default 64)
/// - `--dart-define=KOTOHA_MODEL_VERIFY_MAX_FILE_BYTES=<bytes>` (default 2 GiB)
/// - `--dart-define=KOTOHA_MODEL_VERIFY_MAX_TOTAL_BYTES=<bytes>` (default 4 GiB)
int _modelLimit(String value) => int.tryParse(value) ?? 0;

final int modelVerificationMaxFiles = _modelLimit(
  const String.fromEnvironment(
    'KOTOHA_MODEL_VERIFY_MAX_FILES',
    defaultValue: '64',
  ),
);

final int modelVerificationMaxFileBytes = _modelLimit(
  const String.fromEnvironment(
    'KOTOHA_MODEL_VERIFY_MAX_FILE_BYTES',
    defaultValue: '2147483648',
  ),
);

final int modelVerificationMaxTotalBytes = _modelLimit(
  const String.fromEnvironment(
    'KOTOHA_MODEL_VERIFY_MAX_TOTAL_BYTES',
    defaultValue: '4294967296',
  ),
);

/// Deployment-owned Ed25519 trust for model-manifest signatures. An empty
/// list disables package review. See `design/model_terms_import.md` for the
/// JSON format. This input contains public keys only.
const String modelManifestTrustedKeysJson = String.fromEnvironment(
  'KOTOHA_MODEL_MANIFEST_TRUSTED_KEYS_JSON',
  defaultValue: '[]',
);
