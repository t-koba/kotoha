import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as parser;

import 'src/document_text_lines.dart';

/// Extracts editable text from an HTML document.
///
/// Body content keeps its order and becomes Markdown-like lines: headings
/// become `#` lines, paragraphs plain lines, list items `-` items indented by
/// nesting, blockquotes `>` lines, table rows tab-separated lines and links
/// keep their target after the text. Scripts, styles, forms and embedded media
/// are not read. The parser recovers from malformed markup instead of
/// rejecting it, so only an empty body produces empty text.
String htmlDocumentText(String source) {
  final body = parser.parse(source).body;
  final lines = DocumentTextLines();
  if (body != null) _readBlocks(body, lines);
  return lines.text;
}

void _readBlocks(
  dom.Element parent,
  DocumentTextLines lines, {
  int listDepth = 0,
  String quote = '',
}) {
  for (final node in parent.nodes) {
    if (node is dom.Text) {
      final text = _collapseSpaces(node.text).trim();
      if (text.isNotEmpty) lines.add('$quote$text');
      continue;
    }
    if (node is! dom.Element) continue;
    final name = node.localName ?? '';
    final heading = RegExp(r'^h([1-6])$').firstMatch(name);
    if (heading != null) {
      final text = _inlineText(node).trim();
      if (text.isNotEmpty) {
        lines.add('${'#' * int.parse(heading.group(1)!)} $text');
      }
      continue;
    }
    switch (name) {
      case 'p':
        _addQuoted(lines, quote, _inlineText(node));
      case 'ul':
      case 'ol':
        _readList(node, lines, depth: listDepth, quote: quote);
      case 'blockquote':
        _readBlocks(node, lines, listDepth: listDepth, quote: '$quote> ');
      case 'pre':
        final code = node.text.trimRight();
        if (code.trim().isNotEmpty) lines.add(code);
      case 'table':
        _readTable(node, lines);
      case 'hr':
        lines.add('$quote---');
      case 'script':
      case 'style':
      case 'template':
      case 'noscript':
      case 'svg':
      case 'iframe':
      case 'form':
      case 'input':
      case 'button':
      case 'select':
      case 'textarea':
        break;
      case 'li':
        _addQuoted(lines, quote, _inlineText(node));
      default:
        _readBlocks(node, lines, listDepth: listDepth, quote: quote);
    }
  }
}

void _readList(
  dom.Element list,
  DocumentTextLines lines, {
  required int depth,
  required String quote,
}) {
  for (final item in list.children) {
    if (item.localName != 'li') continue;
    final text = _inlineText(item).trim();
    if (text.isNotEmpty) {
      lines.add('$quote${'  ' * depth}- $text', group: 'list$quote');
    }
    for (final child in item.children) {
      if (child.localName == 'ul' || child.localName == 'ol') {
        _readList(child, lines, depth: depth + 1, quote: quote);
      }
    }
  }
}

void _readTable(dom.Element table, DocumentTextLines lines) {
  for (final row in table.querySelectorAll('tr')) {
    final cells = <String>[];
    for (final cell in row.children) {
      if (cell.localName != 'td' && cell.localName != 'th') continue;
      cells.add(_inlineText(cell).replaceAll('\n', ' ').trim());
    }
    if (cells.any((cell) => cell.isNotEmpty)) {
      lines.add(cells.join('\t'), group: 'table');
    }
  }
}

void _addQuoted(DocumentTextLines lines, String quote, String text) {
  final value = text.trim();
  if (value.isEmpty) return;
  lines.add(value.split('\n').map((line) => '$quote${line.trim()}').join('\n'));
}

/// Renders the inline content of [node] as one line-broken string.
///
/// Links keep their target after the text, line breaks become newlines, and
/// nested lists are left to the block reader.
String _inlineText(dom.Node node) {
  final buffer = StringBuffer();
  void visit(dom.Node node) {
    if (node is dom.Text) {
      buffer.write(node.text);
      return;
    }
    if (node is! dom.Element) return;
    switch (node.localName) {
      case 'script':
      case 'style':
      case 'template':
      case 'noscript':
      case 'svg':
      case 'ul':
      case 'ol':
        return;
      case 'br':
        buffer.write('\n');
        return;
      case 'a':
        final text = node.nodes.map(_inlineText).join().trim();
        final href = (node.attributes['href'] ?? '').trim();
        if (href.isEmpty || href.startsWith('#')) {
          buffer.write(text);
        } else {
          buffer.write(text.isEmpty ? href : '$text ($href)');
        }
        return;
    }
    for (final child in node.nodes) {
      visit(child);
    }
  }

  visit(node);
  return _collapseSpaces(buffer.toString());
}

String _collapseSpaces(String text) => text
    .replaceAll(RegExp('[ \\t\\r\\f\\v\\u00a0]+'), ' ')
    .split('\n')
    .map((line) => line.trim())
    .join('\n');
