import 'android_local_translation.dart';
import 'consent_store.dart';
import 'execution_plan.dart';
import 'glossary_check.dart';
import 'language_roles.dart';
import 'model_capabilities.dart';
import 'model_registry.dart';
import 'model_runtime_grant.dart';
import 'model_terms_import.dart';
import 'resource_controller.dart';
import 'model_use_gate.dart';
import 'src/translation_prompting.dart';
import 'workspace.dart';

export 'android_local_translation.dart' show GenerationBudget;
export 'src/translation_chunking.dart'
    show halvedChunk, translationChunkParts, translationContent;

/// Why a local translation could not start. Failures carry only the
/// declaration-level gate decision when one exists: never text, paths,
/// digests or model identity.
enum LocalTranslationFailure {
  /// Consent, installed identity or declared eligibility did not pass.
  notAuthorized,

  /// No prompting is registered for the installed model.
  unsupportedModel,
}

/// Safe refusal to start a local translation.
final class LocalTranslationException implements Exception {
  const LocalTranslationException(this.failure, {this.decision});

  final LocalTranslationFailure failure;
  final ModelUseGateDecision? decision;

  @override
  String toString() => 'LocalTranslationException(${failure.name})';
}

/// A manifest binds file hashes and routes. Its name alone is not a pin:
/// another package can declare the same model id. Deploy each direction
/// independently, with the lowercase canonical tags used by [PlanRequest].
typedef PromptPolicy =
    Map<
      (ModelPackageProvenance, String, String source, String target),
      TranslationPrompting
    >;

/// Android deployment policy for the exact user-local PLaMo package and the
/// two directions with current technical route evidence.
final PromptPolicy userLocalPlamoPrompts = Map.unmodifiable({
  (ModelPackageProvenance.userLocal, userLocalPlamoManifestDigest, 'en', 'ja'):
      const PlamoPrompting(),
  (ModelPackageProvenance.userLocal, userLocalPlamoManifestDigest, 'ja', 'en'):
      const PlamoPrompting(),
});

/// The product composition for one on-device translation: mint the grant,
/// select prompting by package and direction, and start the
/// Android consumer under that grant. Prompt construction is a
/// property of the model family, while the manifest's adapter id names
/// the runtime executor, a separate concern that several prompt families
/// can share. An unregistered model fails closed before any job claims
/// the grant. Each job carries a deployment-configured [GenerationBudget],
/// which a caller may override for one request. The returned result remains
/// memory-only and editable by the caller; this service never persists it.
/// Starting a job proves only that the gate passed and the native consumer
/// accepted the prompt; it claims no output quality.
final class LocalTranslation {
  LocalTranslation({
    AndroidLocalTranslation? consumer,
    PromptPolicy promptPolicy = const {},
  }) : _consumer = consumer ?? AndroidLocalTranslation(),
       _promptPolicy = Map.unmodifiable(promptPolicy);

  final AndroidLocalTranslation _consumer;
  final PromptPolicy _promptPolicy;

  /// Declared directions configured for this package, not a quality claim.
  Iterable<DeclaredRoute> deployedRoutes(
    EphemeralModelAuthorization authorization,
  ) {
    final task = authorization.capabilities.capability(_capabilityId);
    if (task == null) return const [];
    return task.routes.where((route) {
      final prompting =
          _promptPolicy[(
            authorization.provenance,
            authorization.manifestDigest,
            route.source,
            route.target,
          )];
      return prompting?.acceptsLanguagePair(route.source, route.target) ??
          false;
    });
  }

  /// Read-only preflight for the editor. Dispatch still requires a fresh grant.
  bool canTranslate({
    required ConsentStore consents,
    required ModelRegistry registry,
    required EphemeralModelAuthorization authorization,
    required PlanRequest request,
    required DateTime now,
  }) {
    final prompting =
        _promptPolicy[(
          authorization.provenance,
          authorization.manifestDigest,
          request.sourceLanguage,
          request.targetLanguage,
        )];
    return !registry.releaseFailed &&
        prompting != null &&
        prompting.acceptsLanguagePair(
          request.sourceLanguage,
          request.targetLanguage,
        ) &&
        evaluateModelUse(
          consents: consents,
          registry: registry,
          authorization: authorization,
          purpose: ConsentPurpose.translation,
          capabilityId: _capabilityId,
          partyId: _localParty,
          request: request,
          now: now,
        ).eligible;
  }

  static const _capabilityId = 'translation.text';
  static const _localParty = 'kotoha.local';

  /// Reads point-in-time Android pressure; policy remains in the controller.
  Future<ResourceObservation> observeResources() =>
      _consumer.observeResources();

  /// Releases the native resident model after configured idle/background.
  Future<void> releaseResidentModel() => _consumer.releaseResidentModel();

