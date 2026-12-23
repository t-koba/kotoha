/// Structured segments for XML documents.
///
/// The model mirrors [CsvStringSegments] and [JsonStringSegments]: a segment
/// locates one translatable value in the original source by UTF-16 offsets, and
/// [XmlStringSegments.apply] writes translations back without touching any
/// other byte. Element text and attribute values are the translatable values;
/// markup, comments, processing instructions, CDATA sections and the prolog are
/// left alone. Entity references are decoded for display and re-encoded with
/// only the escapes the value needs, so a translation never introduces markup.
library;

import 'package:xml/xml.dart';

/// One translatable value of an XML document.
class XmlStringSegment {
  const XmlStringSegment({
    required this.id,
    required this.path,
    required this.attribute,
    required this.value,
    required this.start,
    required this.end,
    required this.label,
  });

  /// Source-order index, also the key used by [XmlStringSegments.apply].
  final int id;

  /// Element path such as `catalog/item[2]/name`; the root has no index.
  final String path;

  /// Attribute name, or null when the value is element text.
  final String? attribute;

  /// Decoded value: entity and character references resolved.
  final String value;

  /// UTF-16 offsets of the raw value, quotes and surrounding whitespace
  /// excluded; [end] is exclusive.
  final int start;
  final int end;

  /// Short human label such as `catalog/item[2]/name@id`.
  final String label;
}

/// A well-formed XML document parsed from [source].
class XmlStringSegments {
  XmlStringSegments._({required this.source, required this.values});

  final String source;

  final List<XmlStringSegment> values;

  /// Whether [other] describes the same values, in the same order, with the
  /// same decoded text. Formatting-only edits keep this true.
  bool hasSameIdentities(XmlStringSegments other) {
    if (values.length != other.values.length) return false;
    for (var index = 0; index < values.length; index++) {
      final a = values[index];
      final b = other.values[index];
      if (a.id != b.id ||
          a.path != b.path ||
          a.attribute != b.attribute ||
          a.value != b.value) {
        return false;
      }
    }
    return true;
  }

  /// Returns [source] with the values named by [translations] replaced.
  ///
  /// Keys are segment ids; values are decoded translations. A translation is
  /// escaped for its context (element text or attribute with its quote), so it
  /// can never close a tag or introduce markup. Empty translations are the
  /// caller's concern: an empty string replaces the value with nothing.
  String apply(Map<int, String> translations) {
    final replaced = <XmlStringSegment, String>{};
    for (final segment in values) {
      final translation = translations[segment.id];
      if (translation == null) continue;
      replaced[segment] = _escape(segment, translation);
    }
    if (replaced.isEmpty) return source;
    final ordered = replaced.keys.toList()..sort((a, b) => a.start - b.start);
    final buffer = StringBuffer();
    var position = 0;
    for (final segment in ordered) {
      buffer.write(source.substring(position, segment.start));
      buffer.write(replaced[segment]);
      position = segment.end;
    }
    buffer.write(source.substring(position));
    final result = buffer.toString();
    try {
      XmlDocument.parse(result);
    } on XmlException catch (error) {
      throw StateError('Rewriting produced invalid XML: ${error.message}');
    }
    return result;
  }

  /// Raw length the replacement of [id] by [translation] occupies; used to map
  /// an existing selection through an apply.
  int encodedLength(int id, String translation) {
    final segment = values[id];
    return _escape(segment, translation).length;
  }

  /// Escapes [translation] for the context of [segment].
  ///
  /// Whitespace that XML normalization would rewrite is written as a character
  /// reference (attribute values collapse tabs, line breaks and carriage
  /// returns; element text normalizes carriage returns), and a character XML
  /// 1.0 cannot represent is refused instead of silently written.
  String _escape(XmlStringSegment segment, String translation) {
    final attribute = segment.attribute != null;
    final quote = attribute ? source[segment.start - 1] : null;
    final units = translation.codeUnits;
    final buffer = StringBuffer();
    for (var index = 0; index < units.length; index++) {
      final unit = units[index];
      switch (unit) {
        case 0x26: // &
          buffer.write('&amp;');
        case 0x3C: // <
          buffer.write('&lt;');
        case 0x3E when !attribute: // >
          buffer.write('&gt;');
        case 0x22 when quote == '"':
          buffer.write('&quot;');
        case 0x27 when quote == "'":
          buffer.write('&apos;');
        case 0x09 when attribute:
          buffer.write('&#x9;');
        case 0x0A when attribute:
          buffer.write('&#xA;');
        case 0x0D:
          buffer.write('&#xD;');
        default:
          if (_isUnrepresentable(units, index)) {
            throw StateError(
              'XML cannot represent U+'
              '${unit.toRadixString(16).toUpperCase().padLeft(4, '0')}',
            );
          }
          buffer.writeCharCode(unit);
      }
    }
    return buffer.toString();
  }

