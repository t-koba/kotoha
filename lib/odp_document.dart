import 'dart:typed_data';

import 'src/document_text_lines.dart';
import 'src/ooxml.dart';
import 'src/opendocument.dart';
import 'src/zip_package.dart';

/// Upper bound on the uncompressed size of one part read from an ODP package.
///
/// The import path bounds the compressed file, but a small zip can expand far
/// beyond it, so a part is checked against this limit before and after it is
/// decompressed.
const maxOdpPartBytes = 16 * 1024 * 1024;

/// An ODP package that cannot be read as document text.
///
/// Extends [FormatException] so import callers treat it like any other
/// malformed document and keep the current draft.
class OdpDocumentException extends FormatException {
  const OdpDocumentException(super.message);
}

/// Extracts editable text from an OpenDocument presentation.
///
/// Slides keep their order and each slide with text is introduced by a
/// `# Slide N` heading, numbered by its position in the presentation, so the
/// source outline can navigate it. Shape text, headings, lists and tables are
/// read in tree order, and speaker notes are added after their slide's text.
///
/// Throws [OdpDocumentException] when [bytes] is not a zip package with a
/// readable `content.xml` part no larger than [maxPartBytes], or when that
/// part has no `office:presentation` body.
String odpDocumentText(Uint8List bytes, {int maxPartBytes = maxOdpPartBytes}) {
  try {
    final package = ZipPackage.open(bytes, maxPartBytes: maxPartBytes);
    final content = readXmlPart(package, 'content.xml');
    final presentation = openDocumentBody(content.rootElement, 'presentation');
    final lines = DocumentTextLines();
    var slideNumber = 0;
    var slideText = <String>[];
    var notesText = <String>[];

    void flushSlide() {
      final text = [...slideText, ...notesText].join('\n\n').trim();
      slideText = <String>[];
      notesText = <String>[];
      if (text.isEmpty) return;
      lines.add('# Slide $slideNumber\n$text');
    }

    for (final page in childrenNamed(presentation, 'page')) {
      final pageLines = DocumentTextLines();
      readOpenDocumentBlocks(page, pageLines);
      final text = pageLines.text.trimRight();
      if (openDocumentAttribute(page, 'class') == 'notes') {
        if (slideNumber > 0 && text.trim().isNotEmpty) notesText.add(text);
        continue;
      }
      flushSlide();
      slideNumber++;
      if (text.trim().isNotEmpty) slideText.add(text);
    }
    flushSlide();
    return lines.text;
  } on FormatException catch (e) {
    throw OdpDocumentException(e.message);
  }
}
