/// A single, fail-closed decision combining digest consent, the installed
/// binding and declaration-level plan eligibility (design §7.4, §7.5, §6.2).
///
/// This is purely a declaration/consent/registry decision. It reads no files,
/// invokes no engine, uses no networking or persistence, creates no leases,
/// never activates or deactivates models, and does not mutate consent records.
/// A positive result is NOT engine authorization, runtime support, origin or
/// authenticity verification, license approval, or quality evidence. Digests
/// and declared capabilities prove only that the declarations match.
library;

import 'consent_store.dart';
import 'execution_plan.dart';
import 'model_registry.dart';
import 'model_terms_import.dart';

/// Reasons a model use is not allowed by the declaration-level gate.
///
/// Failures carry no path, provider name, digest, model id or content.
enum ModelUseGateFailure {
  /// No unique non-revoked receipt granted by `now` covers the bindings.
  consentMissing,

  /// The declared manifest digest is not installed in the registry.
  notInstalled,

  /// The installed binding has a different model identity or terms digest.
  bindingMismatch,

  /// The request does not match the model's declared capabilities.
  declarationIneligible,
}

/// Immutable outcome of [evaluateModelUse].
///
/// Exposes only failure categories and declaration-level plan reasons: never
/// paths, digests, model ids, provider names, content or runtime state.
final class ModelUseGateDecision {
  const ModelUseGateDecision._(this._failures, this._planReasons);

  final Set<ModelUseGateFailure> _failures;
  final Set<PlanIneligibility> _planReasons;

  /// Every independent reason the gate refused the use; empty when eligible.
  Set<ModelUseGateFailure> get failures => _failures;

  /// Declaration reasons from [evaluateDeclaredEligibility], when it failed.
  Set<PlanIneligibility> get planReasons => _planReasons;

  /// Whether all three declaration-level checks passed.
  ///
  /// This says nothing about engine authorization, runtime availability,
  /// origin, licensing or output quality.
  bool get eligible => failures.isEmpty;
}

/// Collects consent, registry and declaration failures in one fail-closed
/// decision; a failure in one area does not skip the other checks. A
/// matching receipt granted after [now] is not current consent coverage.
///
/// [authorization] is the digest binding from an accepted review; its
/// capabilities are manifest declarations, not verified runtime support. Its
/// reviewed model id is the only id used for the consent query: no separate
/// caller-supplied id can disagree with it. [partyId] is the explicit
/// receiving party the use is for: only a receipt bound to that party is
/// coverage. The installed registry snapshot,
/// when present, is authoritative for identity and declaration eligibility;
/// the authorization's declarations are used only when no install exists, so
/// independent refusal reasons can still be reported. Ambiguous consent fails
/// closed: consent is used only when [consents] returns one unique active
/// receipt for that exact model id.
ModelUseGateDecision evaluateModelUse({
  required ConsentStore consents,
  required ModelRegistry registry,
  required EphemeralModelAuthorization authorization,
  required ConsentPurpose purpose,
  required String capabilityId,
  required String partyId,
  required PlanRequest request,
  required DateTime now,
}) {
  final failures = <ModelUseGateFailure>{};
  final planReasons = <PlanIneligibility>{};

  final receipt = consents.activeFor(
    authorization.manifestDigest,
    authorization.termsDigest,
    purpose,
    capabilityId,
    authorization.modelId,
    partyId,
  );
  if (receipt == null || !receipt.isGrantedBy(now)) {
    failures.add(ModelUseGateFailure.consentMissing);
  }

  final installed = registry.lookup(authorization.manifestDigest);
  if (installed == null) {
    failures.add(ModelUseGateFailure.notInstalled);
  } else if (installed.modelId != authorization.modelId ||
      installed.termsDigest != authorization.termsDigest) {
    failures.add(ModelUseGateFailure.bindingMismatch);
  }

  // An installed record freezes the accepted declarations; never let a
  // caller-owned authorization object widen its routes or resource budget.
  final eligibility = evaluateDeclaredEligibility(
    request,
    installed?.declaredCapabilities ?? authorization.capabilities,
    capabilityId,
  );
  if (!eligibility.eligible) {
    failures.add(ModelUseGateFailure.declarationIneligible);
    planReasons.addAll(eligibility.reasons);
  }

  return ModelUseGateDecision._(
    Set<ModelUseGateFailure>.unmodifiable(failures),
    Set<PlanIneligibility>.unmodifiable(planReasons),
  );
}
