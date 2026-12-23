import 'dart:typed_data';

import 'package:xml/xml.dart';

import 'src/document_text_lines.dart';
import 'src/ooxml.dart';
import 'src/zip_package.dart';

/// Upper bound on the uncompressed size of one part read from a PPTX package.
///
/// The import path bounds the compressed file, but a small zip can expand far
/// beyond it, so a part is checked against this limit before and after it is
/// decompressed.
const maxPptxPartBytes = 16 * 1024 * 1024;

/// Upper bound on the uncompressed bytes read from one PPTX presentation.
///
/// The per-part bound alone would allow many large slides, so the parts read
/// for the text are also bounded in total.
const maxPptxTotalBytes = 32 * 1024 * 1024;

/// A PPTX package that cannot be read as document text.
///
/// Extends [FormatException] so import callers treat it like any other
/// malformed document and keep the current draft.
class PptxDocumentException extends FormatException {
  const PptxDocumentException(super.message);
}

/// Extracts editable text from a PPTX presentation.
///
/// Slides follow the presentation's own slide order (not the zip order), and
/// each slide's shapes are read in tree order: paragraphs become lines, and
/// table rows become tab-separated lines. A shape's paragraphs stay together
/// and shapes are separated by a blank line. Speaker notes, when present, are
/// added after their slide's text. Slide numbers and other fields are not
/// author text and are skipped; images, charts and layout geometry are not
/// read.
///
/// Throws [PptxDocumentException] when [bytes] is not a zip package with a
/// readable `ppt/presentation.xml` part, or when a part is larger than
/// [maxPartBytes] or the parts read exceed [maxTotalBytes].
String pptxDocumentText(
  Uint8List bytes, {
  int maxPartBytes = maxPptxPartBytes,
  int maxTotalBytes = maxPptxTotalBytes,
}) {
  try {
    final package = ZipPackage.open(bytes, maxPartBytes: maxPartBytes);
    const presentationPath = 'ppt/presentation.xml';
    final presentation = readXmlPart(package, presentationPath);
    final relationships = readRelationships(
      package,
      relationshipsPath(presentationPath),
    );
    final lines = DocumentTextLines();
    var totalBytes = 0;
    var group = 0;

    void readPart(String path) {
      final part = partBytes(package, path);
      if (part == null) return;
      totalBytes += part.length;
      if (totalBytes > maxTotalBytes) {
        throw const PptxDocumentException('The presentation is too large.');
      }
      group = _readText(parseXmlPart(part, path).rootElement, lines, group);
    }

    for (final slideId in descendantsNamed(presentation.rootElement, 'sldId')) {
      final relationshipId = _relationshipId(slideId);
      final slide = relationships
          .where((relationship) => relationship.id == relationshipId)
          .firstOrNull;
      if (slide == null) continue;
      final slidePath = resolveTarget(presentationPath, slide.target);
      readPart(slidePath);
      for (final relationship in readRelationships(
        package,
        relationshipsPath(slidePath),
      )) {
        if (!relationship.type.endsWith('/notesSlide')) continue;
        readPart(resolveTarget(slidePath, relationship.target));
      }
    }
    return lines.text;
  } on FormatException catch (e) {
    throw PptxDocumentException(e.message);
  }
}

/// The `r:id` of a slide reference, not the plain `id` of the slide entry.
String? _relationshipId(XmlElement element) {
  for (final attribute in element.attributes) {
    if (attribute.name.local == 'id' && attribute.name.prefix == 'r') {
      return attribute.value;
    }
  }
  return null;
}

/// Reads the text bodies and tables under [parent] in tree order.
///
/// Returns the next shape group number: each text body is one group so its
/// paragraphs stay together while separate shapes are separated.
int _readText(XmlElement parent, DocumentTextLines lines, int group) {
  for (final child in parent.children) {
    if (child is! XmlElement) continue;
    switch (child.name.local) {
      case 'txBody':
        group++;
        for (final paragraph in childrenNamed(child, 'p')) {
          final text = _paragraphText(paragraph);
          if (text.trim().isEmpty) continue;
          lines.add(text, group: 'shape$group');
        }
      case 'tbl':
        for (final row in childrenNamed(child, 'tr')) {
          final cells = <String>[];
          for (final cell in childrenNamed(row, 'tc')) {
            final texts = <String>[];
            for (final body in descendantsNamed(cell, 'txBody')) {
              for (final paragraph in childrenNamed(body, 'p')) {
                final text = _paragraphText(paragraph).trim();
                if (text.isNotEmpty) texts.add(text);
              }
            }
            cells.add(texts.join(' '));
          }
          lines.addRow(cells);
        }
      default:
        group = _readText(child, lines, group);
    }
  }
  return group;
}

String _paragraphText(XmlElement paragraph) {
  final buffer = StringBuffer();
  void visit(XmlElement element) {
    switch (element.name.local) {
      case 'pPr':
      case 'rPr':
      case 'endParaRPr':
      // Fields carry generated values such as the slide number, not text the
      // author wrote.
      case 'fld':
        return;
      case 't':
        buffer.write(element.innerText);
      case 'br':
        buffer.write('\n');
      case 'tab':
        buffer.write('\t');
      default:
        for (final child in element.children) {
          if (child is XmlElement) visit(child);
        }
    }
  }

  visit(paragraph);
  return buffer.toString();
}