  ({ModelRuntimeGrant grant, TranslationPrompting prompting}) _authorize({
    required ConsentStore consents,
    required ModelRegistry registry,
    required EphemeralModelAuthorization authorization,
    required PlanRequest request,
    required DateTime now,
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
    final prompting =
        _promptPolicy[(
          grant.provenance,
          grant.manifestDigest,
          grant.request.sourceLanguage,
          grant.request.targetLanguage,
        )];
    if (prompting == null) {
      grant.release();
      throw const LocalTranslationException(
        LocalTranslationFailure.unsupportedModel,
      );
    }
    return (grant: grant, prompting: prompting);
  }

  Never _refuse(ModelRuntimeGrant grant, Object error, StackTrace stack) {
    // Admission may refuse before the job claims the grant; an unused
    // grant is released so its registry pin never leaks. A claimed grant
    // stays owned by the job lifecycle and is left alone.
    if (grant.isOpen) {
      try {
        grant.release();
      } on ModelRuntimeGrantException {
        // Job-owned: terminal cleanup releases the pin.
      }
    }
    Error.throwWithStackTrace(error, stack);
  }

  /// Starts one translation of [sourceText] under a freshly minted grant.
  /// [request] carries route metadata only, never the text. [generationBudget]
  /// overrides the deployment default for this job.
  /// [inputSnapshot] is the caller's explicit storage segment snapshot
  /// id (64 hex), carried unchanged to the native request and therefore
  /// to event identity. Snapshot identity is caller/storage-owned
  /// (design section 9.3, storage schema `segment_snapshots`): this
  /// service never derives it from content, so distinct snapshots with
  /// identical text stay distinct and one snapshot keeps its id across
  /// target languages.
  AndroidLocalTranslationJob translate({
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
    GenerationBudget? generationBudget,
  }) {
    final budget = generationBudget ?? GenerationBudget.fromEnvironment();
    final admitted = _authorize(
      consents: consents,
      registry: registry,
      authorization: authorization,
      request: request,
      now: now,
    );
    final grant = admitted.grant;
    try {
      return _consumer.start(
        grant: grant,
        sourceText: sourceText,
        inputSnapshot: inputSnapshot,
        prompting: admitted.prompting,
        form: form,
        context: context,
        glossary: glossary,
        history: history,
        generationBudget: budget,
      );
    } catch (error, stack) {
      _refuse(grant, error, stack);
    }
  }

  /// Starts one ordered batch from the next fitting prefix of [input] under one freshly minted
  /// grant and one native runtime operation. Admission and prompting
  /// selection match [translate]; the result keeps one entry per chunk in
  /// order and uses `null` for truncated or invalid output so only that chunk
  /// needs a retry. [generationBudget] overrides the deployment default for
  /// this job; the native runtime still enforces prompt and context bounds.
  AndroidLocalTranslationBatchJob translateBatch({
    required ConsentStore consents,
    required ModelRegistry registry,
    required EphemeralModelAuthorization authorization,
    required PlanRequest request,
    required DateTime now,
    required TranslationBatchInput input,
    required String inputSnapshot,
    String? form,
    String? context,
    List<PromptTerm> glossary = const [],
    List<PromptExchange> history = const [],
    GenerationBudget? generationBudget,
  }) {
    final budget = generationBudget ?? GenerationBudget.fromEnvironment();
    final admitted = _authorize(
      consents: consents,
      registry: registry,
      authorization: authorization,
      request: request,
      now: now,
    );
    final grant = admitted.grant;
    try {
      return _consumer.startBatch(
        grant: grant,
        input: input,
        inputSnapshot: inputSnapshot,
        prompting: admitted.prompting,
        form: form,
        context: context,
        glossary: glossary,
        history: history,
        generationBudget: budget,
      );
    } catch (error, stack) {
      _refuse(grant, error, stack);
    }
  }
}

/// Selects the workspace glossary terms that speak to one translation
/// direction, as neutral prompt terms.
///
/// A term applies when its declared source and target languages are blank
/// (unspecified: applies to every direction) or are compatible with the
/// request under [LanguageTag] parsing: the primary language matches and
/// the scripts do not conflict, so a `de` term covers a `de-AT` request
/// and a `zh-Hans` term covers `zh-Hans-CN`, but never `zh-Hant`. Region
/// is not distinguished. A declared tag that does not parse never applies.
/// Terms without a rendering instruct nothing and are skipped.
List<PromptTerm> directionalPromptTerms(
  Iterable<GlossaryTerm> terms, {
  required String sourceLanguage,
  required String targetLanguage,
}) {
  return [
    for (final term in terms)
      if (term.rendering.isNotEmpty &&
          glossaryTermApplies(term.sourceLanguage, sourceLanguage) &&
          glossaryTermApplies(term.targetLanguage, targetLanguage))
        (source: term.term, target: term.rendering),
  ];
}
