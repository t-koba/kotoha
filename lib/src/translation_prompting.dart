import 'pfml3_prompt.dart';

/// One glossary term in family-neutral form: the source wording and its
/// required rendering. Callers select directional workspace terms into
/// these pairs; they never import a model family's prompt types.
final class PromptTerm {
  const PromptTerm({required this.source, required this.target});

  final String source;
  final String target;
}

/// One earlier exchange in family-neutral form, in the order it happened.
final class PromptExchange {
  const PromptExchange({required this.sourceText, required this.translation});

  final String sourceText;
  final String translation;
}

/// Model-specific prompt construction and output handling for a translation
/// route.
///
/// The runtime contract is shared - a UTF-8 prompt, the source text and both
/// language tags - but each model family phrases its prompt differently and
/// frames its output differently, which is what an implementation owns. The
/// runtime adapter named by `ModelCapability.adapterId` is a different concern.
///
/// The product-to-adapter contract: callers pass product BCP 47 tags
/// (e.g. `en-US`, `zh-Hans`) plus the reference material the workspace
/// selected for this request - directional glossary terms as source/target
/// pairs, surrounding context, earlier exchanges and output form. An
/// implementation either expresses every supplied option in its prompt or
/// throws; silently dropping glossary, context or history is a violation,
/// because the workspace would believe its instructions were applied.
abstract interface class TranslationPrompting {
  /// The prompt for [text], from [sourceLanguage] into [targetLanguage].
  ///
  /// `auto` asks the model to detect the source language, or selects a
  /// model's native target switch where one exists. [form], [context],
  /// [glossary] and [history] carry the workspace's per-request reference
  /// material; implementations that cannot express an option must throw
  /// rather than ignore it.
  String prompt({
    required String text,
    required String sourceLanguage,
    required String targetLanguage,
    String? form,
    String? context,
    List<PromptTerm> glossary = const [],
    List<PromptExchange> history = const [],
  });

  /// Whether this prompting can express the product language pair.
  ///
  /// Admission (route selection, evidence-consumer start) checks this before
  /// prompt construction, so an unsupported pair is rejected as admission
  /// failure instead of failing late inside prompt building. Product tags
  /// are BCP 47; each implementation maps them to its model language codes
  /// explicitly. `auto` source is allowed where the model detects it.
  bool acceptsLanguagePair(String sourceLanguage, String targetLanguage);

  /// Tokens a runtime should stop generating on, if the model frames output.
  ///
  /// Empty when the model has no stop framing.
  List<String> get stopStrings => const [];

  /// The model's raw output as the text a user sees.
  String parse(String output);
}

/// The one product-tag shape the adapters map explicitly: a primary language
/// subtag, an optional script subtag and an optional region subtag
/// (`en`, `en-US`, `zh-Hans`, `zh-Hans-CN`, `es-419`). Any other shape -
/// private-use, variant or grandfathered tags - maps to null and is rejected
/// at admission instead of being guessed at.
final _productTag = RegExp(
  r'^([A-Za-z]{2,3})(?:-([A-Za-z]{4}))?(?:-(?:[A-Za-z]{2}|[0-9]{3}))?$',
);

({String primary, String? script})? _productPieces(String tag) {
  final match = _productTag.matchAsPrefix(tag);
  if (match == null || match.end != tag.length) return null;
  return (
    primary: match.group(1)!.toLowerCase(),
    script: match.group(2)?.toLowerCase(),
  );
}

/// Hy-MT3's English instruction template and its six named targets.
final class HyMt3Prompting implements TranslationPrompting {
  const HyMt3Prompting();

  static const _targetNames = <String, String>{
    'ar': 'Arabic',
    'en': 'English',
    'gu': 'Gujarati',
    'ja': 'Japanese',
    'kn': 'Kannada',
    'ml': 'Malayalam',
  };

