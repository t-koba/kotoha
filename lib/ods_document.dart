import 'dart:typed_data';

import 'src/document_text_lines.dart';
import 'src/ooxml.dart';
import 'src/opendocument.dart';
import 'src/zip_package.dart';

/// Upper bound on the uncompressed size of one part read from an ODS package.
///
/// The import path bounds the compressed file, but a small zip can expand far
/// beyond it, so a part is checked against this limit before and after it is
/// decompressed.
const maxOdsPartBytes = 16 * 1024 * 1024;

/// An ODS package that cannot be read as document text.
///
/// Extends [FormatException] so import callers treat it like any other
/// malformed document and keep the current draft.
class OdsDocumentException extends FormatException {
  const OdsDocumentException(super.message);
}

/// Extracts editable text from an OpenDocument spreadsheet.
///
/// Each non-empty sheet becomes a `#` heading with its name, followed by its
/// rows as tab-separated lines: a cell's paragraphs are joined by a space and
/// empty cells are skipped. Cells and rows repeated by `table:number-*-repeated`
/// are read once, so merged cells keep their text and trailing empty columns
/// add nothing. Text is read as displayed; formulas, styles, number formats,
/// hidden rows, comments, charts and images are not read.
///
/// Throws [OdsDocumentException] when [bytes] is not a zip package with a
/// readable `content.xml` part no larger than [maxPartBytes], or when that
/// part has no `office:spreadsheet` body.
String odsDocumentText(Uint8List bytes, {int maxPartBytes = maxOdsPartBytes}) {
  try {
    final package = ZipPackage.open(bytes, maxPartBytes: maxPartBytes);
    final content = readXmlPart(package, 'content.xml');
    final spreadsheet = openDocumentBody(content.rootElement, 'spreadsheet');
    final lines = DocumentTextLines();
    for (final table in childrenNamed(spreadsheet, 'table')) {
      final sheetLines = DocumentTextLines();
      readOpenDocumentTable(table, sheetLines);
      final text = sheetLines.text;
      if (text.trim().isEmpty) continue;
      final name = openDocumentAttribute(table, 'name')?.trim();
      if (name != null && name.isNotEmpty) lines.add('# $name');
      lines.add(text);
    }
    return lines.text;
  } on FormatException catch (e) {
    throw OdsDocumentException(e.message);
  }
}
