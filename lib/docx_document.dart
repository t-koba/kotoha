import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:xml/xml.dart';

/// Upper bound on the uncompressed size of one part read from a DOCX package.
///
/// The import path bounds the compressed file, but a small zip can expand far
/// beyond it, so a part is checked against this limit before and after it is
/// decompressed.
const maxDocxPartBytes = 16 * 1024 * 1024;

/// A DOCX package that cannot be read as document text.
///
/// Extends [FormatException] so import callers treat it like any other
/// malformed document and keep the current draft.
class DocxDocumentException extends FormatException {
  const DocxDocumentException(super.message);
}

/// Extracts editable text from the main document part of a DOCX package.
///
/// Body paragraphs keep their order and become Markdown-like lines: heading
/// styles and outline levels become `#` headings, numbered paragraphs become
/// `-` list items indented by level, runs keep tabs and line breaks, and table
/// rows become tab-separated lines. Footnotes, headers, comments and tracked
/// deletions are not read; deleted run text is not part of the document.
///
/// Throws [DocxDocumentException] when [bytes] is not a zip package with a
/// readable `word/document.xml` part no larger than [maxPartBytes].
String docxDocumentText(
  Uint8List bytes, {
  int maxPartBytes = maxDocxPartBytes,
}) {
  final part = _readDocumentPart(bytes, maxPartBytes);
  final String source;
  try {
    source = utf8.decode(part, allowMalformed: false);
  } on FormatException {
    throw const DocxDocumentException('The document part is not UTF-8.');
  }
  final XmlDocument document;
  try {
    document = XmlDocument.parse(source);
  } on XmlException {
    throw const DocxDocumentException('The document part is not XML.');
  }
  final lines = _TextLines();
  _readBlocks(document.rootElement, lines);
  return lines.text;
}

Uint8List _readDocumentPart(Uint8List bytes, int maxPartBytes) {
  final Archive archive;
  try {
    archive = ZipDecoder().decodeBytes(bytes);
  } on Exception {
    throw const DocxDocumentException('Not a zip package.');
  }
  for (final file in archive.files) {
    if (file.name != 'word/document.xml' || !file.isFile) continue;
    if (file.size > maxPartBytes) {
      throw const DocxDocumentException('The document part is too large.');
    }
    final data = file.readBytes();
    if (data == null || data.length > maxPartBytes) {
      throw const DocxDocumentException('The document part is too large.');
    }
    return data;
  }
  throw const DocxDocumentException('No word/document.xml part.');
}

/// Appends one block at a time, keeping consecutive lines of one group (list
/// items, table rows) together without a blank line between them.
class _TextLines {
  final List<String> _blocks = [];
  String? _lastGroup;

  void add(String text, {String? group}) {
    final value = text.trimRight();
    if (value.trim().isEmpty) return;
    if (_blocks.isNotEmpty && group != null && group == _lastGroup) {
      _blocks[_blocks.length - 1] = '${_blocks.last}\n$value';
    } else {
      _blocks.add(value);
    }
    _lastGroup = group;
  }

  String get text => _blocks.isEmpty ? '' : '${_blocks.join('\n\n')}\n';
}

void _readBlocks(XmlElement parent, _TextLines lines) {
  for (final child in parent.children) {
    if (child is! XmlElement) continue;
    switch (child.name.local) {
      case 'p':
        _readParagraph(child, lines);
      case 'tbl':
        _readTable(child, lines);
      case 'sectPr':
      case 'del':
      case 'instrText':
      case 'delText':
        break;
      default:
        _readBlocks(child, lines);
    }
  }
}

void _readParagraph(XmlElement paragraph, _TextLines lines) {
  final text = _paragraphText(paragraph);
  if (text.trim().isEmpty) return;
  final heading = _headingLevel(paragraph);
  if (heading > 0) {
    lines.add('${'#' * heading} ${text.trim()}');
    return;
  }
  final listLevel = _listLevel(paragraph);
  if (listLevel != null) {
    lines.add('${'  ' * listLevel}- ${text.trim()}', group: 'list');
    return;
  }
  lines.add(text);
}

void _readTable(XmlElement table, _TextLines lines) {
  for (final row in _children(table, 'tr')) {
    final cells = <String>[];
    for (final cell in _children(row, 'tc')) {
      final texts = <String>[];
      void collect(XmlElement element) {
        if (element.name.local == 'p') {
          final text = _paragraphText(element).trim();
          if (text.isNotEmpty) texts.add(text);
          return;
        }
        for (final child in element.children) {
          if (child is XmlElement) collect(child);
        }
      }

      collect(cell);
      cells.add(texts.join(' '));
    }
    if (cells.any((cell) => cell.isNotEmpty)) {
      lines.add(cells.join('\t'), group: 'table');
    }
  }
}

int _headingLevel(XmlElement paragraph) {
  final properties = _child(paragraph, 'pPr');
  if (properties == null) return 0;
  final style = _attribute(_child(properties, 'pStyle'), 'val');
  if (style.toLowerCase() == 'title') return 1;
  final heading = RegExp(
    r'^heading\s*([1-6])$',
    caseSensitive: false,
  ).firstMatch(style);
  if (heading != null) return int.parse(heading.group(1)!);
  final outline = int.tryParse(
    _attribute(_child(properties, 'outlineLvl'), 'val'),
  );
  if (outline != null && outline >= 0 && outline <= 5) return outline + 1;
  return 0;
}

int? _listLevel(XmlElement paragraph) {
  final properties = _child(paragraph, 'pPr');
  if (properties == null) return null;
  final numbering = _child(properties, 'numPr');
  if (numbering == null) return null;
  final level = int.tryParse(_attribute(_child(numbering, 'ilvl'), 'val'));
  return level != null && level >= 0 && level <= 8 ? level : 0;
}

String _paragraphText(XmlElement paragraph) {
  final buffer = StringBuffer();
  void visit(XmlElement element) {
    switch (element.name.local) {
      case 'pPr':
      case 'del':
      case 'delText':
      case 'instrText':
        return;
      case 't':
        buffer.write(element.innerText);
      case 'tab':
        buffer.write('\t');
      case 'br':
      case 'cr':
        buffer.write('\n');
      default:
        for (final child in element.children) {
          if (child is XmlElement) visit(child);
        }
    }
  }

  visit(paragraph);
  return buffer.toString();
}

String _attribute(XmlElement? element, String name) {
  if (element == null) return '';
  for (final attribute in element.attributes) {
    if (attribute.name.local == name) return attribute.value;
  }
  return '';
}

XmlElement? _child(XmlElement parent, String name) {
  for (final child in parent.children) {
    if (child is XmlElement && child.name.local == name) return child;
  }
  return null;
}

Iterable<XmlElement> _children(XmlElement parent, String name) sync* {
  for (final child in parent.children) {
    if (child is XmlElement && child.name.local == name) yield child;
  }
}