  @override
  bool acceptsLanguagePair(String sourceLanguage, String targetLanguage) =>
      _targetNames[_primary(targetLanguage)] != null;

  @override
  String prompt({
    required String text,
    required String sourceLanguage,
    required String targetLanguage,
    String? form,
    String? context,
    List<PromptTerm> glossary = const [],
    List<PromptExchange> history = const [],
  }) {
    if (form != null ||
        (context != null && context.isNotEmpty) ||
        glossary.isNotEmpty ||
        history.isNotEmpty) {
      throw ArgumentError(
        'Hy-MT3 evidence template expresses no form, context, glossary or '
        'history; refusing to drop them silently',
      );
    }
    final target = _targetNames[_primary(targetLanguage)];
    if (target == null) {
      throw ArgumentError('Unsupported evidence target language');
    }
    return 'Translate the following text into $target. Note that you should only '
        'output the translated result without any additional explanation:\n\n$text';
  }

  static String _primary(String tag) => _productPieces(tag)?.primary ?? '';

  @override
  List<String> get stopStrings => const [];

  @override
  String parse(String output) => output;
}

/// PLaMo 3 Translate's PFML3 prompt and output framing.
final class PlamoPrompting implements TranslationPrompting {
  const PlamoPrompting();

  /// Tokens the model stops on; a runtime should pass them as stop strings.
  static const _stopStrings = ['<|plamo:tag|>', '<|plamo:bos|>'];

  /// Maps a product BCP 47 tag to the lowercase PFML3 language code, or null
  /// when the tag is outside the explicitly mapped shape: the region is
  /// dropped (`en-US` -> `en`, `es-419` -> `es`) and a script subtag is kept
  /// (`zh-Hans` -> `zh-hans`, `ja-easy` -> `ja-easy`). The result always
  /// satisfies PFML3's own language-code shape.
  static String? modelLanguageCode(String productTag) {
    final pieces = _productPieces(productTag);
    if (pieces == null) return null;
    final script = pieces.script;
    return script == null ? pieces.primary : '${pieces.primary}-$script';
  }

  @override
  bool acceptsLanguagePair(String sourceLanguage, String targetLanguage) {
    if (targetLanguage == 'auto') {
      // The model's native ja/en switch takes no concrete source language.
      return sourceLanguage == 'auto';
    }
    if (modelLanguageCode(targetLanguage) == null) return false;
    return sourceLanguage == 'auto' ||
        modelLanguageCode(sourceLanguage) != null;
  }

  @override
  String prompt({
    required String text,
    required String sourceLanguage,
    required String targetLanguage,
    String? form,
    String? context,
    List<PromptTerm> glossary = const [],
    List<PromptExchange> history = const [],
  }) {
    final targetCode = targetLanguage == 'auto'
        ? 'auto'
        : modelLanguageCode(targetLanguage);
    if (targetCode == null) {
      throw ArgumentError('Unsupported target language tag: $targetLanguage');
    }
    String? sourceCode;
    if (sourceLanguage != 'auto') {
      sourceCode = modelLanguageCode(sourceLanguage);
      if (sourceCode == null) {
        throw ArgumentError('Unsupported source language tag: $sourceLanguage');
      }
    }
    return Pfml3Prompt.translation(
      text: text,
      targetLanguage: targetCode,
      sourceLanguage: sourceCode,
      form: form,
      context: context,
      glossary: [
        for (final term in glossary)
          Pfml3Term(source: term.source, target: term.target),
      ],
      history: [
        for (final exchange in history)
          Pfml3Exchange(
            sourceText: exchange.sourceText,
            translation: exchange.translation,
          ),
      ],
    );
  }

  @override
  List<String> get stopStrings => _stopStrings;

  @override
  String parse(String output) {
    var text = output;
    for (final stop in stopStrings) {
      if (text.endsWith(stop)) {
        text = text.substring(0, text.length - stop.length);
      }
    }
    return text.trim();
  }
}
