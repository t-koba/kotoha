/// PFML3 prompt construction for the PLaMo 3 Translate route.
///
/// PLaMo 3 Translate is translation-only: it follows no instruction inside the
/// text, so every control the product has - languages, formality, glossary,
/// context and earlier exchanges - is expressed through the structured PFML3
/// elements built here. The elements and their order follow the embedded chat
/// template of the 0.8B artifact (PFN documents PFML3 as the production path).
///
/// The prompt carries no BOS: the runtime tokenizes with the tokenizer's
/// special tokens, which already prepends the vocabulary's BOS exactly once.
abstract final class Pfml3Prompt {
  /// Prefix of every PFML3 control token; user text must not contain it.
  static const String _reserved = '<|plamo:';

  /// Language code the model auto-switches from (Japanese or English).
  static const String autoSourceLanguage = 'ja/en';

  static final _language = RegExp(r'^[a-z]{2,3}(-[a-z]{4})?$');
  static final _blank = RegExp(r'^[ \t\r\n]*$');

  /// Builds a translation prompt ending at the output element.
  ///
  /// [targetLanguage] is a concrete lowercase code (`en`, `ja`, `zh-hans`) or
  /// `auto` for the model's native Japanese/English switch. [sourceLanguage] is
  /// optional for a concrete target (the model detects it) and must be absent
  /// for `auto`. [form] (`polite` or `plain`) requires the target `ja`.
  /// [context] is reference text, [glossary] reference terms and [history]
  /// earlier source/translation exchanges in order.
  static String translation({
    required String text,
    required String targetLanguage,
    String? sourceLanguage,
    String? form,
    String? context,
    List<Pfml3Term> glossary = const [],
    List<Pfml3Exchange> history = const [],
  }) {
    _checkText(text, 'text');
    final auto = targetLanguage == 'auto';
    if (auto) {
      if (sourceLanguage != null) {
        throw ArgumentError.value(
          sourceLanguage,
          'sourceLanguage',
          'requires a concrete targetLanguage',
        );
      }
    } else {
      _checkLanguage(targetLanguage, 'targetLanguage');
      if (sourceLanguage != null) {
        if (sourceLanguage == 'auto') {
          throw ArgumentError.value(
            sourceLanguage,
            'sourceLanguage',
            'omit it to let the model detect the language',
          );
        }
        _checkLanguage(sourceLanguage, 'sourceLanguage');
      }
    }
    if (form != null) {
      if (form != 'polite' && form != 'plain') {
        throw ArgumentError.value(form, 'form', 'must be polite or plain');
      }
      if (targetLanguage != 'ja') {
        throw ArgumentError.value(form, 'form', 'requires targetLanguage "ja"');
      }
    }
    if (context != null) _checkText(context, 'context', allowEmpty: true);
    for (final term in glossary) {
      _checkText(term.source, 'glossary source');
      _checkText(term.target, 'glossary target');
    }
    for (final exchange in history) {
      _checkText(exchange.sourceText, 'history source');
      _checkText(exchange.translation, 'history translation');
    }

    final inputLanguage = auto ? autoSourceLanguage : sourceLanguage;
    final outputLanguage = auto ? null : targetLanguage;
    final buffer = StringBuffer()
      ..write('<|plamo:tag|>dataset<|plamo:msg|>translation');
    if (context != null && context.isNotEmpty) {
      buffer.write('<|plamo:tag|>context<|plamo:msg|>$context');
    }
    for (final exchange in history) {
      buffer.write('<|plamo:tag|>input');
      _writeLanguage(buffer, inputLanguage);
      buffer
        ..write('<|plamo:msg|>')
        ..write(exchange.sourceText)
        ..write('<|plamo:tag|>output');
      _writeLanguage(buffer, outputLanguage);
      buffer.write('<|plamo:msg|>${exchange.translation}');
    }
    if (glossary.isNotEmpty) {
      buffer.write('<|plamo:tag|>glossary');
      for (final term in glossary) {
        buffer
          ..write('<|plamo:index|>')
          ..write(term.source)
          ..write('<|plamo:item|>')
          ..write(term.target);
      }
    }
    buffer.write('<|plamo:tag|>input');
    _writeLanguage(buffer, inputLanguage);
    buffer
      ..write('<|plamo:msg|>')
      ..write(text)
      ..write('<|plamo:tag|>output');
    _writeLanguage(buffer, outputLanguage);
    if (form != null) {
      buffer.write('<|plamo:key|>form<|plamo:val|>$form');
    }
    buffer.write('<|plamo:msg|>');
    return buffer.toString();
  }

  static void _writeLanguage(StringBuffer buffer, String? language) {
    if (language != null) {
      buffer.write('<|plamo:key|>lang<|plamo:val|>$language');
    }
  }

  static void _checkText(String value, String name, {bool allowEmpty = false}) {
    if (!allowEmpty && _blank.hasMatch(value)) {
      throw ArgumentError.value(value, name, 'must not be empty');
    }
    if (value.contains(_reserved)) {
      throw ArgumentError.value(
        value,
        name,
        'must not contain reserved PFML tokens (<|plamo:)',
      );
    }
  }

  static void _checkLanguage(String value, String name) {
    if (!_language.hasMatch(value)) {
      throw ArgumentError.value(
        value,
        name,
        'must be a lowercase language code such as en, ja, zh-hans or ja-easy',
      );
    }
  }
}

/// One glossary term: the source form and its required translation.
final class Pfml3Term {
  const Pfml3Term({required this.source, required this.target});

  final String source;
  final String target;
}

/// One earlier exchange, kept in the order it happened.
final class Pfml3Exchange {
  const Pfml3Exchange({required this.sourceText, required this.translation});

  final String sourceText;
  final String translation;
}
