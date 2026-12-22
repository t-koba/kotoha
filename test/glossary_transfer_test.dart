import 'package:flutter_test/flutter_test.dart';
import 'package:kotoha/glossary_transfer.dart';
import 'package:kotoha/workspace.dart';

void main() {
  test('a formatted glossary parses back to the same terms', () {
    const terms = [
      GlossaryTerm(
        term: '用語',
        rendering: 'term',
        sourceLanguage: 'ja',
        targetLanguage: 'en',
      ),
      GlossaryTerm(
        term: 'tab\there',
        rendering: 'line\nbreak',
        sourceLanguage: 'a\\b',
      ),
      GlossaryTerm(term: 'plain'),
    ];
    final parsed = parseGlossaryTsv(formatGlossaryTsv(terms));
    expect(parsed.terms, terms);
    expect(parsed.invalidLines, isEmpty);
    expect(formatGlossaryTsv(const []), glossaryTsvHeader);
    expect(parseGlossaryTsv(glossaryTsvHeader).terms, isEmpty);
  });

  test('parsing reads variable columns and trims each field', () {
    final parsed = parseGlossaryTsv(
      '\r\n'
      '  Kotoha \t ことは  \r\n'
      'term\tterm\tja\ttarget',
    );
    expect(parsed.terms, const [
      GlossaryTerm(term: 'Kotoha', rendering: 'ことは'),
      GlossaryTerm(
        term: 'term',
        rendering: 'term',
        sourceLanguage: 'ja',
        targetLanguage: 'target',
      ),
    ]);
    expect(parsed.invalidLines, isEmpty);
  });

  test('parsing reports unreadable lines by number', () {
    final parsed = parseGlossaryTsv(
      'ok\n'
      '\n'
      'five\tcolumns\tare\ttoo\tmany\n'
      '\tstill a field\n'
      '\t \n'
      'also fine',
    );
    expect(parsed.terms.map((term) => term.term), ['ok', 'also fine']);
    expect(parsed.invalidLines, [3, 4]);
  });

  test('parsing keeps exact duplicates once and distinct terms apart', () {
    final parsed = parseGlossaryTsv(
      'term\trendering\n'
      'term\trendering\n'
      'term\tother rendering',
    );
    expect(parsed.terms, const [
      GlossaryTerm(term: 'term', rendering: 'rendering'),
      GlossaryTerm(term: 'term', rendering: 'other rendering'),
    ]);
  });

  test('unknown escapes keep their backslash', () {
    final parsed = parseGlossaryTsv(r'back\xslash');
    expect(parsed.terms.single.term, r'back\xslash');
  });
}
