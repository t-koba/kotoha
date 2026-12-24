import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

import 'consent_store.dart';
import 'execution_plan.dart';
import 'language_roles.dart';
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

/// The product composition for one on-device translation: mint the
/// consent/installation/declaration-checked runtime grant, select the
/// prompting declared by the installed model's adapter, and start the
/// Android consumer under that grant.
///
/// Prompting selection is supplied by the caller as policy
/// ([promptingByModelId] keyed by model id): prompt construction is a
/// property of the model family, while the manifest's adapter id names
/// the runtime executor, a separate concern that several prompt families
/// can share. An unregistered model fails closed before any job claims
/// the grant.
/// The returned job's result is memory-only: editable by the caller and
/// never persisted by this service. Starting a job proves only that the
/// gate passed and the native consumer accepted the prompt; it claims no
/// output quality.
final class LocalTranslation {
  LocalTranslation({
    AndroidEvidenceTranslation? consumer,
    Map<String, TranslationPrompting> promptingByModelId = const {},
  }) : _consumer = consumer ?? AndroidEvidenceTranslation(),
       _promptingByModelId = Map.unmodifiable(promptingByModelId);

  final AndroidEvidenceTranslation _consumer;
  final Map<String, TranslationPrompting> _promptingByModelId;

  static const _capabilityId = 'translation.text';
  static const _localParty = 'kotoha.local';

  /// Starts one translation of [sourceText] under a freshly minted grant.
  /// [request] carries route and budget metadata only, never the text.
  /// The input snapshot handed to the native request is
  /// [inputSnapshotDigestFor] over the dispatched text and language pair:
  /// editing the source starts a new snapshot identity, matching
  /// `ExecutionIdentity` semantics.
  AndroidEvidenceTranslationJob translate({
    required ConsentStore consents,
    required ModelRegistry registry,
    required EphemeralModelAuthorization authorization,
    required PlanRequest request,
    required DateTime now,
    required String sourceText,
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
    final prompting = _promptingByModelId[grant.modelId];
    if (prompting == null) {
      grant.release();
      throw const LocalTranslationException(
        LocalTranslationFailure.unsupportedModel,
      );
    }
    try {
      return _consumer.start(
        grant: grant,
        sourceText: sourceText,
        inputSnapshot: inputSnapshotDigestFor(
          sourceText: sourceText,
          sourceLanguage: request.sourceLanguage,
          targetLanguage: request.targetLanguage,
        ),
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

/// Digest identifying one dispatched input snapshot: the source text and
/// language pair, length-prefixed so field boundaries cannot blur. This
/// is an identity digest only — it proves nothing about origin or content
/// quality, and the text itself never leaves [LocalTranslation] through it.
String inputSnapshotDigestFor({
  required String sourceText,
  required String sourceLanguage,
  required String targetLanguage,
}) {
  final builder = BytesBuilder(copy: false);
  for (final field in [sourceLanguage, sourceText, targetLanguage]) {
    final bytes = utf8.encode(field);
    builder.add((ByteData(8)..setUint64(0, bytes.length)).buffer.asUint8List());
    builder.add(bytes);
  }
  return sha256.convert(builder.takeBytes()).toString();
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
  bool applies(String declared, String requested) {
    if (declared.trim().isEmpty) return true;
    final declaredTag = LanguageTag.parse(declared);
    final requestedTag = LanguageTag.parse(requested);
    if (declaredTag == null || requestedTag == null) return false;
    if (declaredTag.language != requestedTag.language) return false;
    final declaredScript = declaredTag.script;
    final requestedScript = requestedTag.script;
    return declaredScript == null ||
        requestedScript == null ||
        declaredScript == requestedScript;
  }

  return [
    for (final term in terms)
      if (term.rendering.isNotEmpty &&
          applies(term.sourceLanguage, sourceLanguage) &&
          applies(term.targetLanguage, targetLanguage))
        PromptTerm(source: term.term, target: term.rendering),
  ];
}
