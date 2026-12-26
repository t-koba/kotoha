import 'package:flutter_test/flutter_test.dart';
import 'package:kotoha/xml_translation_segments.dart';
import 'package:xml/xml.dart';

void main() {
  test('collects element text and attribute values with paths', () {
    const source = '''
<catalog>
  <item id="a1" note='first'>
    <name>Apple</name>
    <name>Apricot</name>
  </item>
  <item id="b2"><name>Banana</name></item>
</catalog>''';
    final document = parseXmlStringSegments(source);
    final limited = parseXmlStringSegments(source, maxValues: 3);
    expect(
      limited.values.map((v) => v.label),
      document.values.take(4).map((v) => v.label),
    );
    expect(
      document.values.map(
        (value) => (value.path, value.attribute, value.value, value.label),
      ),
      [
        ('catalog/item', 'id', 'a1', 'catalog/item@id'),
        ('catalog/item', 'note', 'first', 'catalog/item@note'),
        ('catalog/item/name', null, 'Apple', 'catalog/item/name'),
        ('catalog/item/name[2]', null, 'Apricot', 'catalog/item/name[2]'),
        ('catalog/item[2]', 'id', 'b2', 'catalog/item[2]@id'),
        ('catalog/item[2]/name', null, 'Banana', 'catalog/item[2]/name'),
      ],
    );
  });

  test('decodes predefined entities and character references', () {
    const source =
        '<p title="a&amp;b &#65;">x &lt; y &amp; &#x1F34E; &quot;z&quot;</p>';
    final document = parseXmlStringSegments(source);
    expect(document.values.first.value, 'a&b A');
    expect(document.values.last.value, 'x < y & \u{1F34E} "z"');
  });

  test('records raw spans without surrounding whitespace or quotes', () {
    const source = '<r>\n  <v k="1">  text  </v>\n</r>';
    final document = parseXmlStringSegments(source);
    expect(
      source.substring(document.values[0].start, document.values[0].end),
      '1',
    );
    expect(
      source.substring(document.values[1].start, document.values[1].end),
      'text',
    );
  });

  test(
    'skips whitespace-only text and leaves CDATA, comments and PIs alone',
    () {
      const source = '''
<?xml version="1.0"?>
<!DOCTYPE r [<!ELEMENT r ANY>]>
<r><!-- note --><?pi data?>
  <![CDATA[raw & text]]>
  <v>kept</v>
</r>''';
      final document = parseXmlStringSegments(source);
      expect(document.values.map((value) => value.value), ['kept']);
      expect(document.apply({0: 'changed'}), contains('<!-- note -->'));
      expect(
        document.apply({0: 'changed'}),
        contains('<![CDATA[raw & text]]>'),
      );
      expect(document.apply({0: 'changed'}), contains('<?pi data?>'));
    },
  );

  test('applies translations with context-appropriate escaping', () {
    const source = '<r a="x" b=\'y\'><t>one</t><t>two</t></r>';
    final document = parseXmlStringSegments(source);
    final applied = document.apply({0: '&<"\'>', 1: "&<'\"", 2: 'A & B'});
    expect(
      applied,
      '<r a="&amp;&lt;&quot;\'>" b=\'&amp;&lt;&apos;"\'><t>A &amp; B</t><t>two</t></r>',
    );
  });

  test('apply keeps the source byte-for-byte when nothing is translated', () {
    const source = '<r>\n  <v k="1">text</v>\n</r>';
    final document = parseXmlStringSegments(source);
    expect(document.apply(const {}), same(source));
  });

  test('encodedLength matches the length apply writes', () {
    const source = '<r a="&quot;q"><t>x</t></r>';
    final document = parseXmlStringSegments(source);
    for (final translation in [
      '',
      'plain',
      '&<>"\'',
      'multi\nline',
      '\u{1F34E}',
    ]) {
      for (final value in document.values) {
        final applied = document.apply({value.id: translation});
        final expected =
            source.length -
            (value.end - value.start) +
            document.encodedLength(value.id, translation);
        expect(applied.length, expected, reason: '$translation at ${value.id}');
      }
    }
  });

  test('escaped translations reparse to the same decoded values', () {
    const source = '<r a="x" b=\'y\'><t>one</t></r>';
    final document = parseXmlStringSegments(source);
    const translations = [
      '&<>"\'',
      ']]>',
      '<!-- not markup -->',
      'タグ <b> と & 記号',
    ];
    for (final translation in translations) {
      final applied = document.apply({
        for (final value in document.values) value.id: translation,
      });
      final reparsed = parseXmlStringSegments(applied);
      expect(
        reparsed.values.map((value) => value.value),
        document.values.map((_) => translation),
        reason: applied,
      );
    }
  });

  test('identities survive formatting edits but not value changes', () {
    const source = '<r><v k="1">a</v></r>';
    final original = parseXmlStringSegments(source);
    final formatted = parseXmlStringSegments('<r>\n  <v k="1">a</v>\n</r>');
    expect(formatted.hasSameIdentities(original), isTrue);
    expect(
      parseXmlStringSegments('<r><v k="2">a</v></r>')
          .hasSameIdentities(original),
      isFalse,
    );
    expect(
      parseXmlStringSegments('<r><v k="1">b</v></r>')
          .hasSameIdentities(original),
      isFalse,
    );
    expect(
      parseXmlStringSegments('<r><v/><v k="1">a</v></r>')
          .hasSameIdentities(original),
      isFalse,
    );
  });

  test('rejects malformed documents and unresolvable references', () {
    for (final source in [
      '<r><v></r>',
      '<r>&nbsp;</r>',
      '<r>&#x110000;</r>',
      '<r a="1></r>',
      'text',
      '',
    ]) {
      expect(
        () => parseXmlStringSegments(source),
        throwsA(isA<FormatException>()),
        reason: source,
      );
    }
  });

  test('a multiline attribute translation survives normalization', () {
    const source = '<a b="one">t</a>';
    final document = parseXmlStringSegments(source);
    final attribute = document.values.firstWhere(
      (value) => value.attribute != null,
    );
    final rewritten = document.apply({attribute.id: 'x\ny\tz\r'});
    expect(
      XmlDocument.parse(rewritten).rootElement.getAttribute('b'),
      'x\ny\tz\r',
    );
  });

  test('a carriage return in element text survives normalization', () {
    const source = '<a b="one">t</a>';
    final document = parseXmlStringSegments(source);
    final text = document.values.firstWhere((value) => value.attribute == null);
    final rewritten = document.apply({text.id: 'p\rq'});
    expect(XmlDocument.parse(rewritten).rootElement.innerText, 'p\rq');
  });

  test('refuses a character XML cannot represent', () {
    const source = '<a>t</a>';
    final document = parseXmlStringSegments(source);
    final text = document.values.single;
    expect(() => document.apply({text.id: 'bad\u000B'}), throwsStateError);
    expect(
      () => document.encodedLength(text.id, 'bad\u000B'),
      throwsStateError,
    );
    expect(() => document.apply({text.id: 'lone\uD800'}), throwsStateError);
  });
}
