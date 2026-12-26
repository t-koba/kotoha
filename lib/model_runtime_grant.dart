import 'consent_store.dart';
import 'execution_plan.dart';
import 'model_capabilities.dart';
import 'model_registry.dart';
import 'model_terms_import.dart';
import 'model_use_gate.dart';

/// Failures while establishing or using one volatile model-use grant.
enum ModelRuntimeGrantFailure {
  /// Consent, installed identity or declared eligibility did not pass.
  notAuthorized,

  /// The exact consent receipt was no longer current.
  consentChanged,

  /// The installed binding could not be pinned for this job.
  registryChanged,

  /// A grant was already transferred to one job.
  alreadyClaimed,

  /// The job owns this grant's lease and only terminal cleanup can release it.
  jobOwned,

  /// The grant was released before it was transferred to a job.
  released,
}

/// Safe runtime-grant refusal; it carries only a fixed category and optional
/// declaration-level gate reasons, never content, paths or external IDs.
final class ModelRuntimeGrantException implements Exception {
  const ModelRuntimeGrantException(this.failure, {this.decision});

  final ModelRuntimeGrantFailure failure;
  final ModelUseGateDecision? decision;

  @override
  String toString() => 'ModelRuntimeGrantException(${failure.name})';
}

/// One volatile, job-scoped capability to use the exact reviewed model binding.
///
/// This can be minted only by [authorizeModelRuntimeUse], after the current
/// consent, installed identity and declaration-level request all pass. It
/// retains a live consent binding and one registry lease; native consumers
/// must require [requireCurrent] before opening model bytes and keep this grant
/// until engine teardown. It stores no text and performs no file, network,
/// engine or persistence operation. Its existence proves neither runtime
/// support, model rights nor output quality.
final class ModelRuntimeGrant {
  ModelRuntimeGrant._({
    required this._registry,
    required this._lease,
    required this._consent,
    required this._installed,
    required this.purpose,
    required this.capabilityId,
    required this.partyId,
    required this.request,
  });

  final ModelRegistry _registry;
  final ModelLease _lease;
  final ConsentGrantBinding _consent;
  final InstalledModel _installed;
  bool _claimed = false;
  bool _released = false;

  final ConsentPurpose purpose;
  final String capabilityId;
  final String partyId;

  /// A copy of the request checked by [evaluateModelUse]. It contains route
  /// metadata and budgets only, never the user's text.
  final PlanRequest request;

  String get manifestDigest => _installed.manifestDigest;
  String get termsDigest => _installed.termsDigest;
  String get modelId => _installed.modelId;
  ModelPackageProvenance get provenance => _installed.provenance;
  String? get signatureSha256 => _installed.signatureSha256;
  DeclaredModelCapabilities get declaredCapabilities =>
      _installed.declaredCapabilities;
  List<DeclaredModelFile> get declaredFiles => _installed.declaredFiles;

  /// Whether this grant still owns its model lease.
  bool get isOpen => !_released;

  /// Whether the grant still owns its model lease and its exact consent is live.
  bool get isCurrent =>
      isOpen && !_registry.releaseFailed && _consent.isCurrent;

  /// Refuses access after release or consent withdrawal/replacement.
  void requireCurrent() {
    if (_released) {
      throw const ModelRuntimeGrantException(ModelRuntimeGrantFailure.released);
    }
    if (_registry.releaseFailed) {
      throw const ModelRuntimeGrantException(
        ModelRuntimeGrantFailure.registryChanged,
      );
    }
    if (!_consent.isCurrent) {
      throw const ModelRuntimeGrantException(
        ModelRuntimeGrantFailure.consentChanged,
      );
    }
  }

  /// Transfers this grant's lease to exactly one job lifecycle.
  ///
  /// The returned handle is the only way to release a claimed grant. The
  /// original caller may still inspect and validate this grant, but cannot
  /// share it with another job or release the job's pin.
  ModelRuntimeJobLease claimForJob() {
    if (_released) {
      throw const ModelRuntimeGrantException(ModelRuntimeGrantFailure.released);
    }
    if (_claimed) {
      throw const ModelRuntimeGrantException(
        ModelRuntimeGrantFailure.alreadyClaimed,
      );
    }
    _claimed = true;
    return ModelRuntimeJobLease._(this);
  }

