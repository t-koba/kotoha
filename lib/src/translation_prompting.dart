import 'pfml3_prompt.dart';

/// Model-specific prompt construction and output handling for a translation
/// route.
///
/// The runtime contract is shared - a UTF-8 prompt, the source text and both
/// language tags - but each model family phrases its prompt differently and
/// frames its output differently, which is what an implementation owns. The
/// runtime adapter named by `ModelCapability.adapterId` is a different concern.
abstract interface class TranslationPrompting {
  /// The prompt for [text], from [sourceLanguage] into [targetLanguage].
  ///
  /// `auto` asks the model to detect the source language, or selects a
  /// model's native target switch where one exists.
  String prompt({
    required String text,
    required String sourceLanguage,
    required String targetLanguage,
  });

  /// The model's raw output as the text a user sees.
  String parse(String output);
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
  String prompt({
    required String text,
    required String sourceLanguage,
    required String targetLanguage,
  }) {
    final target = _targetNames[targetLanguage];
    if (target == null) {
      throw ArgumentError('Unsupported evidence target language');
    }
    return 'Translate the following text into $target. Note that you should only '
        'output the translated result without any additional explanation:\n\n$text';
  }

  @override
  String parse(String output) => output;
}

/// PLaMo 3 Translate's PFML3 prompt and output framing.
final class PlamoPrompting implements TranslationPrompting {
  const PlamoPrompting();

  /// Tokens the model stops on; a runtime should pass them as stop strings.
  static const stopStrings = ['<|plamo:tag|>', '<|plamo:bos|>'];

  @override
  String prompt({
    required String text,
    required String sourceLanguage,
    required String targetLanguage,
  }) => Pfml3Prompt.translation(
    text: text,
    targetLanguage: targetLanguage,
    sourceLanguage: sourceLanguage == 'auto' ? null : sourceLanguage,
  );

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
