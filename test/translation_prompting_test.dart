import 'package:flutter_test/flutter_test.dart';
import 'package:kotoha/src/pfml3_prompt.dart';
import 'package:kotoha/src/translation_prompting.dart';

void main() {
  test('Hy-MT3 names the target language and rejects unknown ones', () {
    const prompting = HyMt3Prompting();
    expect(
      prompting.prompt(
        text: 'Good morning.',
        sourceLanguage: 'en',
        targetLanguage: 'ar',
      ),
      'Translate the following text into Arabic. Note that you should only '
      'output the translated result without any additional explanation:\n\n'
      'Good morning.',
    );
    expect(
      () => prompting.prompt(
        text: 'x',
        sourceLanguage: 'en',
        targetLanguage: 'xx',
      ),
      throwsArgumentError,
    );
  });

  test('PLaMo builds PFML3 and treats auto source as detection', () {
    const prompting = PlamoPrompting();
    expect(
      prompting.prompt(
        text: 'こんにちは。',
        sourceLanguage: 'auto',
        targetLanguage: 'en',
      ),
      Pfml3Prompt.translation(text: 'こんにちは。', targetLanguage: 'en'),
    );
    expect(
      prompting.prompt(
        text: 'Hello.',
        sourceLanguage: 'en',
        targetLanguage: 'ja',
      ),
      contains('<|plamo:key|>lang<|plamo:val|>en'),
    );
  });

  test('PLaMo strips its stop framing and surrounding whitespace', () {
    const prompting = PlamoPrompting();
    expect(prompting.parse('こんにちは。\n<|plamo:tag|>'), 'こんにちは。');
    expect(prompting.parse('Hello.<|plamo:bos|>'), 'Hello.');
    expect(prompting.parse(' Hello. '), 'Hello.');
  });
}
