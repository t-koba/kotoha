import 'dart:convert';

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/services.dart';

import 'consent_store.dart';
import 'editor_config.dart';
import 'glossary_check.dart' show glossaryMatcher;
import 'job_lifecycle.dart';
import 'model_runtime_grant.dart';
import 'resource_controller.dart';
import 'src/translation_prompting.dart';
import 'src/translation_chunking.dart';

export 'src/translation_chunking.dart' show TranslationChunk;

/// One chunk of lookahead lets a full request leave the next chunk untouched.
final class TranslationBatchInput {
  TranslationBatchInput(Iterable<TranslationChunk> chunks)
    : _chunks = chunks.iterator {
    _advance();
  }
  final Iterator<TranslationChunk> _chunks;
  TranslationChunk? _next;
  bool get hasNext => _next != null;
  void _advance() => _next = _chunks.moveNext() ? _chunks.current : null;
}

// Android JSONObject escapes controls (at most six ASCII bytes), quotes,
// backslashes and slashes. Other UTF-8 bytes pass through unchanged.
int _jsonContentBytes(Uint8List bytes) {
  var size = bytes.length;
  for (final byte in bytes) {
    if (byte < 32) {
      size += 5;
    } else if (byte == 34 || byte == 92 || byte == 47) {
      size++;
    }
  }
  return size;
}

typedef _TranslationSegment = ({
  Uint8List prompt,
  TranslationChunk chunk,
  String inputSnapshot,
  String sourceLanguage,
  String targetLanguage,
});

/// Token limits carried explicitly on every native generation request.
///
/// The app's deployment defaults are read from the three
/// `KOTOHA_TRANSLATION_*` dart-defines (2048/128/8 by default). A caller may
/// supply a different value for one job. Native code remains responsible for
/// prompt tokenization, context clamping, and rejecting malformed requests.
final class GenerationBudget {
  GenerationBudget({
    required int maxPromptTokens,
    required int minimumOutputTokens,
    required int outputTokensPerPromptToken,
  }) : maxPromptTokens = _positiveBudgetValue(
         'maxPromptTokens',
         maxPromptTokens,
       ),
       minimumOutputTokens = _positiveBudgetValue(
         'minimumOutputTokens',
         minimumOutputTokens,
       ),
       outputTokensPerPromptToken = _positiveBudgetValue(
         'outputTokensPerPromptToken',
         outputTokensPerPromptToken,
       );

  final int maxPromptTokens;
  final int minimumOutputTokens;
  final int outputTokensPerPromptToken;

  factory GenerationBudget.fromEnvironment() => GenerationBudget(
    maxPromptTokens: translationMaxPromptTokens,
    minimumOutputTokens: translationMinimumOutputTokens,
    outputTokensPerPromptToken: translationOutputTokensPerPromptToken,
  );

  Map<String, int> toNativeRequest() => {
    'max_prompt_tokens': maxPromptTokens,
    'minimum_output_tokens': minimumOutputTokens,
    'output_tokens_per_prompt_token': outputTokensPerPromptToken,
  };
}

int _positiveBudgetValue(String name, int value) {
  if (value < 1 || value > 0x7fffffff) {
    throw ArgumentError.value(value, name, 'must be a positive 32-bit integer');
  }
  return value;
}

/// A grant-owned operation. Normal results and cancellation require confirmed
/// teardown. A native teardown error instead leaves the package pinned.
abstract base class AndroidLocalTranslationOperation {
  AndroidLocalTranslationOperation._(this.id, this.lifecycle, this._channel);

  final int id;
  final JobLifecycle lifecycle;
  final MethodChannel _channel;

  /// Requests cooperative native cancellation. The operation retains its grant
  /// until native and package-file teardown is confirmed.
  void cancel() {
    if (lifecycle.isTerminal || lifecycle.state == JobState.cancelRequested) {
      return;
    }
    lifecycle.requestCancel();
    // Stop is best effort. Even a lost acknowledgement must leave the
    // original translation reply in charge of teardown and the grant.
    _channel.invokeMethod<void>('cancel', {'jobId': id}).ignore();
  }
}

