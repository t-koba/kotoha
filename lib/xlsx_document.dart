import 'dart:typed_data';

import 'package:xml/xml.dart';

import 'src/document_text_lines.dart';
import 'src/ooxml.dart';
import 'src/zip_package.dart';

/// Upper bound on the uncompressed size of one part read from an XLSX package.
///
/// The import path bounds the compressed file, but a small zip can expand far
/// beyond it, so a part is checked against this limit before and after it is
/// decompressed.
const maxXlsxPartBytes = 16 * 1024 * 1024;

/// Upper bound on the uncompressed bytes read from one XLSX workbook.
///
/// The per-part bound alone would allow many large sheets, so the parts read
/// for the text are also bounded in total.
const maxXlsxTotalBytes = 32 * 1024 * 1024;

/// An XLSX workbook that cannot be read as document text.
///
/// Extends [FormatException] so import callers treat it like any other
/// malformed document and keep the current draft.
class XlsxDocumentException extends FormatException {
  const XlsxDocumentException(super.message);
}

/// Extracts editable text from an XLSX workbook.
///
/// Sheets follow the workbook's own order (not the zip order). Each non-empty
/// sheet becomes a `#` heading with its name, followed by its rows as
/// tab-separated lines; a cell keeps its column position, so an empty cell
/// leaves a gap. Shared and inline strings are read as text, numbers keep their
/// stored literal, formula cells show their cached value (or the formula when
/// no value was stored), and booleans and errors show their displayed value.
/// Styles, number formats, merged ranges, hidden rows, comments, charts and
/// images are not read.
///
/// Throws [XlsxDocumentException] when [bytes] is not a zip package with a
/// readable `xl/workbook.xml` part, or when a part is larger than
/// [maxPartBytes] or the parts read exceed [maxTotalBytes].
String xlsxDocumentText(
  Uint8List bytes, {
  int maxPartBytes = maxXlsxPartBytes,
  int maxTotalBytes = maxXlsxTotalBytes,
}) {
  try {
    final package = ZipPackage.open(bytes, maxPartBytes: maxPartBytes);
    const workbookPath = 'xl/workbook.xml';
    final workbook = readXmlPart(package, workbookPath);
    final relationships = readRelationships(
      package,
      relationshipsPath(workbookPath),
    );
    final lines = DocumentTextLines();
    var totalBytes = 0;

    Uint8List? readPart(String path) {
      final part = partBytes(package, path);
      if (part == null) return null;
      totalBytes += part.length;
      if (totalBytes > maxTotalBytes) {
        throw const FormatException('The workbook is too large.');
      }
      return part;
    }

    final sharedStrings = <String>[];
    final sharedPart = readPart('xl/sharedStrings.xml');
    if (sharedPart != null) {
      final document = parseXmlPart(sharedPart, 'xl/sharedStrings.xml');
      for (final item in descendantsNamed(document.rootElement, 'si')) {
        sharedStrings.add(_richText(item));
      }
    }

    for (final sheet in descendantsNamed(workbook.rootElement, 'sheet')) {
      final relationship = relationships
          .where((entry) => entry.id == relationshipIdOf(sheet))
          .firstOrNull;
      if (relationship == null) continue;
      final path = resolveTarget(workbookPath, relationship.target);
      final part = readPart(path);
      if (part == null) continue;
      final rows = _sheetRows(
        parseXmlPart(part, path).rootElement,
        sharedStrings,
      );
      if (rows.isEmpty) continue;
      lines.add('# ${sheet.getAttribute('name') ?? path}');
      for (final row in rows) {
        lines.addRow(row);
      }
    }
    return lines.text;
  } on FormatException catch (e) {
    throw XlsxDocumentException(e.message);
  }
}

List<List<String>> _sheetRows(XmlElement root, List<String> sharedStrings) {
  final rows = <List<String>>[];
  for (final row in descendantsNamed(root, 'row')) {
    final cells = <String>[];
    for (final cell in childrenNamed(row, 'c')) {
      final text = _cellText(cell, sharedStrings);
      if (text.isEmpty) continue;
      final column = _columnIndex(cell.getAttribute('r'));
      if (column >= 0) {
        while (cells.length < column) {
          cells.add('');
        }
      }
      cells.add(text);
    }
    if (cells.any((cell) => cell.isNotEmpty)) rows.add(cells);
  }
  return rows;
}

/// The text a cell displays, keeping its stored type.
String _cellText(XmlElement cell, List<String> sharedStrings) {
  final type = cell.getAttribute('t') ?? 'n';
  final value = firstChildElement(cell, 'v')?.innerText;
  switch (type) {
    case 's':
      final index = int.tryParse(value ?? '');
      if (index == null || index < 0 || index >= sharedStrings.length) {
        return '';
      }
      return sharedStrings[index];
    case 'inlineStr':
      return _richText(firstChildElement(cell, 'is') ?? cell);
    case 'b':
      return value == '1' ? 'TRUE' : 'FALSE';
    case 'e':
    case 'str':
    case 'd':
      return value ?? '';
  }
  if (value != null) return value;
  final formula = firstChildElement(cell, 'f')?.innerText;
  if (formula != null && formula.isNotEmpty) return '=$formula';
  return '';
}

/// All text runs of a string item or inline string, in order.
///
/// Only the item's own text and its rich-text runs are read: phonetic runs
/// (`rPh`) are reading hints for the source script, not cell text.
String _richText(XmlElement element) {
  final runs = <String>[];
  for (final child in element.childElements) {
    if (child.name.local == 't') {
      runs.add(child.innerText);
    } else if (child.name.local == 'r') {
      for (final text in childrenNamed(child, 't')) {
        runs.add(text.innerText);
      }
    }
  }
  return runs.join();
}

/// The zero-based column of a cell reference such as `AB12`, or -1 when the
/// reference is absent.
int _columnIndex(String? reference) {
  if (reference == null || reference.isEmpty) return -1;
  var index = 0;
  for (final unit in reference.codeUnits) {
    if (unit < 0x41 || unit > 0x5A) break;
    index = index * 26 + unit - 0x40;
  }
  return index - 1;
}
