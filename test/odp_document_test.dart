import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kotoha/odp_document.dart';

const _officeNamespace = 'urn:oasis:names:tc:opendocument:xmlns:office:1.0';
const _textNamespace = 'urn:oasis:names:tc:opendocument:xmlns:text:1.0';
const _tableNamespace = 'urn:oasis:names:tc:opendocument:xmlns:table:1.0';
const _drawNamespace = 'urn:oasis:names:tc:opendocument:xmlns:drawing:1.0';
const _presentationNamespace =
    'urn:oasis:names:tc:opendocument:xmlns:presentation:1.0';

Uint8List _package(
  String contentXml, {
  Map<String, List<int>> extra = const {},
}) {
  final archive = Archive()
    ..addFile(
      ArchiveFile.string(
        'mimetype',
        'application/vnd.oasis.opendocument.presentation',
      ),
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
    ' xmlns:text="$_textNamespace" xmlns:table="$_tableNamespace"'
    ' xmlns:draw="$_drawNamespace"'
    ' xmlns:presentation="$_presentationNamespace">'
    '<office:body><office:presentation>$body</office:presentation>'
    '</office:body></office:document-content>';

void main() {
  group('odpDocumentText', () {
    test('reads slides with shape text, tables and notes', () {
      final bytes = _package(
        _document(
          '<draw:page draw:name="Slide 1">'
          '<draw:frame><draw:text-box><text:p>Title</text:p>'
          '<text:p>Body</text:p></draw:text-box></draw:frame>'
          '<table:table><table:table-row>'
          '<table:table-cell><text:p>a</text:p></table:table-cell>'
          '<table:table-cell><text:p>b</text:p></table:table-cell>'
          '</table:table-row></table:table>'
          '</draw:page>'
          '<draw:page presentation:class="notes">'
          '<draw:frame><draw:text-box><text:p>Speaker note</text:p>'
          '</draw:text-box></draw:frame></draw:page>'
          '<draw:page draw:name="Slide 2">'
          '<draw:frame><draw:text-box><text:p/></draw:text-box></draw:frame>'
          '</draw:page>'
          '<draw:page draw:name="Slide 3">'
          '<draw:frame><draw:text-box>'
          '<text:h text:outline-level="1">Heading</text:h>'
          '<text:list><text:list-item><text:p>item</text:p>'
          '</text:list-item></text:list>'
          '</draw:text-box></draw:frame></draw:page>',
        ),
      );

      expect(
        odpDocumentText(bytes),
        '# Slide 1\nTitle\n\nBody\n\na\tb\n\nSpeaker note\n\n'
        '# Slide 3\n# Heading\n\n- item\n',
      );
    });

    test('returns empty text for an empty presentation', () {
      expect(odpDocumentText(_package(_document(''))), '');
    });

    test('rejects a document without an office:presentation body', () {
      final bytes = _package(
        '<?xml version="1.0" encoding="UTF-8"?>'
        '<office:document-content xmlns:office="$_officeNamespace">'
        '<office:body><office:text/></office:body>'
        '</office:document-content>',
      );

      expect(
        () => odpDocumentText(bytes),
        throwsA(isA<OdpDocumentException>()),
      );
    });

    test('rejects a part over the size limit', () {
      final bytes = _package(_document('<draw:page/>'));

      expect(
        () => odpDocumentText(bytes, maxPartBytes: 16),
        throwsA(isA<OdpDocumentException>()),
      );
    });
  });
}
