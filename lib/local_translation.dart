import 'consent_store.dart';
import 'execution_plan.dart';
import 'model_registry.dart';
import 'model_runtime_grant.dart';
import 'model_terms_import.dart';
import 'model_use_gate.dart';
import 'src/translation_prompting.dart';
import 'workspace.dart';
import 'android_evidence_translation.dart';

/// Why a local translation could not start. Failures carry only the
/// declaration-level gate decision when one exists: never text, paths,
/// digests or model identity.
enum LocalTranslationFailure {
  /// Consent, installed identity or declared eligibility did not pass.
  notAuthorized,

  /// No prompting is registered for the installed model's declared adapter.
  unsupportedAdapter,
}

/// Safe refusal to start a local translation.
final class LocalTranslationException implements Exception {
  const LocalTranslationException(this.failure, {this.decision});

  final LocalTranslationFailure failure;
  final ModelUseGateDecision? decision;

  @override
  String toString() => 'LocalTranslationException(${failure.name})';
}

/// The product composition for one on-device translation: mint the
/// consent/installation/declaration-checked runtime grant, select the
/// prompting declared by the installed model's adapter, and start the
/// Android consumer under that grant.
///
/// Prompting selection is supplied by the caller as policy
/// ([promptingByAdapter] keyed by the manifest-declared adapter id); an
/// unregistered adapter fails closed before any job claims the grant.
/// The returned job's result is memory-only: editable by the caller and
/// never persisted by this service. Starting a job proves only that the
/// gate passed and the native consumer accepted the prompt; it claims no
/// output quality.
final class LocalTranslation {
  LocalTranslation({
    AndroidEvidenceTranslation? consumer,
    Map<String, TranslationPrompting> promptingByAdapter = const {},
  }) : _consumer = consumer ?? AndroidEvidenceTranslation(),
       _promptingByAdapter = Map.unmodifiable(promptingByAdapter);

  final AndroidEvidenceTranslation _consumer;
  final Map<String, TranslationPrompting> _promptingByAdapter;

  static const _capabilityId = 'translation.text';
  static const _localParty = 'kotoha.local';

  /// Starts one translation of [sourceText] under a freshly minted grant.
  /// [request] carries route and budget metadata only, never the text.
  /// [inputSnapshot] is the caller's storage segment snapshot identifier,
  /// carried unchanged to the native request.
  AndroidEvidenceTranslationJob translate({
    required ConsentStore consents,
    required ModelRegistry registry,
    required EphemeralModelAuthorization authorization,
    required PlanRequest request,
    required DateTime now,
    required String sourceText,
    required String inputSnapshot,
    String? form,
    String? context,
    List<PromptTerm> glossary = const [],
    List<PromptExchange> history = const [],
  }) {
    final ModelRuntimeGrant grant;
    try {
      grant = authorizeModelRuntimeUse(
        consents: consents,
        registry: registry,
        authorization: authorization,
        purpose: ConsentPurpose.translation,
        capabilityId: _capabilityId,
        partyId: _localParty,
        request: request,
        now: now,
      );
    } on ModelRuntimeGrantException catch (error) {
      throw LocalTranslationException(
        LocalTranslationFailure.notAuthorized,
        decision: error.decision,
      );
    }
    final prompting = _promptingByAdapter[grant.declaredCapabilities.adapterId];
    if (prompting == null) {
      grant.release();
      throw const LocalTranslationException(
        LocalTranslationFailure.unsupportedAdapter,
      );
    }
    try {
      return _consumer.start(
        grant: grant,
        sourceText: sourceText,
        inputSnapshot: inputSnapshot,
        prompting: prompting,
        form: form,
        context: context,
        glossary: glossary,
        history: history,
      );
    } catch (_) {
      // Admission may refuse before the job claims the grant; an unused
      // grant is released so its registry pin never leaks. A claimed
      // grant stays owned by the job lifecycle and is left alone.
      if (grant.isOpen) {
        try {
          grant.release();
        } on ModelRuntimeGrantException {
          // Job-owned: terminal cleanup releases the pin.
        }
      }
      rethrow;
    }
  }
}

/// Selects the workspace glossary terms that speak to one translation
/// direction, as neutral prompt terms.
///
/// A term applies when its declared source and target languages are blank
/// (unspecified: applies to every direction) or match the request by
/// primary language subtag, so a `de` term covers a `de-AT` request.
/// Terms without a rendering instruct nothing and are skipped.
List<PromptTerm> directionalPromptTerms(
  Iterable<GlossaryTerm> terms, {
  required String sourceLanguage,
  required String targetLanguage,
}) {
  String primary(String tag) => tag.trim().toLowerCase().split('-').first;
  bool applies(String declared, String requested) =>
      declared.trim().isEmpty || primary(declared) == primary(requested);
  return [
    for (final term in terms)
      if (term.rendering.isNotEmpty &&
          applies(term.sourceLanguage, sourceLanguage) &&
          applies(term.targetLanguage, targetLanguage))
        PromptTerm(source: term.term, target: term.rendering),
  ];
}