  /// Whether the code unit at [index] falls outside XML 1.0's Char production,
  /// counting a surrogate only when its partner is missing.
  static bool _isUnrepresentable(List<int> units, int index) {
    final unit = units[index];
    if (unit < 0x20 && unit != 0x09 && unit != 0x0A && unit != 0x0D) {
      return true;
    }
    if (unit == 0xFFFE || unit == 0xFFFF) return true;
    if (unit >= 0xD800 && unit <= 0xDBFF) {
      final next = index + 1 < units.length ? units[index + 1] : 0;
      return next < 0xDC00 || next > 0xDFFF;
    }
    if (unit >= 0xDC00 && unit <= 0xDFFF) {
      final previous = index > 0 ? units[index - 1] : 0;
      return previous < 0xD800 || previous > 0xDBFF;
    }
    return false;
  }
}

/// Parses [source] into editable XML values.
///
/// Throws [FormatException] when the document is not well-formed XML, uses an
/// entity declaration this editor does not resolve, or contains a character
/// reference outside Unicode.
XmlStringSegments parseXmlStringSegments(String source) {
  try {
    XmlDocument.parse(source);
  } on XmlException catch (error) {
    throw FormatException('Invalid XML: ${error.message}');
  }

  final segments = <XmlStringSegment>[];
  final stack = <_OpenElement>[];

  void addValue(String path, String? attribute, int start, int end) {
    final raw = source.substring(start, end);
    final value = _decode(raw);
    if (value.trim().isEmpty) return;
    final label = attribute == null ? path : '$path@$attribute';
    segments.add(
      XmlStringSegment(
        id: segments.length,
        path: path,
        attribute: attribute,
        value: value,
        start: start,
        end: end,
        label: label,
      ),
    );
  }

  var index = 0;
  while (index < source.length) {
    final open = source.indexOf('<', index);
    if (open < 0) {
      // Trailing text outside the root cannot occur in a well-formed document.
      index = source.length;
      break;
    }
    if (open > index) {
      var start = index;
      var end = open;
      while (start < end && _isXmlSpace(source.codeUnitAt(start))) {
        start++;
      }
      while (end > start && _isXmlSpace(source.codeUnitAt(end - 1))) {
        end--;
      }
      if (start < end) {
        if (stack.isEmpty) {
          throw const FormatException('Text outside the root element.');
        }
        addValue(stack.last.path, null, start, end);
      }
    }

    if (source.startsWith('<!--', open)) {
      index = _after(source, open, '-->');
    } else if (source.startsWith('<![CDATA[', open)) {
      // CDATA content is literal text, so a translation would need to escape
      // its own terminator; the section stays untouched and editable as text.
      index = _after(source, open, ']]>');
    } else if (source.startsWith('<?', open)) {
      index = _after(source, open, '?>');
    } else if (source.startsWith('<!', open)) {
      index = _afterDeclaration(source, open);
    } else if (source.startsWith('</', open)) {
      final close = source.indexOf('>', open);
      if (close < 0) throw const FormatException('Unterminated end tag.');
      if (stack.isEmpty) throw const FormatException('Unbalanced end tag.');
      stack.removeLast();
      index = close + 1;
    } else {
      index = _readStartTag(source, open, stack, addValue);
    }
  }
  return XmlStringSegments._(source: source, values: segments);
}

class _OpenElement {
  _OpenElement(this.name, this.path);

  final String name;
  final String path;
  final Map<String, int> childCounts = <String, int>{};
}

