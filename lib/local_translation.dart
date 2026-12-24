import 'package:characters/characters.dart';

import 'consent_store.dart';
import 'editor_config.dart';
import 'execution_plan.dart';
import 'glossary_check.dart';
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

  /// Whether prompting is deployed for [modelId]. Availability checks use
  /// this so an installed model with no prompting support never presents
  /// an enabled translate action that can only refuse at dispatch.
  bool supportsModel(String modelId) =>
      _promptingByModelId.containsKey(modelId);

  static const _capabilityId = 'translation.text';
  static const _localParty = 'kotoha.local';

  /// Starts one translation of [sourceText] under a freshly minted grant.
  /// [request] carries route and budget metadata only, never the text.
  /// [inputSnapshot] is the caller's explicit storage segment snapshot
  /// id (64 hex), carried unchanged to the native request and therefore
  /// to event identity. Snapshot identity is caller/storage-owned
  /// (design section 9.3, storage schema `segment_snapshots`): this
  /// service never derives it from content, so distinct snapshots with
  /// identical text stay distinct and one snapshot keeps its id across
  /// target languages.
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
/// (unspecified: applies to every direction) or are compatible with the
/// request under [LanguageTag] parsing: the primary language matches and
/// the scripts do not conflict, so a `de` term covers a `de-AT` request
/// and a `zh-Hans` term covers `zh-Hans-CN`, but never `zh-Hant`. Region
/// is not distinguished. A declared tag that does not parse never applies.
/// One bounded piece of a long translation source, plus the exact
/// separator that followed it in the source (empty for the last piece
/// and for hard cuts). Concatenating every piece's [text] and
/// [separatorAfter] reproduces the source exactly, so blank-line
/// paragraph and cue separators survive chunking.
typedef TranslationChunk = ({String text, String separatorAfter});

/// Splits [source] into bounded chunks for sequential on-device passes.
///
/// Each cut prefers the last paragraph separator inside the window, then
/// the last sentence boundary, then a hard cut at a grapheme boundary
/// (never inside a surrogate pair or combining sequence). The limit
/// defaults to [translationChunkCodeUnits] and applies to piece text;
/// separators are not sent to the model and are rejoined verbatim.
List<TranslationChunk> translationChunkParts(
  String source, {
  int? maxCodeUnits,
}) {
  final requested = maxCodeUnits ?? translationChunkCodeUnits;
  final limit = requested < 1 ? 300 : requested;
  if (source.length <= limit) {
    return [(text: source, separatorAfter: '')];
  }
  const sentenceEnds = {'.', '!', '?', '。', '！', '？'};
  final parts = <TranslationChunk>[];
  var start = 0;
  while (start < source.length) {
    final remaining = source.length - start;
    if (remaining <= limit) {
      parts.add((text: source.substring(start), separatorAfter: ''));
      break;
    }
    final windowEnd = start + limit;
    var textEnd = -1;
    var separatorEnd = -1;
    // Paragraph separator: the last newline run starting inside the
    // window with text before it. The run itself may extend past the
    // window; separators are not bounded by the text limit.
    for (var i = windowEnd - 1; i > start; i--) {
      if (source[i] != '\n') continue;
      var runStart = i;
      while (runStart > start && source[runStart - 1] == '\n') {
        runStart--;
      }
      if (runStart == start) break;
      textEnd = runStart;
      separatorEnd = i + 1;
      while (separatorEnd < source.length && source[separatorEnd] == '\n') {
        separatorEnd++;
      }
      break;
    }
    // Sentence boundary, with following spaces/tabs as the separator.
    if (textEnd < 0) {
      for (var i = windowEnd; i > start; i--) {
        if (!sentenceEnds.contains(source[i - 1])) continue;
        textEnd = i;
        separatorEnd = i;
        while (separatorEnd < source.length &&
            (source[separatorEnd] == ' ' || source[separatorEnd] == '\t')) {
          separatorEnd++;
        }
        break;
      }
    }
    // Hard cut at a grapheme boundary inside the window.
    if (textEnd < 0) {
      textEnd = _graphemeSafeEnd(source, start, windowEnd);
      separatorEnd = textEnd;
    }
    parts.add((
      text: source.substring(start, textEnd),
      separatorAfter: source.substring(textEnd, separatorEnd),
    ));
    start = separatorEnd;
  }
  return parts;
}

/// Splits [chunk] in two for a retry after output truncation, or null
/// when it cannot be split further (a single grapheme). The halves'
/// texts and separators reconstruct the chunk exactly.
List<TranslationChunk>? halvedChunk(TranslationChunk chunk) {
  if (chunk.text.length < 2) return null;
  final pieces = translationChunkParts(
    chunk.text,
    maxCodeUnits: chunk.text.length ~/ 2,
  );
  if (pieces.length < 2) return null;
  final first = pieces.first;
  final rest = chunk.text.substring(
    first.text.length + first.separatorAfter.length,
  );
  if (rest.isEmpty) return null;
  return [first, (text: rest, separatorAfter: chunk.separatorAfter)];
}

int _graphemeSafeEnd(String source, int start, int end) {
  var boundary = start;
  for (final cluster in source.substring(start).characters) {
    final next = boundary + cluster.length;
    if (next > end) break;
    boundary = next;
  }
  if (boundary == start) {
    boundary = start + source.substring(start).characters.first.length;
  }
  return boundary;
}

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
        PromptTerm(source: term.term, target: term.rendering),
  ];
}
