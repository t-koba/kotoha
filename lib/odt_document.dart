import 'dart:typed_data';

import 'src/document_text_lines.dart';
import 'src/ooxml.dart';
import 'src/opendocument.dart';
import 'src/zip_package.dart';

/// Upper bound on the uncompressed size of one part read from an ODT package.
///
/// The import path bounds the compressed file, but a small zip can expand far
/// beyond it, so a part is checked against this limit before and after it is
/// decompressed.
const maxOdtPartBytes = 16 * 1024 * 1024;

/// An ODT package that cannot be read as document text.
///
/// Extends [FormatException] so import callers treat it like any other
/// malformed document and keep the current draft.
class OdtDocumentException extends FormatException {
  const OdtDocumentException(super.message);
}

/// Extracts editable text from the body of an OpenDocument text document.
///
/// Body blocks keep their order and become Markdown-like lines: headings
/// become `#` lines from `text:outline-level`, list items `-` items indented by
/// nesting, and table rows tab-separated lines. `text:s`, `text:tab` and
/// `text:line-break` keep their spaces, tabs and line breaks. Footnotes,
/// comments and tracked deletions are not read.
///
/// Throws [OdtDocumentException] when [bytes] is not a zip package with a
/// readable `content.xml` part no larger than [maxPartBytes], or when that
/// part has no `office:text` body.
String odtDocumentText(Uint8List bytes, {int maxPartBytes = maxOdtPartBytes}) {
  try {
    final package = ZipPackage.open(bytes, maxPartBytes: maxPartBytes);
    final content = readXmlPart(package, 'content.xml');
    final text = openDocumentBody(content.rootElement, 'text');
    final lines = DocumentTextLines();
    readOpenDocumentBlocks(text, lines);
    return lines.text;
  } on FormatException catch (e) {
    throw OdtDocumentException(e.message);
  }
}