/// One Android translation operation for a single chunk.
final class AndroidLocalTranslationJob
    extends AndroidLocalTranslationOperation {
  AndroidLocalTranslationJob._(
    int id,
    JobLifecycle lifecycle,
    MethodChannel channel,
    String manifestDigest,
    String modelId,
    String termsDigest,
    String provenance,
    List<_TranslationSegment> segments,
    TranslationPrompting prompting,
    GenerationBudget generationBudget,
  ) : super._(id, lifecycle, channel) {
    result = _executeDispatch<String>(
      lifecycle: lifecycle,
      channel: _channel,
      id: id,
      manifestDigest: manifestDigest,
      modelId: modelId,
      termsDigest: termsDigest,
      provenance: provenance,
      segments: segments,
      prompting: prompting,
      generationBudget: generationBudget,
      interpret: (results) {
        final translated = results.single;
        if (translated == null) {
          throw PlatformException(
            code: 'output_incomplete',
            message: 'The translation output was incomplete or invalid.',
          );
        }
        return translated;
      },
    );
  }

  /// In-memory output only; callers may place it in an editable controller.
  late final Future<String> result;
}

/// One Android translation operation over ordered chunks.
///
/// Every chunk runs sequentially in one native job under one package lease,
/// weight verification, runtime, engine and model load. [result] carries one
/// entry per input chunk in order; `null` marks the chunks whose output was
/// truncated or invalid so the caller can retry only those chunks.
final class AndroidLocalTranslationBatchJob
    extends AndroidLocalTranslationOperation {
  AndroidLocalTranslationBatchJob._(
    int id,
    JobLifecycle lifecycle,
    MethodChannel channel,
    String manifestDigest,
    String modelId,
    String termsDigest,
    String provenance,
    List<_TranslationSegment> segments,
    TranslationPrompting prompting,
    GenerationBudget generationBudget,
  ) : chunks = [for (final segment in segments) segment.chunk],
      super._(id, lifecycle, channel) {
    result = _executeDispatch<List<String?>>(
      lifecycle: lifecycle,
      channel: _channel,
      id: id,
      manifestDigest: manifestDigest,
      modelId: modelId,
      termsDigest: termsDigest,
      provenance: provenance,
      segments: segments,
      prompting: prompting,
      generationBudget: generationBudget,
      interpret: (results) => results,
    );
  }

  final List<TranslationChunk> chunks;

  /// In-memory outputs in input order; `null` marks an output to retry.
  late final Future<List<String?>> result;
}

/// Fixed cancellation signal; it carries no user text or model identity.
final class AndroidLocalTranslationCancelled implements Exception {
  const AndroidLocalTranslationCancelled();

  @override
  String toString() => 'AndroidLocalTranslationCancelled';
}

