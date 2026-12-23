import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as parser;

import 'src/document_text_lines.dart';

/// Elements whose content starts a new block in the imported text.
const _blockNames = {
  'address',
  'article',
  'aside',
  'blockquote',
  'dd',
  'details',
  'dialog',
  'div',
  'dl',
  'dt',
  'fieldset',
  'figcaption',
  'figure',
  'footer',
  'h1',
  'h2',
  'h3',
  'h4',
  'h5',
  'h6',
  'header',
  'hgroup',
  'hr',
  'li',
  'main',
  'nav',
  'ol',
  'p',
  'pre',
  'section',
  'summary',
  'table',
  'ul',
};

/// Elements whose content is not document text at all.
const _skippedNames = {
  'script',
  'style',
  'template',
  'noscript',
  'svg',
  'iframe',
  'form',
  'input',
  'button',
  'select',
  'textarea',
};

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

/// Reads [parent], treating its inline content as one paragraph per run
/// between block-level children, which recurse on their own.
void _readBlocks(
  dom.Element parent,
  DocumentTextLines lines, {
  int listDepth = 0,
  String quote = '',
}) {
  final run = <dom.Node>[];

  void flush() {
    if (run.isEmpty) return;
    _addQuoted(lines, quote, _inlineNodes(run));
    run.clear();
  }

  void read(dom.Node node) {
    if (node is dom.Text) {
      run.add(node);
      return;
    }
    if (node is! dom.Element) return;
    final name = node.localName ?? '';
    if (_skippedNames.contains(name)) return;
    if (_blockNames.contains(name)) {
      flush();
      _readBlock(node, lines, listDepth: listDepth, quote: quote);
      return;
    }
    if (_containsBlock(node)) {
      // Inline containers such as <a> or <center> may wrap block content:
      // stay transparent so the nested blocks keep their structure.
      for (final child in node.nodes) {
        read(child);
      }
      return;
    }
    run.add(node);
  }

  for (final node in parent.nodes) {
    read(node);
  }
  flush();
}

/// Whether [node] is or contains a block-level element.
bool _containsBlock(dom.Node node) {
  if (node is! dom.Element) return false;
  final name = node.localName ?? '';
  if (_blockNames.contains(name)) return true;
  if (_skippedNames.contains(name)) return false;
  return node.nodes.any(_containsBlock);
}

void _readBlock(
  dom.Element node,
  DocumentTextLines lines, {
  required int listDepth,
  required String quote,
}) {
  final name = node.localName ?? '';
  final heading = RegExp(r'^h([1-6])$').firstMatch(name);
  if (heading != null) {
    final text = _inlineText(node).trim();
    if (text.isNotEmpty) {
      lines.add('${'#' * int.parse(heading.group(1)!)} $text');
    }
    return;
  }
  switch (name) {
    case 'p':
    case 'li':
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
    default:
      _readBlocks(node, lines, listDepth: listDepth, quote: quote);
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
    lines.addRow(cells);
  }
}

void _addQuoted(DocumentTextLines lines, String quote, String text) {
  final value = text.trim();
  if (value.isEmpty) return;
  lines.add(value.split('\n').map((line) => '$quote${line.trim()}').join('\n'));
}

String _inlineText(dom.Node node) => _inlineNodes([node]);

/// Renders inline content as one line-broken string.
///
/// Links keep their target after the text, line breaks become newlines, and
/// nested lists are left to the block reader.
String _inlineNodes(Iterable<dom.Node> nodes) {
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
        final text = _inlineNodes(node.nodes).trim();
        final href = (node.attributes['href'] ?? '').trim();
        if (text.isEmpty) {
          buffer.write(href.startsWith('#') ? '' : href);
        } else if (href.isEmpty || href.startsWith('#') || text == href) {
          buffer.write(text);
        } else {
          buffer.write('$text ($href)');
        }
        return;
    }
    for (final child in node.nodes) {
      visit(child);
    }
  }

  for (final node in nodes) {
    visit(node);
  }
  return _collapseSpaces(buffer.toString());
}

String _collapseSpaces(String text) => text
    .replaceAll(RegExp('[ \\t\\r\\f\\v\\u00a0]+'), ' ')
    .split('\n')
    .map((line) => line.trim())
    .join('\n');
