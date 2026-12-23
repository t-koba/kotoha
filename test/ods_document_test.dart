import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kotoha/ods_document.dart';

const _officeNamespace = 'urn:oasis:names:tc:opendocument:xmlns:office:1.0';
const _textNamespace = 'urn:oasis:names:tc:opendocument:xmlns:text:1.0';
const _tableNamespace = 'urn:oasis:names:tc:opendocument:xmlns:table:1.0';

Uint8List _package(
  String contentXml, {
  Map<String, List<int>> extra = const {},
}) {
  final archive = Archive()
    ..addFile(
      ArchiveFile.string(
        'mimetype',
        'application/vnd.oasis.opendocument.spreadsheet',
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
    ' xmlns:text="$_textNamespace" xmlns:table="$_tableNamespace">'
    '<office:body><office:spreadsheet>$body</office:spreadsheet>'
    '</office:body></office:document-content>';

void main() {
  group('odsDocumentText', () {
    test('reads sheets as headings with tab-separated rows', () {
      final bytes = _package(
        _document(
          '<table:table table:name="Sheet1">'
          '<table:table-column table:number-columns-repeated="2"/>'
          '<table:table-header-rows><table:table-row>'
          '<table:table-cell><text:p>Name</text:p></table:table-cell>'
          '<table:table-cell><text:p>Value</text:p></table:table-cell>'
          '</table:table-row></table:table-header-rows>'
          '<table:table-row>'
          '<table:table-cell><text:p>alpha</text:p></table:table-cell>'
          '<table:table-cell><text:p>1</text:p><text:p>note</text:p>'
          '</table:table-cell>'
          '</table:table-row>'
          '<table:table-row><table:table-cell '
          'table:number-columns-repeated="1022"/></table:table-row>'
          '</table:table>'
          '<table:table table:name="Empty">'
          '<table:table-row><table:table-cell/></table:table-row>'
          '</table:table>'
          '<table:table><table:table-row><table:table-cell>'
          '<text:p>unnamed</text:p></table:table-cell></table:table-row>'
          '</table:table>',
        ),
      );

      expect(
        odsDocumentText(bytes),
        '# Sheet1\n\nName\tValue\nalpha\t1 note\n\nunnamed\n',
      );
    });

    test('keeps an empty middle cell as a column gap', () {
      final bytes = _package(
        _document(
          '<table:table><table:table-row>'
          '<table:table-cell><text:p>a</text:p></table:table-cell>'
          '<table:table-cell/>'
          '<table:table-cell><text:p>c</text:p></table:table-cell>'
          '</table:table-row></table:table>',
        ),
      );

      expect(odsDocumentText(bytes), 'a\t\tc\n');
    });

    test('returns empty text for an empty spreadsheet', () {
      expect(odsDocumentText(_package(_document(''))), '');
    });

    test('rejects a document without an office:spreadsheet body', () {
      final bytes = _package(
        '<?xml version="1.0" encoding="UTF-8"?>'
        '<office:document-content xmlns:office="$_officeNamespace">'
        '<office:body><office:text/></office:body>'
        '</office:document-content>',
      );

      expect(
        () => odsDocumentText(bytes),
        throwsA(isA<OdsDocumentException>()),
      );
    });

    test('rejects a part over the size limit', () {
      final bytes = _package(_document('<table:table/>'));

      expect(
        () => odsDocumentText(bytes, maxPartBytes: 16),
        throwsA(isA<OdsDocumentException>()),
      );
    });
  });
}
