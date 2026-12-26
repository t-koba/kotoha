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

  test('source matches are reusable across drafts and directions', () {
    const any = GlossaryTerm(term: 'Kotoha', rendering: 'ことは');
    final inventory = GlossaryInventory.fromSource(const [
      termPair,
      any,
      GlossaryTerm(term: '用語'),
      GlossaryTerm(term: '別', rendering: 'other'),
    ], 'kotohaの用語');
    List<GlossaryTerm> missing(String text, String from, String to) =>
        inventory.missingFrom(text, sourceLanguage: from, targetLanguage: to);
    expect(missing('Draft', 'ja', 'en'), [termPair, any]);
    expect(missing('ことは TERM', 'ja', 'en'), isEmpty);
    expect(missing('Draft', 'en', 'en'), [any]);
    expect(missing('Draft', 'ja', ''), [any]);
    expect(missing('Draft', '', ''), [any]);
  });

  test('overlapping terms retain distinct renderings in glossary order', () {
    final terms = [
      for (final word in [
        'A',
        'Aa',
        'aaa',
        'aa🌸',
        '🌸',
        'a🌸a',
        '🌸aa',
        'aaaa',
      ])
        GlossaryTerm(term: word, rendering: '[$word]'),
    ];
    final inventory = GlossaryInventory.fromSource(terms, 'aaa🌸aa');
    expect(
      inventory.missingFrom(
        '[aa][🌸AA]',
        sourceLanguage: '',
        targetLanguage: '',
      ),
      [terms[0], terms[2], terms[3], terms[4], terms[5]],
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
      GlossaryInventory.fromSource(
        [deTerm],
        'Ein Baum.',
      ).missingFrom('Something', sourceLanguage: 'de-AT', targetLanguage: 'en'),
      [deTerm],
    );
  });

  test('glossary check reads only the bounded prefix', () {
    const term = GlossaryTerm(term: 'Kotoha', rendering: 'ことは');
    final source = '${'x' * maxStructureCheckLength}Kotoha';
    expect(
      GlossaryInventory.fromSource([
        term,
      ], source).missingFrom('nothing', sourceLanguage: '', targetLanguage: ''),
      isEmpty,
    );
  });
}
