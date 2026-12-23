import 'dart:convert';
import 'dart:typed_data';

import 'package:xml/xml.dart';

import 'src/document_text_lines.dart';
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
  final ZipPackage package;
  try {
    package = ZipPackage.open(bytes, maxPartBytes: maxPartBytes);
  } on FormatException catch (e) {
    throw PptxDocumentException(e.message);
  }
  const presentationPath = 'ppt/presentation.xml';
  final presentation = _xmlPart(package, presentationPath);
  final relationships = _relationships(
    package,
    _relationshipsPath(presentationPath),
  );
  final lines = DocumentTextLines();
  var totalBytes = 0;
  var group = 0;

  void readPart(String path) {
    final part = _part(package, path);
    if (part == null) return;
    totalBytes += part.length;
    if (totalBytes > maxTotalBytes) {
      throw const PptxDocumentException('The presentation is too large.');
    }
    group = _readText(_parse(part, path).rootElement, lines, group);
  }

  for (final slideId in _elements(presentation.rootElement, 'sldId')) {
    final relationshipId = _relationshipId(slideId);
    final slide = relationships
        .where((relationship) => relationship.id == relationshipId)
        .firstOrNull;
    if (slide == null) continue;
    final slidePath = _resolve(presentationPath, slide.target);
    readPart(slidePath);
    for (final relationship in _relationships(
      package,
      _relationshipsPath(slidePath),
    )) {
      if (!relationship.type.endsWith('/notesSlide')) continue;
      readPart(_resolve(slidePath, relationship.target));
    }
  }
  return lines.text;
}

typedef _Relationship = ({String id, String type, String target});

List<_Relationship> _relationships(ZipPackage package, String path) {
  final part = _part(package, path);
  if (part == null) return const [];
  final document = _parse(part, path);
  final relationships = <_Relationship>[];
  for (final element in _elements(document.rootElement, 'Relationship')) {
    final id = element.getAttribute('Id');
    final target = element.getAttribute('Target');
    if (id == null || target == null) continue;
    relationships.add((
      id: id,
      type: element.getAttribute('Type') ?? '',
      target: target,
    ));
  }
  return relationships;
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
        for (final paragraph in _children(child, 'p')) {
          final text = _paragraphText(paragraph);
          if (text.trim().isEmpty) continue;
          lines.add(text, group: 'shape$group');
        }
      case 'tbl':
        for (final row in _children(child, 'tr')) {
          final cells = <String>[];
          for (final cell in _children(row, 'tc')) {
            final texts = <String>[];
            for (final body in _elements(cell, 'txBody')) {
              for (final paragraph in _children(body, 'p')) {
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

XmlDocument _xmlPart(ZipPackage package, String path) {
  final part = _part(package, path);
  if (part == null) throw PptxDocumentException('No $path part.');
  return _parse(part, path);
}

XmlDocument _parse(Uint8List part, String path) {
  final String source;
  try {
    source = utf8.decode(part, allowMalformed: false);
  } on FormatException {
    throw PptxDocumentException('The $path part is not UTF-8.');
  }
  try {
    return XmlDocument.parse(source);
  } on XmlException {
    throw PptxDocumentException('The $path part is not XML.');
  }
}

Uint8List? _part(ZipPackage package, String name) {
  try {
    return package.readPart(name);
  } on FormatException catch (e) {
    throw PptxDocumentException(e.message);
  }
}

/// The relationships part belonging to [path], beside a `_rels` directory.
String _relationshipsPath(String path) {
  final slash = path.lastIndexOf('/');
  final directory = slash < 0 ? '' : path.substring(0, slash + 1);
  return '${directory}_rels/${path.substring(slash + 1)}.rels';
}

/// Resolves a relationship target against the part that declares it.
///
/// Segments are joined decoded, because zip part names are not percent-encoded.
String _resolve(String path, String target) =>
    Uri.parse(path).resolve(target).pathSegments.join('/');

Iterable<XmlElement> _elements(XmlElement root, String name) => root.descendants
    .whereType<XmlElement>()
    .where((element) => element.name.local == name);

Iterable<XmlElement> _children(XmlElement parent, String name) sync* {
  for (final child in parent.children) {
    if (child is XmlElement && child.name.local == name) yield child;
  }
}
