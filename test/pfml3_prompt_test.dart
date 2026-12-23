import 'package:flutter_test/flutter_test.dart';
import 'package:kotoha/src/pfml3_prompt.dart';

const _header = '<|plamo:bos|><|plamo:tag|>dataset<|plamo:msg|>translation';

void main() {
  group('translation', () {
    test('renders a concrete target with a source language', () {
      expect(
        Pfml3Prompt.translation(
          text: 'こんにちは。',
          targetLanguage: 'en',
          sourceLanguage: 'ja',
        ),
        '$_header<|plamo:tag|>input<|plamo:key|>lang<|plamo:val|>ja'
        '<|plamo:msg|>こんにちは。<|plamo:tag|>output'
        '<|plamo:key|>lang<|plamo:val|>en<|plamo:msg|>',
      );
    });

    test('omits the source language so the model detects it', () {
      expect(
        Pfml3Prompt.translation(text: 'Hello.', targetLanguage: 'ja'),
        '$_header<|plamo:tag|>input<|plamo:msg|>Hello.'
        '<|plamo:tag|>output<|plamo:key|>lang<|plamo:val|>ja<|plamo:msg|>',
      );
    });

    test('renders the native switch for an auto target', () {
      expect(
        Pfml3Prompt.translation(text: 'Hello.', targetLanguage: 'auto'),
        '$_header<|plamo:tag|>input<|plamo:key|>lang<|plamo:val|>ja/en'
        '<|plamo:msg|>Hello.<|plamo:tag|>output<|plamo:msg|>',
      );
    });

    test('renders context, history, glossary, form and the input in order', () {
      expect(
        Pfml3Prompt.translation(
          text: 'Hello.',
          targetLanguage: 'ja',
          sourceLanguage: 'en',
          form: 'polite',
          context: 'A greeting.',
          glossary: const [Pfml3Term(source: 'meeting', target: '会議')],
          history: const [
            Pfml3Exchange(
              sourceText: 'Good morning.',
              translation: 'おはようございます。',
            ),
          ],
        ),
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
          text: 'Hello.',
          targetLanguage: 'auto',
          history: const [
            Pfml3Exchange(sourceText: 'こんにちは。', translation: 'Hello.'),
          ],
        ),
        '$_header<|plamo:tag|>input<|plamo:key|>lang<|plamo:val|>ja/en'
        '<|plamo:msg|>こんにちは。<|plamo:tag|>output<|plamo:msg|>Hello.'
        '<|plamo:tag|>input<|plamo:key|>lang<|plamo:val|>ja/en'
        '<|plamo:msg|>Hello.<|plamo:tag|>output<|plamo:msg|>',
      );
    });

    test('omits an empty context', () {
      expect(
        Pfml3Prompt.translation(
          text: 'Hello.',
          targetLanguage: 'en',
          context: '',
        ),
        Pfml3Prompt.translation(text: 'Hello.', targetLanguage: 'en'),
      );
    });
  });

  group('rejections', () {
    test('rejects empty text but allows an empty context', () {
      expect(
        () => Pfml3Prompt.translation(text: ' \n', targetLanguage: 'en'),
        throwsArgumentError,
      );
      expect(
        Pfml3Prompt.translation(text: 'x', targetLanguage: 'en', context: ''),
        isNotEmpty,
      );
    });

    for (final code in ['en-US', 'EN', 'e', 'zh-Hans', '']) {
      test('rejects language "$code"', () {
        expect(
          () => Pfml3Prompt.translation(text: 'x', targetLanguage: code),
          throwsArgumentError,
        );
      });
    }

    test('rejects a source language with an auto target', () {
      expect(
        () => Pfml3Prompt.translation(
          text: 'x',
          targetLanguage: 'auto',
          sourceLanguage: 'ja',
        ),
        throwsArgumentError,
      );
    });

    test('rejects "auto" as a source language', () {
      expect(
        () => Pfml3Prompt.translation(
          text: 'x',
          targetLanguage: 'en',
          sourceLanguage: 'auto',
        ),
        throwsArgumentError,
      );
    });

    test('form requires a Japanese target and a known value', () {
      expect(
        () => Pfml3Prompt.translation(
          text: 'x',
          targetLanguage: 'en',
          form: 'polite',
        ),
        throwsArgumentError,
      );
      expect(
        () => Pfml3Prompt.translation(
          text: 'x',
          targetLanguage: 'ja',
          form: 'formal',
        ),
        throwsArgumentError,
      );
    });

    final reserved = <String, String Function()>{
      'text': () =>
          Pfml3Prompt.translation(text: 'a<|plamo:x', targetLanguage: 'en'),
      'context': () => Pfml3Prompt.translation(
        text: 'x',
        targetLanguage: 'en',
        context: '<|plamo:x',
      ),
      'glossary': () => Pfml3Prompt.translation(
        text: 'x',
        targetLanguage: 'en',
        glossary: const [Pfml3Term(source: 'a', target: '<|plamo:x')],
      ),
      'history': () => Pfml3Prompt.translation(
        text: 'x',
        targetLanguage: 'en',
        history: const [
          Pfml3Exchange(sourceText: '<|plamo:x', translation: 'y'),
        ],
      ),
    };
    for (final entry in reserved.entries) {
      test('rejects reserved tokens in ${entry.key}', () {
        expect(entry.value, throwsArgumentError);
      });
    }
  });
}