/// Reads the start tag at [open], records its attribute values and pushes the
/// element unless it is self-closing. Returns the index after the tag.
int _readStartTag(
  String source,
  int open,
  List<_OpenElement> stack,
  void Function(String path, String? attribute, int start, int end) addValue,
) {
  var index = open + 1;
  final nameStart = index;
  while (index < source.length &&
      !_isTagSpace(source.codeUnitAt(index)) &&
      source[index] != '>' &&
      source[index] != '/') {
    index++;
  }
  final name = source.substring(nameStart, index);

  String path;
  if (stack.isEmpty) {
    path = name;
  } else {
    final parent = stack.last;
    final count = (parent.childCounts[name] ?? 0) + 1;
    parent.childCounts[name] = count;
    path = '${parent.path}/$name${count > 1 ? '[$count]' : ''}';
  }

  while (index < source.length) {
    while (index < source.length && _isTagSpace(source.codeUnitAt(index))) {
      index++;
    }
    if (source[index] == '/') {
      index += 2; // '/>' - validated, so the tag ends here.
      return index;
    }
    if (source[index] == '>') {
      stack.add(_OpenElement(name, path));
      return index + 1;
    }
    final attributeStart = index;
    while (index < source.length &&
        source[index] != '=' &&
        !_isTagSpace(source.codeUnitAt(index))) {
      index++;
    }
    final attribute = source.substring(attributeStart, index);
    while (index < source.length && _isTagSpace(source.codeUnitAt(index))) {
      index++;
    }
    if (index < source.length && source[index] == '=') index++;
    while (index < source.length && _isTagSpace(source.codeUnitAt(index))) {
      index++;
    }
    final quote = source[index];
    if (quote != '"' && quote != "'") {
      throw const FormatException('Unquoted attribute value.');
    }
    final valueStart = index + 1;
    final valueEnd = source.indexOf(quote, valueStart);
    if (valueEnd < 0) throw const FormatException('Unterminated attribute.');
    addValue(path, attribute, valueStart, valueEnd);
    index = valueEnd + 1;
  }
  throw const FormatException('Unterminated start tag.');
}

int _after(String source, int open, String terminator) {
  final end = source.indexOf(terminator, open + 1);
  if (end < 0) throw const FormatException('Unterminated markup.');
  return end + terminator.length;
}

/// Skips a DOCTYPE or other declaration, including an internal subset.
int _afterDeclaration(String source, int open) {
  var depth = 0;
  for (var index = open + 1; index < source.length; index++) {
    final unit = source.codeUnitAt(index);
    if (unit == 0x22 || unit == 0x27) {
      final quote = source[index];
      final end = source.indexOf(quote, index + 1);
      if (end < 0) throw const FormatException('Unterminated declaration.');
      index = end;
    } else if (unit == 0x5B) {
      depth++;
    } else if (unit == 0x5D) {
      depth--;
    } else if (unit == 0x3E && depth <= 0) {
      return index + 1;
    }
  }
  throw const FormatException('Unterminated declaration.');
}

bool _isXmlSpace(int unit) =>
    unit == 0x20 || unit == 0x09 || unit == 0x0A || unit == 0x0D;

bool _isTagSpace(int unit) => _isXmlSpace(unit);

/// Decodes the predefined entities and character references of [raw].
String _decode(String raw) {
  if (!raw.contains('&')) return raw;
  final buffer = StringBuffer();
  var index = 0;
  while (index < raw.length) {
    final ampersand = raw.indexOf('&', index);
    if (ampersand < 0) {
      buffer.write(raw.substring(index));
      break;
    }
    buffer.write(raw.substring(index, ampersand));
    final semicolon = raw.indexOf(';', ampersand + 1);
    if (semicolon < 0) throw const FormatException('Unterminated entity.');
    final name = raw.substring(ampersand + 1, semicolon);
    final decoded = switch (name) {
      'amp' => '&',
      'lt' => '<',
      'gt' => '>',
      'quot' => '"',
      'apos' => "'",
      _ => _decodeCharacterReference(name),
    };
    buffer.write(decoded);
    index = semicolon + 1;
  }
  return buffer.toString();
}

String _decodeCharacterReference(String name) {
  if (!name.startsWith('#')) {
    throw FormatException('Unsupported entity &$name;');
  }
  final value = name.startsWith('#x')
      ? int.tryParse(name.substring(2), radix: 16)
      : int.tryParse(name.substring(1));
  if (value == null || value < 0 || value > 0x10FFFF) {
    throw const FormatException('Invalid character reference.');
  }
  return String.fromCharCode(value);
}
