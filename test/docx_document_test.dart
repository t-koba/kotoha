import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kotoha/docx_document.dart';

const _wordNamespace =
    'http://schemas.openxmlformats.org/wordprocessingml/2006/main';

Uint8List _package(
  String documentXml, {
  Map<String, List<int>> extra = const {},
}) {
  final archive = Archive();
  archive.addFile(ArchiveFile.string('word/document.xml', documentXml));
  extra.forEach(
    (name, bytes) => archive.addFile(ArchiveFile.bytes(name, bytes)),
  );
  return Uint8List.fromList(ZipEncoder().encode(archive));
}

String _document(String body) =>
    '<?xml version="1.0" encoding="UTF-8"?>'
    '<w:document xmlns:w="$_wordNamespace"><w:body>$body</w:body></w:document>';

String _paragraph(String runs, {String? style, int? outline, int? listLevel}) {
  final properties = StringBuffer('<w:pPr>');
  if (style != null) properties.write('<w:pStyle w:val="$style"/>');
  if (outline != null) properties.write('<w:outlineLvl w:val="$outline"/>');
  if (listLevel != null) {
    properties.write(
      '<w:numPr><w:ilvl w:val="$listLevel"/><w:numId w:val="1"/></w:numPr>',
    );
  }
  properties.write('</w:pPr>');
  return '<w:p>$properties<w:r>$runs</w:r></w:p>';
}

void main() {
  group('docxDocumentText', () {
    test('keeps headings, lists, tabs and line breaks', () {
      final bytes = _package(
        _document(
          _paragraph(
                '<w:t>Hello</w:t><w:tab/><w:t>world</w:t>',
                style: 'Heading2',
              ) +
              _paragraph('<w:t>line one</w:t><w:br/><w:t>line two</w:t>') +
              _paragraph('<w:t>Title text</w:t>', style: 'Title') +
              _paragraph('<w:t>first</w:t>', listLevel: 0) +
              _paragraph('<w:t>second</w:t>', listLevel: 0) +
              _paragraph('<w:t>nested</w:t>', listLevel: 1) +
              _paragraph('<w:t>Outline</w:t>', outline: 2),
        ),
      );

      expect(
        docxDocumentText(bytes),
        '## Hello\tworld\n\n'
        'line one\nline two\n\n'
        '# Title text\n\n'
        '- first\n- second\n  - nested\n\n'
        '### Outline\n',
      );
    });

    test('reads table rows as tab-separated lines', () {
      final bytes = _package(
        _document(
          '<w:tbl>'
          '<w:tr><w:tc><w:p><w:r><w:t>a</w:t></w:r></w:p></w:tc>'
          '<w:tc><w:p><w:r><w:t>b</w:t></w:r></w:p></w:tc></w:tr>'
          '<w:tr><w:tc><w:p><w:r><w:t>c</w:t></w:r></w:p></w:tc>'
          '<w:tc><w:p/></w:tc></w:tr>'
          '</w:tbl>',
        ),
      );

      expect(docxDocumentText(bytes), 'a\tb\nc\n');
    });

    test('skips deleted runs, field instructions and empty paragraphs', () {
      final bytes = _package(
        _document(
          '<w:p><w:r><w:t>keep</w:t></w:r>'
          '<w:del><w:r><w:delText>gone</w:delText></w:r></w:del>'
          '<w:r><w:instrText> PAGE </w:instrText></w:r></w:p>'
          '<w:p><w:r><w:t> </w:t></w:r></w:p>',
        ),
      );

      expect(docxDocumentText(bytes), 'keep\n');
    });

    test('reads paragraphs inside structured document tags', () {
      final bytes = _package(
        _document(
          '<w:sdt><w:sdtContent>'
          '<w:p><w:r><w:t>inside</w:t></w:r></w:p>'
          '</w:sdtContent></w:sdt>',
        ),
      );

      expect(docxDocumentText(bytes), 'inside\n');
    });

    test('rejects a package that is not a zip', () {
      expect(
        () => docxDocumentText(Uint8List.fromList(utf8.encode('not a zip'))),
        throwsA(isA<DocxDocumentException>()),
      );
    });

    test('rejects a zip without the document part', () {
      final archive = Archive()
        ..addFile(ArchiveFile.string('word/styles.xml', '<styles/>'));
      final bytes = Uint8List.fromList(ZipEncoder().encode(archive));

      expect(
        () => docxDocumentText(bytes),
        throwsA(isA<DocxDocumentException>()),
      );
    });

    test('rejects a document part over the size limit', () {
      final bytes = _package(
        _document(_paragraph('<w:t>long enough text</w:t>')),
      );

      expect(
        () => docxDocumentText(bytes, maxPartBytes: 10),
        throwsA(isA<DocxDocumentException>()),
      );
    });

    test('rejects malformed XML and invalid UTF-8', () {
      expect(
        () => docxDocumentText(_package('<w:document><unclosed>')),
        throwsA(isA<DocxDocumentException>()),
      );
      expect(
        () => docxDocumentText(
          _package(
            _document(''),
            extra: {
              'word/document.xml': [0xff, 0xfe],
            },
          ),
        ),
        throwsA(isA<DocxDocumentException>()),
      );
    });
  });
}
