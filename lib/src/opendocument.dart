import 'package:xml/xml.dart';

import 'document_text_lines.dart';
import 'ooxml.dart';

// Helpers shared by the OpenDocument readers (ODT, ODS, ODP). Each reader
// keeps its own exception type and wraps the [FormatException]s raised here at
// its entry point, so callers see one document-specific failure type.

/// The `office:<name>` body of an OpenDocument content part.
///
/// Throws a [FormatException] when the part has no such body.
XmlElement openDocumentBody(XmlElement content, String name) {
  for (final body in descendantsNamed(content, 'body')) {
    final element = firstChildElement(body, name);
    if (element != null) return element;
  }
  throw FormatException('No office:$name body.');
}

/// Reads block content under [parent], keeping the list nesting depth for
/// paragraphs.
void readOpenDocumentBlocks(
  XmlElement parent,
  DocumentTextLines lines, {
  int? listDepth,
}) {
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
        readOpenDocumentTable(child, lines);
      case 'section':
      case 'index-body':
        readOpenDocumentBlocks(child, lines, listDepth: listDepth);
      case 'note':
      case 'annotation':
      case 'tracked-changes':
        break;
      default:
        readOpenDocumentBlocks(child, lines, listDepth: listDepth);
    }
  }
}

void _readList(XmlElement list, DocumentTextLines lines, {required int depth}) {
  for (final item in childrenNamed(list, 'list-item')) {
    readOpenDocumentBlocks(item, lines, listDepth: depth);
  }
}

void _addHeading(XmlElement heading, DocumentTextLines lines) {
  final text = openDocumentInlineText(heading).trim();
  if (text.isEmpty) return;
  final level =
      int.tryParse(openDocumentAttribute(heading, 'outline-level') ?? '') ?? 1;
  lines.add('${'#' * level.clamp(1, 6)} $text');
}

void _addParagraph(
  XmlElement paragraph,
  DocumentTextLines lines,
  int? listDepth,
) {
  final text = openDocumentInlineText(paragraph).trim();
  if (text.isEmpty) return;
  if (listDepth == null) {
    lines.add(text);
    return;
  }
  lines.add('${'  ' * listDepth}- $text', group: 'list');
}

/// Reads one `table:table` element as tab-separated rows.
void readOpenDocumentTable(XmlElement table, DocumentTextLines lines) {
  for (final child in table.children) {
    if (child is! XmlElement) continue;
    switch (child.name.local) {
      case 'table-row':
        _readTableRow(child, lines);
      case 'table-header-rows':
      case 'table-rows':
      case 'table-row-group':
        readOpenDocumentTable(child, lines);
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
        final text = openDocumentInlineText(element).trim();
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

/// Inline text of [element].
///
/// Text nodes are kept; `text:s`, `text:tab` and `text:line-break` become
/// spaces, tabs and line breaks. Footnotes, comments, ruby readings,
/// bookmarks, page-number fields and tracked deletions are not text.
String openDocumentInlineText(XmlElement element) {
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
          final count =
              int.tryParse(openDocumentAttribute(node, 'c') ?? '') ?? 1;
          buffer.write(' ' * count.clamp(1, maxOpenDocumentSpaceRepeat));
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
        case 'page-number':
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

/// Upper bound on the spaces one `text:s` element may expand to.
///
/// Its repeat count is a single attribute value of an untrusted part, so it is
/// bounded before it becomes output.
const maxOpenDocumentSpaceRepeat = 1024;

/// The value of [element]'s attribute named [name], whatever its prefix.
String? openDocumentAttribute(XmlElement element, String name) {
  for (final attribute in element.attributes) {
    if (attribute.name.local == name) return attribute.value;
  }
  return null;
}
