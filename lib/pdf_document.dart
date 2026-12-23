import 'dart:typed_data';

import 'package:pdf_document/pdf_document.dart' as pdf;
import 'package:pdf_graphics/pdf_graphics.dart';

/// Upper bound on the pages read from one PDF document.
const maxPdfPages = 500;

/// Upper bound on the characters extracted from one PDF document.
const maxPdfTextLength = 4 * 1024 * 1024;

/// A PDF that cannot be read as document text.
///
/// Extends [FormatException] so import callers treat it like any other
/// malformed document and keep the current draft.
class PdfDocumentException extends FormatException {
  const PdfDocumentException(super.message);
}

/// Extracts editable text from a PDF document.
///
/// Pages are read in document order, each page's text in the engine's reading
/// order. A page with text is introduced by a `# Page N` heading so the source
/// can be compared with the translation; pages without extractable text are
/// skipped. Images, annotations and form fields are not read.
///
/// Throws [PdfDocumentException] when [bytes] is not a readable PDF (an
/// encrypted document without its password included), or when the document
/// exceeds [maxPages] or [maxLength].
String pdfDocumentText(
  Uint8List bytes, {
  int maxPages = maxPdfPages,
  int maxLength = maxPdfTextLength,
}) {
  try {
    final document = pdf.PdfDocument.open(bytes);
    if (document.pageCount > maxPages) {
      throw const PdfDocumentException('The PDF document has too many pages.');
    }
    final pages = <String>[];
    var length = 0;
    for (var index = 0; index < document.pageCount; index++) {
      final text = PdfTextExtractor.extract(document, index).text.trim();
      if (text.isEmpty) continue;
      length += text.length;
      if (length > maxLength) {
        throw const PdfDocumentException('The PDF document is too large.');
      }
      pages.add('# Page ${index + 1}\n$text');
    }
    return pages.join('\n\n');
  } on PdfDocumentException {
    rethrow;
  } on Object {
    // The engine reads untrusted bytes; any failure keeps the draft intact.
    throw const PdfDocumentException('The PDF document could not be read.');
  }
}
