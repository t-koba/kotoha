import 'package:flutter_test/flutter_test.dart';
import 'package:kotoha/csv_translation_segments.dart';

void main() {
  test('splits records into labelled cells', () {
    const source = 'name,value\nA,1\nB,2\n';
    final table = parseCsvStringSegments(source);
    final limited = parseCsvStringSegments(source, maxValues: 2);
    expect(limited.values.map((cell) => cell.value), ['name', 'value', 'A']);
    expect(
      () => parseCsvStringSegments('${source}ragged', maxValues: 2),
      throwsFormatException,
    );
    expect(table.delimiter, ',');
    expect(table.columnCount, 2);
    expect(
      table.values.map(
        (cell) => (cell.row, cell.column, cell.value, cell.header),
      ),
      [
        (1, 1, 'name', 'name'),
        (1, 2, 'value', 'value'),
        (2, 1, 'A', 'name'),
        (2, 2, '1', 'value'),
        (3, 1, 'B', 'name'),
        (3, 2, '2', 'value'),
      ],
    );
  });

  test('decodes quoted fields and records their raw span', () {
    const source = 'k,v\n"a,b","say ""hi"""\n';
    final table = parseCsvStringSegments(source);
    expect(table.values[2].value, 'a,b');
    expect(table.values[3].value, 'say "hi"');
    expect(
      source.substring(table.values[2].start, table.values[2].end),
      '"a,b"',
    );
    expect(
      source.substring(table.values[3].start, table.values[3].end),
      '"say ""hi"""',
    );
  });

  test('prefers a tab when both delimiters occur equally often', () {
    // A TSV file whose cells contain commas: two tabs and two commas outside
    // quotes. Both readings parse as a 2x2 table, so the documented tab-on-tie
    // rule decides, keeping the comma inside the first column's cells.
    final table = parseCsvStringSegments('a,b\tc\nd,e\tf\n');
    expect(table.delimiter, '\t');
    expect(table.columnCount, 2);
    expect(table.values.map((cell) => cell.value), ['a,b', 'c', 'd,e', 'f']);
  });

  test('keeps embedded line breaks inside quoted fields', () {
    final table = parseCsvStringSegments('a,b\r\n"x\r\ny",2\r\n');
    expect(table.values[2].value, 'x\r\ny');
    expect(table.values[3].value, '2');
    expect(table.values[3].row, 2);
  });

  test('apply replaces only translated cells and preserves the rest', () {
    const source = 'k,v\r\n"a,b",keep\r\nc,"d""e"\r\n';
    final table = parseCsvStringSegments(source);
    final rewritten = table.apply({2: 'translated, with comma', 4: 'plain'});
    expect(
      rewritten,
      'k,v\r\n"translated, with comma",keep\r\nplain,"d""e"\r\n',
    );
  });

  test('apply quotes a translation only when it needs quoting', () {
    final table = parseCsvStringSegments('a,b\n');
    expect(table.apply({0: 'simple'}), 'simple,b\n');
    expect(table.apply({0: 'has "quote"'}), '"has ""quote""",b\n');
    expect(table.apply({0: 'tab\tinside'}), 'tab\tinside,b\n');
  });

  test('apply drops the quotes of an untouched value only when asked', () {
    const source = '"quoted",plain\n';
    final table = parseCsvStringSegments(source);
    expect(table.apply({}), source);
    expect(table.apply({1: 'changed'}), '"quoted",changed\n');
    expect(table.apply({0: 'now plain'}), 'now plain,plain\n');
  });

  test('an empty field is a field and blank records are ignored', () {
    final table = parseCsvStringSegments('a,b,\n\n\nc,d,\n');
    expect(table.columnCount, 3);
    expect(table.values.length, 6);
    expect(table.values.last.value, '');
  });

  test('detects tab separated documents and honours an explicit delimiter', () {
    expect(parseCsvStringSegments('a\tb\n1\t2\n').delimiter, '\t');
    expect(parseCsvStringSegments('a\tb\n1\t2\n').columnCount, 2);
    final comma = parseCsvStringSegments('a,b\tc\n', delimiter: ',');
    expect(comma.values.map((cell) => cell.value), ['a', 'b\tc']);
  });

  test('hasSameIdentities ignores formatting but not content', () {
    final plain = parseCsvStringSegments('a,b\n');
    final quoted = parseCsvStringSegments('"a",b\n');
    expect(plain.hasSameIdentities(quoted), isTrue);
    expect(plain.hasSameIdentities(parseCsvStringSegments('a,c\n')), isFalse);
    expect(plain.hasSameIdentities(parseCsvStringSegments('a\n')), isFalse);
  });

  test('encodedLength matches the applied replacement', () {
    final table = parseCsvStringSegments('x,y\n');
    expect(table.encodedLength(0, 'a,b'), 5);
    expect(table.encodedLength(0, 'ab'), 2);
  });

  test('rejects malformed tables', () {
    expect(() => parseCsvStringSegments(''), throwsFormatException);
    expect(() => parseCsvStringSegments('a,b\nc\n'), throwsFormatException);
    expect(() => parseCsvStringSegments('"a\n'), throwsFormatException);
    expect(() => parseCsvStringSegments('a"b,c\n'), throwsFormatException);
    expect(() => parseCsvStringSegments('"a"x,b\n'), throwsFormatException);
    expect(
      () => parseCsvStringSegments('a,b\n', delimiter: ';'),
      throwsArgumentError,
    );
  });
}
