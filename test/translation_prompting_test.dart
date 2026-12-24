import 'package:flutter_test/flutter_test.dart';
import 'package:kotoha/execution_plan.dart';
import 'package:kotoha/model_capabilities.dart';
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
  test('PLaMo maps product BCP 47 tags to model codes, rejecting the rest', () {
    expect(PlamoPrompting.modelLanguageCode('en-US'), 'en');
    expect(PlamoPrompting.modelLanguageCode('EN-us'), 'en');
    expect(PlamoPrompting.modelLanguageCode('zh-Hans'), 'zh-hans');
    expect(PlamoPrompting.modelLanguageCode('zh-Hans-CN'), 'zh-hans');
    expect(PlamoPrompting.modelLanguageCode('es-419'), 'es');
    expect(PlamoPrompting.modelLanguageCode('ja-easy'), 'ja-easy');
    expect(PlamoPrompting.modelLanguageCode('en-US-x-priv'), isNull);
    expect(PlamoPrompting.modelLanguageCode('english'), isNull);
    expect(PlamoPrompting.modelLanguageCode('en_US'), isNull);

    const prompting = PlamoPrompting();
    expect(prompting.acceptsLanguagePair('en-US', 'ja'), isTrue);
    expect(prompting.acceptsLanguagePair('auto', 'zh-Hans'), isTrue);
    expect(prompting.acceptsLanguagePair('auto', 'auto'), isTrue);
    expect(prompting.acceptsLanguagePair('en', 'auto'), isFalse);
    expect(prompting.acceptsLanguagePair('en-US-x-priv', 'ja'), isFalse);
    expect(prompting.acceptsLanguagePair('en', 'en-US-x-priv'), isFalse);
  });

  test('a manifest-declared en-US route reaches PLaMo with every option', () {
    final capabilities = DeclaredModelCapabilities(
      modelId: 'plamo-3-translate-0.8b',
      engineId: 'llama.cpp',
      adapterId: 'android-evidence',
      tasks: [
        DeclaredTaskCapability(
          id: 'translation.text',
          inputTypes: ['text'],
          outputTypes: ['translations'],
          sourceLanguages: ['en-us'],
          targetLanguages: ['ja'],
          scripts: [],
          routes: [
            DeclaredRoute(
              source: 'en-US',
              target: 'ja',
              evidence: DeclaredRouteEvidence.provider,
            ),
          ],
        ),
      ],
      requiredCapabilities: [],
      resources: DeclaredResourceNeeds(
        storageBytes: 0,
        peakHostBytes: 0,
        peakAcceleratorBytes: 0,
        basis: 'declared',
        conditions: '',
      ),
    );
    final request = PlanRequest(
      inputType: 'text',
      outputType: 'translations',
      sourceLanguage: 'en-US',
      targetLanguage: 'ja',
      storageBudgetBytes: 0,
      hostBudgetBytes: 0,
      acceleratorBudgetBytes: 0,
    );
    expect(
      evaluateDeclaredEligibility(
        request,
        capabilities,
        'translation.text',
      ).eligible,
      isTrue,
    );

    const prompting = PlamoPrompting();
    expect(
      prompting.acceptsLanguagePair(
        request.sourceLanguage,
        request.targetLanguage,
      ),
      isTrue,
    );
    final glossary = [PromptTerm(source: 'Hello', target: 'こんにちは')];
    final history = [
      PromptExchange(sourceText: 'Good morning.', translation: 'おはようございます。'),
    ];
    expect(
      prompting.prompt(
        text: 'Hello.',
        sourceLanguage: request.sourceLanguage,
        targetLanguage: request.targetLanguage,
        form: 'polite',
        context: 'A greeting.',
        glossary: glossary,
        history: history,
      ),
      Pfml3Prompt.translation(
        text: 'Hello.',
        targetLanguage: 'ja',
        sourceLanguage: 'en',
        form: 'polite',
        context: 'A greeting.',
        glossary: [Pfml3Term(source: 'Hello', target: 'こんにちは')],
        history: [
          Pfml3Exchange(sourceText: 'Good morning.', translation: 'おはようございます。'),
        ],
      ),
    );
  });

  test(
    'Hy-MT3 maps by primary subtag and refuses options it cannot express',
    () {
      const prompting = HyMt3Prompting();
      expect(
        prompting.prompt(
          text: 'x',
          sourceLanguage: 'en',
          targetLanguage: 'ja-JP',
        ),
        contains('Japanese'),
      );
      expect(prompting.acceptsLanguagePair('en', 'ar-EG'), isTrue);
      expect(prompting.acceptsLanguagePair('en', 'fr'), isFalse);
      expect(
        () => prompting.prompt(
          text: 'x',
          sourceLanguage: 'en',
          targetLanguage: 'ja',
          glossary: [PromptTerm(source: 'a', target: 'b')],
        ),
        throwsArgumentError,
      );
      expect(
        () => prompting.prompt(
          text: 'x',
          sourceLanguage: 'en',
          targetLanguage: 'ja',
          context: 'ctx',
        ),
        throwsArgumentError,
      );
    },
  );
}
