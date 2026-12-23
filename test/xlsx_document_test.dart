import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kotoha/xlsx_document.dart';

Uint8List _package(Map<String, String> parts) {
  final archive = Archive();
  parts.forEach(
    (name, content) => archive.addFile(ArchiveFile.string(name, content)),
  );
  return Uint8List.fromList(ZipEncoder().encode(archive));
}

const _namespaces =
    'xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" '
    'xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships"';

const _workbook =
    '<?xml version="1.0"?><workbook $_namespaces><sheets>'
    '<sheet name="Second" sheetId="1" r:id="rId2"/>'
    '<sheet name="First" sheetId="2" r:id="rId1"/>'
    '</sheets></workbook>';

const _workbookRelationships =
    '<?xml version="1.0"?>'
    '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
    '<Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet" Target="worksheets/sheet1.xml"/>'
    '<Relationship Id="rId2" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet" Target="worksheets/sheet2.xml"/>'
    '</Relationships>';

const _sharedStrings =
    '<?xml version="1.0"?><sst $_namespaces>'
    '<si><t>Name</t></si>'
    '<si><r><t>Co</t></r><r><t>unt</t></r></si>'
    '<si><t>apple</t></si></sst>';

String _sheet(String rows) =>
    '<?xml version="1.0"?><worksheet $_namespaces>'
    '<sheetData>$rows</sheetData></worksheet>';

void main() {
  group('xlsxDocumentText', () {
    test('reads sheets in workbook order with rows, gaps and cell types', () {
      final bytes = _package({
        'xl/workbook.xml': _workbook,
        'xl/_rels/workbook.xml.rels': _workbookRelationships,
        'xl/sharedStrings.xml': _sharedStrings,
        'xl/worksheets/sheet1.xml': _sheet(
          '<row r="1"><c r="A1" t="s"><v>0</v></c>'
          '<c r="B1" t="s"><v>1</v></c></row>'
          '<row r="2"><c r="A2" t="s"><v>2</v></c><c r="C2"><v>42</v></c>'
          '<c r="D2" t="inlineStr"><is><t>pear</t></is></c>'
          '<c r="E2" t="b"><v>1</v></c>'
          '<c r="F2"><f>SUM(A1:A2)</f><v>100</v></c>'
          '<c r="G2"><f>NOW()</f></c></row>',
        ),
        'xl/worksheets/sheet2.xml': _sheet(
          '<row r="1"><c r="A1" t="inlineStr"><is><t>Second sheet</t></is></c></row>',
        ),
      });

      expect(
        xlsxDocumentText(bytes),
        '# Second\n\nSecond sheet\n\n# First\n\n'
        'Name\tCount\napple\t\t42\tpear\tTRUE\t100\t=NOW()\n',
      );
    });

    test('skips phonetic runs in shared and inline strings', () {
      final bytes = _package({
        'xl/workbook.xml': _workbook,
        'xl/_rels/workbook.xml.rels': _workbookRelationships,
        'xl/sharedStrings.xml':
            '<?xml version="1.0"?><sst $_namespaces>'
            '<si><t>漢字</t><rPh sb="0" eb="2"><t>かんじ</t></rPh></si>'
            '<si><r><t>読</t></r><rPh sb="0" eb="1"><t>よ</t></rPh>'
            '<r><t>み</t></r></si></sst>',
        'xl/worksheets/sheet1.xml': _sheet(
          '<row r="1"><c r="A1" t="s"><v>0</v></c><c r="B1" t="s"><v>1</v></c>'
          '<c r="C1" t="inlineStr"><is><t>東京</t>'
          '<rPh sb="0" eb="2"><t>とうきょう</t></rPh></is></c></row>',
        ),
        'xl/worksheets/sheet2.xml': _sheet(''),
      });

      expect(xlsxDocumentText(bytes), '# First\n\n漢字\t読み\t東京\n');
    });

    test('a workbook without cell text has no text', () {
      final bytes = _package({
        'xl/workbook.xml': _workbook,
        'xl/_rels/workbook.xml.rels': _workbookRelationships,
        'xl/worksheets/sheet1.xml': _sheet(''),
        'xl/worksheets/sheet2.xml': _sheet('<row r="1"><c r="A1"/></row>'),
      });

      expect(xlsxDocumentText(bytes), '');
    });

    test('bounds the total bytes read', () {
      final bytes = _package({
        'xl/workbook.xml': _workbook,
        'xl/_rels/workbook.xml.rels': _workbookRelationships,
        'xl/sharedStrings.xml': _sharedStrings,
        'xl/worksheets/sheet1.xml': _sheet(
          '<row r="1"><c r="A1" t="inlineStr"><is><t>${'x' * 100}</t></is></c></row>',
        ),
        'xl/worksheets/sheet2.xml': _sheet(
          '<row r="1"><c r="A1" t="inlineStr"><is><t>${'y' * 100}</t></is></c></row>',
        ),
      });

      expect(
        () => xlsxDocumentText(bytes, maxTotalBytes: 150),
        throwsA(isA<XlsxDocumentException>()),
      );
    });

    test('fails clearly for unreadable packages', () {
      expect(
        () => xlsxDocumentText(Uint8List.fromList(utf8.encode('not a zip'))),
        throwsA(isA<XlsxDocumentException>()),
      );
      expect(
        () => xlsxDocumentText(_package({'readme.txt': 'x'})),
        throwsA(isA<XlsxDocumentException>()),
      );
      final oversized = _package({
        'xl/workbook.xml': _workbook,
        'xl/_rels/workbook.xml.rels': _workbookRelationships,
        'xl/worksheets/sheet1.xml': _sheet(
          '<row r="1"><c r="A1" t="inlineStr"><is><t>${'x' * 1000}</t></is></c></row>',
        ),
      });
      expect(
        () => xlsxDocumentText(oversized, maxPartBytes: 800),
        throwsA(isA<XlsxDocumentException>()),
      );
    });
  });
}