  /// Releases an unused grant. After a job claims it, only that job's terminal
  /// cleanup can release the registry lease. Cleanup after job release is safe.
  void release() {
    if (_released) return;
    if (_claimed) {
      throw const ModelRuntimeGrantException(ModelRuntimeGrantFailure.jobOwned);
    }
    _releaseLease();
  }

  void _releaseFromJob() => _releaseLease();

  void _releaseLease() {
    if (_released) return;
    _registry.release(_lease);
    _released = true;
  }
}

/// The exclusive lease handle retained privately by one [JobLifecycle].
final class ModelRuntimeJobLease {
  ModelRuntimeJobLease._(this._grant);

  final ModelRuntimeGrant _grant;

  bool get isOpen => _grant.isOpen;

  void requireCurrent() => _grant.requireCurrent();

  void retainFailedRelease() =>
      _grant._registry.retainFailedRelease(_grant._lease);

  void release() => _grant._releaseFromJob();
}

/// Establishes one job-scoped runtime grant after the complete declaration
/// gate succeeds and pins that exact installed model before returning.
///
/// Pass the returned grant to one [JobLifecycle]; its private lease handle
/// remains held through engine teardown. An unused grant can be released. A
/// refused decision creates no lease; registry changes during pinning fail
/// closed. [partyId] is the receiving local consumer, not a user identity.
ModelRuntimeGrant authorizeModelRuntimeUse({
  required ConsentStore consents,
  required ModelRegistry registry,
  required EphemeralModelAuthorization authorization,
  required ConsentPurpose purpose,
  required String capabilityId,
  required String partyId,
  required PlanRequest request,
  required DateTime now,
}) {
  final boundRequest = _snapshotRequest(request);
  final decision = evaluateModelUse(
    consents: consents,
    registry: registry,
    authorization: authorization,
    purpose: purpose,
    capabilityId: capabilityId,
    partyId: partyId,
    request: boundRequest,
    now: now,
  );
  if (!decision.eligible) {
    throw ModelRuntimeGrantException(
      ModelRuntimeGrantFailure.notAuthorized,
      decision: decision,
    );
  }

  final consent = consents.activeBindingFor(
    authorization.manifestDigest,
    authorization.termsDigest,
    purpose,
    capabilityId,
    authorization.modelId,
    partyId,
  );
  if (consent == null ||
      !consent.isCurrent ||
      !consent.receipt.isGrantedBy(now)) {
    throw ModelRuntimeGrantException(
      ModelRuntimeGrantFailure.consentChanged,
      decision: decision,
    );
  }

  final installed = registry.lookup(authorization.manifestDigest);
  if (installed == null) {
    throw ModelRuntimeGrantException(
      ModelRuntimeGrantFailure.registryChanged,
      decision: decision,
    );
  }

  late final ModelLease lease;
  try {
    lease = registry.pin(installed.manifestDigest);
  } on ModelRegistryException {
    throw ModelRuntimeGrantException(
      ModelRuntimeGrantFailure.registryChanged,
      decision: decision,
    );
  }
  if (!consent.isCurrent) {
    registry.release(lease);
    throw ModelRuntimeGrantException(
      ModelRuntimeGrantFailure.consentChanged,
      decision: decision,
    );
  }

  return ModelRuntimeGrant._(
    registry: registry,
    lease: lease,
    consent: consent,
    installed: installed,
    purpose: purpose,
    capabilityId: capabilityId,
    partyId: partyId,
    request: boundRequest,
  );
}

PlanRequest _snapshotRequest(PlanRequest request) => PlanRequest(
  inputType: request.inputType,
  outputType: request.outputType,
  sourceLanguage: request.sourceLanguage,
  targetLanguage: request.targetLanguage,
  storageBudgetBytes: request.storageBudgetBytes,
  hostBudgetBytes: request.hostBudgetBytes,
  acceleratorBudgetBytes: request.acceleratorBudgetBytes,
);