Future<T> _executeDispatch<T>({
  required JobLifecycle lifecycle,
  required MethodChannel channel,
  required int id,
  required String manifestDigest,
  required String modelId,
  required String termsDigest,
  required String provenance,
  required List<_TranslationSegment> segments,
  required TranslationPrompting prompting,
  required GenerationBudget generationBudget,
  required T Function(List<String?>) interpret,
}) async {
  try {
    final stopStrings = prompting.stopStrings;
    final output = await channel.invokeMethod<List<Object?>>('translate', {
      'jobId': id,
      'manifestDigest': manifestDigest,
      'modelId': modelId,
      'termsDigest': termsDigest,
      'provenance': provenance,
      'modelRetentionBudgetBytes': resourceModelRetentionBudgetBytes,
      'generationBudget': generationBudget.toNativeRequest(),
      'segments': [
        for (final segment in segments)
          <String, Object>{
            'promptUtf8': segment.prompt,
            'sourceText': segment.chunk.text,
            'inputSnapshot': segment.inputSnapshot,
            'sourceLanguage': segment.sourceLanguage,
            'targetLanguage': segment.targetLanguage,
          },
      ],
      if (stopStrings.isNotEmpty) 'stopStrings': stopStrings,
    });
    if (lifecycle.state == JobState.cancelRequested) {
      lifecycle.confirmCancelled();
      throw const AndroidLocalTranslationCancelled();
    }
    if (output == null || output.length != segments.length) {
      throw StateError('Missing native translation output');
    }
    final translated = <String?>[];
    for (final entry in output) {
      if (entry == null) {
        translated.add(null);
        continue;
      }
      if (entry is! Uint8List) {
        throw StateError('Invalid native translation output');
      }
      final text = prompting.parse(utf8.decode(entry));
      // A successful native stop can still leave no translation. Never let
      // a separator or another chunk conceal a blank result.
      if (text.trim().isEmpty) {
        throw PlatformException(code: 'output_incomplete');
      }
      translated.add(text);
    }
    final value = interpret(translated);
    lifecycle.succeed();
    return value;
  } on PlatformException catch (error) {
    if (!lifecycle.isTerminal) {
      if (error.code == 'native_teardown_failed') {
        lifecycle.releaseFailed();
        rethrow;
      }
      if (lifecycle.state == JobState.cancelRequested &&
          error.code == 'cancelled') {
        lifecycle.confirmCancelled();
        throw const AndroidLocalTranslationCancelled();
      }
      lifecycle.fail();
    }
    rethrow;
  } catch (_) {
    if (!lifecycle.isTerminal) {
      if (lifecycle.state == JobState.cancelRequested) {
        lifecycle.confirmCancelled();
      } else {
        lifecycle.fail();
      }
    }
    rethrow;
  }
}

/// Android text-to-text consumer for the pinned local llama.cpp route.
/// It never stores input/output text and returns the translation in memory.
final class AndroidLocalTranslation {
  AndroidLocalTranslation({MethodChannel? channel})
    : _channel = channel ?? const MethodChannel(_channelName);

  static const _channelName = 'org.kotoha/local_translation_runtime';

