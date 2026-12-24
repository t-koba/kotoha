import 'package:flutter_test/flutter_test.dart';
import 'package:kotoha/document_review_flags.dart' show maxStructureCheckLength;
import 'package:kotoha/glossary_check.dart';
import 'package:kotoha/workspace.dart';

void main() {
  const termPair = GlossaryTerm(
    term: '用語',
    rendering: 'term',
    sourceLanguage: 'ja',
    targetLanguage: 'en',
  );

  test('glossary check reports a term whose rendering is absent', () {
    expect(
      missingGlossaryRenderings(
        [termPair],
        'この用語を使う',
        'Use this word',
        sourceLanguage: 'ja',
        targetLanguage: 'en',
      ),
      [termPair],
    );
    expect(
      missingGlossaryRenderings(
        [termPair],
        'この用語を使う',
        'Use this term',
        sourceLanguage: 'ja',
        targetLanguage: 'en',
      ),
      isEmpty,
    );
  });

  test('glossary check ignores terms outside the source or without a '
      'rendering', () {
    const bare = GlossaryTerm(term: '用語');
    expect(
      missingGlossaryRenderings(
        [termPair],
        '別の文章',
        'Another text',
        sourceLanguage: 'ja',
        targetLanguage: 'en',
      ),
      isEmpty,
    );
    expect(
      missingGlossaryRenderings(
        [bare],
        'この用語',
        'This word',
        sourceLanguage: 'ja',
        targetLanguage: 'en',
      ),
      isEmpty,
    );
  });

  test('glossary check filters by declared direction', () {
    expect(
      missingGlossaryRenderings(
        [termPair],
        'この用語',
        'Use this word',
        sourceLanguage: 'en',
        targetLanguage: 'en',
      ),
      isEmpty,
    );
    expect(
      missingGlossaryRenderings(
        [termPair],
        'この用語',
        'Use this word',
        sourceLanguage: 'ja',
        targetLanguage: '',
      ),
      isEmpty,
    );
    const anyDirection = GlossaryTerm(term: '用語', rendering: 'term');
    expect(
      missingGlossaryRenderings(
        [anyDirection],
        'この用語',
        'anything',
        sourceLanguage: '',
        targetLanguage: '',
      ),
      [anyDirection],
    );
  });

  test('glossary check matches term and rendering case-insensitively', () {
    const term = GlossaryTerm(term: 'Kotoha', rendering: 'ことは');
    expect(
      missingGlossaryRenderings(
        [term],
        'kotoha works',
        'It works',
        sourceLanguage: '',
        targetLanguage: '',
      ),
      [term],
    );
    expect(
      missingGlossaryRenderings(
        [term],
        'kotoha works',
        'ことは works',
        sourceLanguage: '',
        targetLanguage: '',
      ),
      isEmpty,
    );
  });

  test('glossary applicability is the shared prompt/hint predicate', () {
    expect(glossaryTermApplies('de', 'de-AT'), isTrue);
    expect(glossaryTermApplies('DE', 'de'), isTrue);
    expect(glossaryTermApplies('zh-Hans', 'zh-Hant'), isFalse);
    expect(glossaryTermApplies('zh-Hans', 'zh-Hans-CN'), isTrue);
    expect(glossaryTermApplies('', 'ar'), isTrue);
    expect(glossaryTermApplies('de', ''), isFalse);
    expect(glossaryTermApplies('not a tag!', 'de'), isFalse);
    const deTerm = GlossaryTerm(
      term: 'Baum',
      rendering: 'tree',
      sourceLanguage: 'de',
      targetLanguage: 'en',
    );
    expect(
      missingGlossaryRenderings(
        [deTerm],
        'Ein Baum.',
        'Something',
        sourceLanguage: 'de-AT',
        targetLanguage: 'en',
      ),
      [deTerm],
    );
  });

  test('glossary check reads only the bounded prefix', () {
    const term = GlossaryTerm(term: 'Kotoha', rendering: 'ことは');
    final source = '${'x' * maxStructureCheckLength}Kotoha';
    expect(
      missingGlossaryRenderings(
        [term],
        source,
        'nothing',
        sourceLanguage: '',
        targetLanguage: '',
      ),
      isEmpty,
    );
  });
}
