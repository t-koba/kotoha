import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kotoha/odt_document.dart';

const _officeNamespace = 'urn:oasis:names:tc:opendocument:xmlns:office:1.0';
const _textNamespace = 'urn:oasis:names:tc:opendocument:xmlns:text:1.0';
const _tableNamespace = 'urn:oasis:names:tc:opendocument:xmlns:table:1.0';

Uint8List _package(
  String contentXml, {
  Map<String, List<int>> extra = const {},
}) {
  final archive = Archive()
    ..addFile(
      ArchiveFile.string('mimetype', 'application/vnd.oasis.opendocument.text'),
    )
    ..addFile(ArchiveFile.string('content.xml', contentXml));
  extra.forEach(
    (name, bytes) => archive.addFile(ArchiveFile.bytes(name, bytes)),
  );
  return Uint8List.fromList(ZipEncoder().encode(archive));
}

String _document(String body) =>
    '<?xml version="1.0" encoding="UTF-8"?>'
    '<office:document-content xmlns:office="$_officeNamespace"'
    ' xmlns:text="$_textNamespace" xmlns:table="$_tableNamespace">'
    '<office:body><office:text>$body</office:text></office:body>'
    '</office:document-content>';

void main() {
  group('odtDocumentText', () {
    test('keeps headings, paragraphs, lists, tabs, breaks and spaces', () {
      final bytes = _package(
        _document(
          '<text:h text:outline-level="2">Heading</text:h>'
          '<text:p>Hello<text:tab/>world<text:line-break/>next</text:p>'
          '<text:list>'
          '<text:list-item><text:p>first</text:p></text:list-item>'
          '<text:list-item><text:p>second</text:p>'
          '<text:list><text:list-item><text:p>nested</text:p>'
          '</text:list-item></text:list>'
          '</text:list-item>'
          '</text:list>'
          '<text:p>a<text:s text:c="3"/>b<text:s/>c</text:p>',
        ),
      );

      expect(
        odtDocumentText(bytes),
        '## Heading\n\n'
        'Hello\tworld\nnext\n\n'
        '- first\n- second\n  - nested\n\n'
        'a   b c\n',
      );
    });

    test('reads table rows as tab-separated lines', () {
      final bytes = _package(
        _document(
          '<table:table>'
          '<table:table-row>'
          '<table:table-cell><text:p>a</text:p></table:table-cell>'
          '<table:table-cell><text:p>b</text:p><text:p>c</text:p>'
          '</table:table-cell>'
          '</table:table-row>'
          '<table:table-row>'
          '<table:table-cell><text:p>d</text:p></table:table-cell>'
          '<table:table-cell><text:p/></table:table-cell>'
          '</table:table-row>'
          '</table:table>',
        ),
      );

      expect(odtDocumentText(bytes), 'a\tb c\nd\n');
    });

    test('skips notes, comments and tracked deletions', () {
      final bytes = _package(
        _document(
          '<text:p>keep<text:note><text:note-citation>1</text:note-citation>'
          '<text:note-body><text:p>note body</text:p></text:note-body>'
          '</text:note> end</text:p>'
          '<text:p>before<office:annotation><text:p>comment</text:p>'
          '</office:annotation>after</text:p>'
          '<text:tracked-changes><text:changed-region>'
          '<text:deletion><text:p>gone</text:p></text:deletion>'
          '</text:changed-region></text:tracked-changes>',
        ),
      );

      expect(odtDocumentText(bytes), 'keep end\n\nbeforeafter\n');
    });

    test('reads sections and keeps ruby base text only', () {
      final bytes = _package(
        _document(
          '<text:section><text:p>'
          '漢<text:ruby><text:ruby-base>字</text:ruby-base>'
          '<text:ruby-text>じ</text:ruby-text></text:ruby>'
          '</text:p></text:section>',
        ),
      );

      expect(odtDocumentText(bytes), '漢字\n');
    });

    test('returns empty text for an empty body', () {
      expect(odtDocumentText(_package(_document(''))), '');
    });

    test('rejects a package without content.xml', () {
      final archive = Archive()
        ..addFile(ArchiveFile.string('mimetype', 'text/plain'));
      final bytes = Uint8List.fromList(ZipEncoder().encode(archive));

      expect(
        () => odtDocumentText(bytes),
        throwsA(isA<OdtDocumentException>()),
      );
    });

    test('rejects a document without an office:text body', () {
      final bytes = _package(
        '<?xml version="1.0" encoding="UTF-8"?>'
        '<office:document-content xmlns:office="$_officeNamespace">'
        '<office:body><office:presentation/></office:body>'
        '</office:document-content>',
      );

      expect(
        () => odtDocumentText(bytes),
        throwsA(isA<OdtDocumentException>()),
      );
    });

    test('rejects a part over the size limit', () {
      final bytes = _package(_document('<text:p>text</text:p>'));

      expect(
        () => odtDocumentText(bytes, maxPartBytes: 16),
        throwsA(isA<OdtDocumentException>()),
      );
    });

    test('rejects bytes that are not a zip package', () {
      expect(
        () => odtDocumentText(Uint8List.fromList([1, 2, 3, 4])),
        throwsA(isA<OdtDocumentException>()),
      );
    });
  });
}