  /// Fails closed when the native API/ABI gate is absent or reports failure.
  static Future<bool> isSupported() async {
    try {
      final result = await const MethodChannel(_channelName)
          .invokeMethod<Object?>('isSupported');
      return result == true;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  final MethodChannel _channel;

  /// Releases any resident native model. The platform call is a no-op when
  /// this consumer is not registered; a native teardown failure is propagated.
  Future<void> releaseResidentModel() async {
    try {
      await _channel.invokeMethod<void>('releaseResidentModel');
    } on MissingPluginException {
      // Platforms/builds without the Android runtime cannot own this model.
    }
  }

  /// Reads current Android pressure without inferring unavailable signals or
  /// applying policy. A missing platform method produces an unknown snapshot.
  Future<ResourceObservation> observeResources() async {
    try {
      final raw = await _channel.invokeMethod<Object?>('resourceObservation');
      if (raw is! Map) return const ResourceObservation();
      final thermal = switch (raw['thermalStatus']) {
        'nominal' => AdvisoryThermal.nominal,
        'light' => AdvisoryThermal.light,
        'moderate' => AdvisoryThermal.moderate,
        'severe' => AdvisoryThermal.severe,
        'critical' => AdvisoryThermal.critical,
        'emergency' => AdvisoryThermal.emergency,
        'shutdown' => AdvisoryThermal.shutdown,
        _ => AdvisoryThermal.unknown,
      };
      final lowMemory = raw['systemLowMemory'];
      final powerSaveMode = raw['powerSaveMode'];
      return ResourceObservation(
        systemLowMemory: lowMemory is bool ? lowMemory : null,
        thermal: thermal,
        power: switch (powerSaveMode) {
          true => AdvisoryPower.lowPower,
          false => AdvisoryPower.normal,
          _ => AdvisoryPower.unknown,
        },
      );
    } on MissingPluginException {
      return const ResourceObservation();
    } on PlatformException {
      return const ResourceObservation();
    }
  }

  static int _nextJobId = 1;
  static final _snapshotPattern = RegExp(r'^[a-f0-9]{64}$');
  static const _translationCapability = 'translation.text';
  static const _localParty = 'kotoha.local';

  static const _fieldLimit = 64 * 1024;

  static Uint8List _boundedUtf8(String value) {
    if (value.length <= _fieldLimit) {
      final bytes = utf8.encode(value);
      if (bytes.length <= _fieldLimit) return bytes;
    }
    throw PlatformException(code: 'request_too_large');
  }

  List<_TranslationSegment> _admitSegments({
    required ModelRuntimeGrant grant,
    required TranslationBatchInput input,
    required String inputSnapshot,
    required TranslationPrompting prompting,
    String? form,
    String? context,
    List<PromptTerm> glossary = const [],
    List<PromptExchange> history = const [],
  }) {
    grant.requireCurrent();
    if (grant.purpose != ConsentPurpose.translation ||
        grant.capabilityId != _translationCapability ||
        grant.partyId != _localParty) {
      throw ArgumentError(
        'Local translation consumer requires a runtime grant',
      );
    }
    if (!_snapshotPattern.hasMatch(inputSnapshot)) {
      throw ArgumentError('Invalid input snapshot');
    }
    if (grant.request.inputType != 'text' ||
        grant.request.outputType != 'translations') {
      throw ArgumentError(
        'Local translation accepts text-to-text requests only',
      );
    }
    if (!prompting.acceptsLanguagePair(
      grant.request.sourceLanguage,
      grant.request.targetLanguage,
    )) {
      throw ArgumentError(
        'Unsupported language pair for this translation route',
      );
    }
    // Mirror LocalTranslationRuntimePlugin's 1 MiB control limit. Reserve 256
    // bytes for the envelope (fixed keys, three prefixed decimal IDs, token
    // limit and array delimiters), then count optional stop strings separately.
    var remaining = 1024 * 1024 - 256;
    var stopBytes = 0;
    for (final stop in prompting.stopStrings) {
      if (stop.isEmpty || stop.contains('\u0000')) {
        throw ArgumentError('Invalid translation stop string');
      }
      final bytes = _boundedUtf8(stop);
      stopBytes += bytes.length;
      if (stopBytes > _fieldLimit) {
        throw ArgumentError('Translation stops are too large');
      }
      remaining -= _jsonContentBytes(bytes) + 3;
    }
    final metadata =
        128 +
        inputSnapshot.length +
        _jsonContentBytes(utf8.encode(grant.request.sourceLanguage)) +
        _jsonContentBytes(utf8.encode(grant.request.targetLanguage));
    // Search only the chunk being admitted, including on split retries. Keep
    // the shared framing while consecutive chunks use the same instructions.
    final terms = [
      for (final term in glossary)
        if (term.source.isNotEmpty)
          (word: term.source.toLowerCase(), pair: term),
    ];
    List<PromptTerm>? previous;
    late String Function(String) frame;
    final segments = <_TranslationSegment>[];
    while (input.hasNext) {
      final chunk = input._next!;
      final sourceText = chunk.text;
      final sourceBytes = _boundedUtf8(sourceText);
      if (sourceText.contains('\u0000')) {
        throw ArgumentError('Translation text contains NUL');
      }
      late final contains = glossaryMatcher(sourceText, terms.length);
      final matches = <PromptTerm>[
        for (final term in terms)
          if (contains(term.word)) term.pair,
      ];
      if (!listEquals(previous, matches)) {
        frame = prompting.prepare(
          sourceLanguage: grant.request.sourceLanguage,
          targetLanguage: grant.request.targetLanguage,
          form: form,
          context: context,
          glossary: matches,
          history: history,
        );
        previous = matches;
      }
      final prompt = _boundedUtf8(frame(sourceText));
      remaining -=
          metadata + _jsonContentBytes(sourceBytes) + _jsonContentBytes(prompt);
      if (remaining < 0) {
        if (segments.isEmpty) {
          throw PlatformException(code: 'request_too_large');
        }
        break;
      }
      segments.add((
        prompt: prompt,
        chunk: chunk,
        inputSnapshot: inputSnapshot,
        sourceLanguage: grant.request.sourceLanguage,
        targetLanguage: grant.request.targetLanguage,
      ));
      input._advance();
    }
    if (segments.isEmpty) throw ArgumentError('Translation batch is empty');
    return segments;
  }

  T _claim<T>(
    ModelRuntimeGrant grant,
    T Function(int id, JobLifecycle lifecycle) create,
  ) {
    final lifecycle = JobLifecycle(grant);
    try {
      lifecycle.toWaiting();
      lifecycle.toRunning();
    } catch (_) {
      if (!lifecycle.isTerminal) {
        lifecycle.fail();
      }
      rethrow;
    }
    return create(_nextJobId++, lifecycle);
  }

  /// Starts one grant-owned text translation chunk. [inputSnapshot] is the
  /// caller's explicit 64-character lowercase SHA-256-shaped identifier from
  /// storage `segment_snapshots.snapshot_id`; it is carried unchanged to the
  /// native request and must match the committed event. [prompting] owns the
  /// model family's prompt and output framing; [form], [context], [glossary]
  /// and [history] are workspace reference material. Only glossary terms
  /// found in the chunk (literal, ignoring case) reach the prompt.
  /// [generationBudget] overrides the
  /// deployment defaults for this job; native code still enforces prompt and
  /// context limits. An unsupported language pair is rejected here, at
  /// admission, before the prompt is built or the grant is claimed.
  AndroidLocalTranslationJob start({
    required ModelRuntimeGrant grant,
    required String sourceText,
    required String inputSnapshot,
    required TranslationPrompting prompting,
    String? form,
    String? context,
    List<PromptTerm> glossary = const [],
    List<PromptExchange> history = const [],
    GenerationBudget? generationBudget,
  }) {
    final budget = generationBudget ?? GenerationBudget.fromEnvironment();
    final segments = _admitSegments(
      grant: grant,
      input: TranslationBatchInput([(text: sourceText, separatorAfter: '')]),
      inputSnapshot: inputSnapshot,
      prompting: prompting,
      form: form,
      context: context,
      glossary: glossary,
      history: history,
    );
    return _claim(
      grant,
      (id, lifecycle) => AndroidLocalTranslationJob._(
        id,
        lifecycle,
        _channel,
        grant.manifestDigest,
        grant.modelId,
        grant.termsDigest,
        grant.provenance.wireValue,
        segments,
        prompting,
        budget,
      ),
    );
  }

  /// Starts one grant-owned batch from the next fitting prefix of [input].
  /// Admission is identical to [start] and applies to every chunk before the
  /// grant is claimed, so one operation owns one lease and native session.
  /// [generationBudget] overrides the deployment defaults for this job; native
  /// code still enforces prompt and context limits.
  AndroidLocalTranslationBatchJob startBatch({
    required ModelRuntimeGrant grant,
    required TranslationBatchInput input,
    required String inputSnapshot,
    required TranslationPrompting prompting,
    String? form,
    String? context,
    List<PromptTerm> glossary = const [],
    List<PromptExchange> history = const [],
    GenerationBudget? generationBudget,
  }) {
    final budget = generationBudget ?? GenerationBudget.fromEnvironment();
    final segments = _admitSegments(
      grant: grant,
      input: input,
      inputSnapshot: inputSnapshot,
      prompting: prompting,
      form: form,
      context: context,
      glossary: glossary,
      history: history,
    );
    return _claim(
      grant,
      (id, lifecycle) => AndroidLocalTranslationBatchJob._(
        id,
        lifecycle,
        _channel,
        grant.manifestDigest,
        grant.modelId,
        grant.termsDigest,
        grant.provenance.wireValue,
        segments,
        prompting,
        budget,
      ),
    );
  }
}
