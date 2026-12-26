import 'package:kotoha/src/translation_prompting.dart';
import 'package:flutter_test/flutter_test.dart';

const _header = '<|plamo:tag|>dataset<|plamo:msg|>translation';

void main() {
  group('translation', () {
    test('renders a concrete target with a source language', () {
      expect(
        Pfml3Prompt.translation(targetLanguage: 'en', sourceLanguage: 'ja')(
          'こんにちは。',
        ),
        '$_header<|plamo:tag|>input<|plamo:key|>lang<|plamo:val|>ja'
        '<|plamo:msg|>こんにちは。<|plamo:tag|>output'
        '<|plamo:key|>lang<|plamo:val|>en<|plamo:msg|>',
      );
    });

    test('omits the source language so the model detects it', () {
      expect(
        Pfml3Prompt.translation(targetLanguage: 'ja')('Hello.'),
        '$_header<|plamo:tag|>input<|plamo:msg|>Hello.'
        '<|plamo:tag|>output<|plamo:key|>lang<|plamo:val|>ja<|plamo:msg|>',
      );
    });

    test('renders the native switch for an auto target', () {
      expect(
        Pfml3Prompt.translation(targetLanguage: 'auto')('Hello.'),
        '$_header<|plamo:tag|>input<|plamo:key|>lang<|plamo:val|>ja/en'
        '<|plamo:msg|>Hello.<|plamo:tag|>output<|plamo:msg|>',
      );
    });

    test('renders context, history, glossary, form and the input in order', () {
      expect(
        Pfml3Prompt.translation(
          targetLanguage: 'ja',
          sourceLanguage: 'en',
          form: 'polite',
          context: 'A greeting.',
          glossary: const [(source: 'meeting', target: '会議')],
          history: const [
            PromptExchange(
              sourceText: 'Good morning.',
              translation: 'おはようございます。',
            ),
          ],
        )('Hello.'),
        '$_header<|plamo:tag|>context<|plamo:msg|>A greeting.'
        '<|plamo:tag|>input<|plamo:key|>lang<|plamo:val|>en'
        '<|plamo:msg|>Good morning.<|plamo:tag|>output'
        '<|plamo:key|>lang<|plamo:val|>ja<|plamo:msg|>おはようございます。'
        '<|plamo:tag|>glossary<|plamo:index|>meeting<|plamo:item|>会議'
        '<|plamo:tag|>input<|plamo:key|>lang<|plamo:val|>en'
        '<|plamo:msg|>Hello.<|plamo:tag|>output'
        '<|plamo:key|>lang<|plamo:val|>ja'
        '<|plamo:key|>form<|plamo:val|>polite<|plamo:msg|>',
      );
    });

    test('auto history carries ja/en on input and no output language', () {
      expect(
        Pfml3Prompt.translation(
          targetLanguage: 'auto',
          history: const [
            PromptExchange(sourceText: 'こんにちは。', translation: 'Hello.'),
          ],
        )('Hello.'),
        '$_header<|plamo:tag|>input<|plamo:key|>lang<|plamo:val|>ja/en'
        '<|plamo:msg|>こんにちは。<|plamo:tag|>output<|plamo:msg|>Hello.'
        '<|plamo:tag|>input<|plamo:key|>lang<|plamo:val|>ja/en'
        '<|plamo:msg|>Hello.<|plamo:tag|>output<|plamo:msg|>',
      );
    });

    test('omits an empty context', () {
      expect(
        Pfml3Prompt.translation(targetLanguage: 'en', context: '')('Hello.'),
        Pfml3Prompt.translation(targetLanguage: 'en')('Hello.'),
      );
    });
  });

  group('rejections', () {
    test('rejects empty text but allows an empty context', () {
      expect(
        () => Pfml3Prompt.translation(targetLanguage: 'en')(' \n'),
        throwsArgumentError,
      );
      expect(
        Pfml3Prompt.translation(targetLanguage: 'en', context: '')('x'),
        isNotEmpty,
      );
    });

    for (final code in ['en-US', 'EN', 'e', 'zh-Hans', '']) {
      test('rejects language "$code"', () {
        expect(
          () => Pfml3Prompt.translation(targetLanguage: code)('x'),
          throwsArgumentError,
        );
      });
    }

    test('rejects a source language with an auto target', () {
      expect(
        () => Pfml3Prompt.translation(
          targetLanguage: 'auto',
          sourceLanguage: 'ja',
        )('x'),
        throwsArgumentError,
      );
    });

    test('rejects "auto" as a source language', () {
      expect(
        () => Pfml3Prompt.translation(
          targetLanguage: 'en',
          sourceLanguage: 'auto',
        )('x'),
        throwsArgumentError,
      );
    });

    test('form requires a Japanese target and a known value', () {
      expect(
        () =>
            Pfml3Prompt.translation(targetLanguage: 'en', form: 'polite')('x'),
        throwsArgumentError,
      );
      expect(
        () =>
            Pfml3Prompt.translation(targetLanguage: 'ja', form: 'formal')('x'),
        throwsArgumentError,
      );
    });

    final reserved = <String, String Function()>{
      'text': () => Pfml3Prompt.translation(targetLanguage: 'en')('a<|plamo:x'),
      'context': () => Pfml3Prompt.translation(
        targetLanguage: 'en',
        context: '<|plamo:x',
      )('x'),
      'glossary': () => Pfml3Prompt.translation(
        targetLanguage: 'en',
        glossary: const [(source: 'a', target: '<|plamo:x')],
      )('x'),
      'history': () => Pfml3Prompt.translation(
        targetLanguage: 'en',
        history: const [
          PromptExchange(sourceText: '<|plamo:x', translation: 'y'),
        ],
      )('x'),
    };
    for (final entry in reserved.entries) {
      test('rejects reserved tokens in ${entry.key}', () {
        expect(entry.value, throwsArgumentError);
      });
    }
  });
}
