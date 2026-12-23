import 'dart:typed_data';

import 'package:xml/xml.dart';

import 'src/document_text_lines.dart';
import 'src/ooxml.dart';
import 'src/zip_package.dart';

/// Upper bound on the uncompressed size of one part read from an ODT package.
///
/// The import path bounds the compressed file, but a small zip can expand far
/// beyond it, so a part is checked against this limit before and after it is
/// decompressed.
const maxOdtPartBytes = 16 * 1024 * 1024;

/// Upper bound on the spaces one `text:s` element may expand to.
///
/// Its repeat count is a single attribute value of an untrusted part, so it is
/// bounded before it becomes output.
const _maxSpaceRepeat = 1024;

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
    final body = _firstNamed(content.rootElement, 'body');
    final text = body == null ? null : firstChildElement(body, 'text');
    if (text == null) throw const FormatException('No office:text body.');
    final lines = DocumentTextLines();
    _readBlocks(text, lines);
    return lines.text;
  } on FormatException catch (e) {
    throw OdtDocumentException(e.message);
  }
}

/// The first element named [name] below [root], in document order.
XmlElement? _firstNamed(XmlElement root, String name) {
  for (final element in descendantsNamed(root, name)) {
    return element;
  }
  return null;
}

/// Reads block content, keeping the list nesting depth for paragraphs.
void _readBlocks(XmlElement parent, DocumentTextLines lines, {int? listDepth}) {
  for (final child in parent.children) {
    if (child is! XmlElement) continue;
    switch (child.name.local) {
      case 'h':
        _addHeading(child, lines);
      case 'p':
        _addParagraph(child, lines, listDepth);
      case 'numbered-paragraph':
        _addParagraph(child, lines, 0);
      case 'list':
        _readList(child, lines, depth: (listDepth ?? -1) + 1);
      case 'table':
        _readTable(child, lines);
      case 'section':
      case 'index-body':
        _readBlocks(child, lines, listDepth: listDepth);
      case 'note':
      case 'annotation':
      case 'tracked-changes':
        break;
      default:
        _readBlocks(child, lines, listDepth: listDepth);
    }
  }
}

void _readList(XmlElement list, DocumentTextLines lines, {required int depth}) {
  for (final item in childrenNamed(list, 'list-item')) {
    _readBlocks(item, lines, listDepth: depth);
  }
}

void _addHeading(XmlElement heading, DocumentTextLines lines) {
  final text = _inlineText(heading).trim();
  if (text.isEmpty) return;
  final level = int.tryParse(_attribute(heading, 'outline-level') ?? '') ?? 1;
  lines.add('${'#' * level.clamp(1, 6)} $text');
}

void _addParagraph(
  XmlElement paragraph,
  DocumentTextLines lines,
  int? listDepth,
) {
  final text = _inlineText(paragraph).trim();
  if (text.isEmpty) return;
  if (listDepth == null) {
    lines.add(text);
    return;
  }
  lines.add('${'  ' * listDepth}- $text', group: 'list');
}

void _readTable(XmlElement table, DocumentTextLines lines) {
  for (final child in table.children) {
    if (child is! XmlElement) continue;
    switch (child.name.local) {
      case 'table-row':
        _readTableRow(child, lines);
      case 'table-header-rows':
      case 'table-rows':
      case 'table-row-group':
        _readTable(child, lines);
      default:
        break;
    }
  }
}

void _readTableRow(XmlElement row, DocumentTextLines lines) {
  final cells = <String>[];
  for (final child in row.children) {
    if (child is! XmlElement) continue;
    if (child.name.local != 'table-cell' &&
        child.name.local != 'covered-table-cell') {
      continue;
    }
    final texts = <String>[];
    void collect(XmlElement element) {
      if (element.name.local == 'p' || element.name.local == 'h') {
        final text = _inlineText(element).trim();
        if (text.isNotEmpty) texts.add(text);
        return;
      }
      for (final child in element.children) {
        if (child is XmlElement) collect(child);
      }
    }

    collect(child);
    cells.add(texts.join(' '));
  }
  lines.addRow(cells);
}

String _inlineText(XmlElement element) {
  final buffer = StringBuffer();
  void visit(XmlElement element) {
    for (final node in element.children) {
      if (node is XmlText) {
        buffer.write(node.value);
        continue;
      }
      if (node is! XmlElement) continue;
      switch (node.name.local) {
        case 's':
          final count = int.tryParse(_attribute(node, 'c') ?? '') ?? 1;
          buffer.write(' ' * count.clamp(1, _maxSpaceRepeat));
        case 'tab':
          buffer.write('\t');
        case 'line-break':
          buffer.write('\n');
        case 'note':
        case 'annotation':
        case 'ruby-text':
        case 'bookmark':
        case 'bookmark-start':
        case 'bookmark-end':
        case 'soft-page-break':
        case 'change':
        case 'change-start':
        case 'change-end':
        case 'deletion':
          break;
        default:
          visit(node);
      }
    }
  }

  visit(element);
  return buffer.toString();
}

String? _attribute(XmlElement element, String name) {
  for (final attribute in element.attributes) {
    if (attribute.name.local == name) return attribute.value;
  }
  return null;
}
