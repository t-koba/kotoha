/// Structured segments for delimited text documents (CSV and TSV).
///
/// The model mirrors [JsonStringSegments]: a segment locates one translatable
/// cell in the original source by UTF-16 offsets, and [CsvStringSegments.apply]
/// writes translations back without touching any other byte. A segment spans
/// the whole raw field, quotes included, so a translated value can be encoded
/// with exactly the quoting it needs.
library;

/// One translatable cell of a delimited document.
class CsvStringSegment {
  const CsvStringSegment({
    required this.id,
    required this.row,
    required this.column,
    required this.value,
    required this.start,
    required this.end,
    required this.label,
  });

  /// Source-order index, also the key used by [CsvStringSegments.apply].
  final int id;

  /// One-based record number, counting the header record as row 1.
  final int row;

  /// One-based field number within the record.
  final int column;

  /// Decoded cell content: surrounding quotes removed, doubled quotes unescaped.
  final String value;

  /// UTF-16 offsets of the whole raw field, quotes included; [end] is exclusive.
  final int start;
  final int end;

  /// Short human label such as `Row 2 · Name`.
  final String label;
}

/// A well-formed delimited table parsed from [source].
class CsvStringSegments {
  CsvStringSegments._({
    required this.source,
    required this.delimiter,
    required this.columnCount,
    required this.values,
  });

  final String source;

  /// The resolved field separator, `,` or `\t`.
  final String delimiter;

  /// Fields per record; every record has exactly this many.
  final int columnCount;

  final List<CsvStringSegment> values;

  /// Whether [other] describes the same cells, in the same order, with the
  /// same decoded values. Formatting-only edits keep this true.
  bool hasSameIdentities(CsvStringSegments other) {
    if (values.length != other.values.length) return false;
    for (var index = 0; index < values.length; index++) {
      final a = values[index];
      final b = other.values[index];
      if (a.id != b.id ||
          a.row != b.row ||
          a.column != b.column ||
          a.value != b.value) {
        return false;
      }
    }
    return true;
  }

  /// Returns [source] with the cells named by [translations] replaced.
  ///
  /// Keys are segment ids; values are decoded translations. A translation is
  /// quoted only when it contains the delimiter, a quote or a line break.
  String apply(Map<int, String> translations) {
    final ordered = values
        .where((segment) => translations.containsKey(segment.id))
        .toList();
    if (ordered.isEmpty) return source;
    final buffer = StringBuffer();
    var offset = 0;
    for (final segment in ordered) {
      buffer
        ..write(source.substring(offset, segment.start))
        ..write(_encodeField(translations[segment.id]!, delimiter));
      offset = segment.end;
    }
    buffer.write(source.substring(offset));
    return buffer.toString();
  }

  /// Byte length the encoded replacement of [segment] would have; used to map
  /// an existing selection through an apply.
  int encodedLength(int segmentId, String translation) =>
      _encodeField(translation, delimiter).length;
}

String _encodeField(String value, String delimiter) {
  final needsQuotes =
      value.contains(delimiter) ||
      value.contains('"') ||
      value.contains('\n') ||
      value.contains('\r');
  if (!needsQuotes) return value;
  return '"${value.replaceAll('"', '""')}"';
}

class _Field {
  const _Field({required this.start, required this.end, required this.value});

  final int start;
  final int end;
  final String value;
}

/// Parses [source] as a delimited table.
///
/// Throws [FormatException] when quotes are unbalanced, when a quote appears
/// inside an unquoted field, or when records disagree on their field count.
/// Blank records are ignored. An empty field is still a field: `a,b,` has
/// three fields. [delimiter] defaults to the separator that occurs more often
/// outside quotes: a tab wins a tie, otherwise comma.
CsvStringSegments parseCsvStringSegments(String source, {String? delimiter}) {
  final resolved = delimiter ?? _detectDelimiter(source);
  if (resolved != ',' && resolved != '\t') {
    throw ArgumentError.value(delimiter, 'delimiter', 'must be "," or "\\t"');
  }
  final records = <List<_Field>>[];
  var fields = <_Field>[];
  var index = 0;
  while (true) {
    final fieldStart = index;
    if (index < source.length && source[index] == '"') {
      index++;
      final value = StringBuffer();
      while (true) {
        if (index >= source.length) {
          throw const FormatException('Unterminated quoted field.');
        }
        final char = source[index];
        if (char == '"') {
          if (index + 1 < source.length && source[index + 1] == '"') {
            value.write('"');
            index += 2;
            continue;
          }
          index++;
          break;
        }
        value.write(char);
        index++;
      }
      if (index < source.length &&
          source[index] != resolved &&
          source[index] != '\n' &&
          source[index] != '\r') {
        throw const FormatException('Text after a closing quote.');
      }
      fields.add(
        _Field(start: fieldStart, end: index, value: value.toString()),
      );
    } else {
      while (index < source.length &&
          source[index] != resolved &&
          source[index] != '\n' &&
          source[index] != '\r') {
        if (source[index] == '"') {
          throw const FormatException('Quote inside an unquoted field.');
        }
        index++;
      }
      fields.add(
        _Field(
          start: fieldStart,
          end: index,
          value: source.substring(fieldStart, index),
        ),
      );
    }
    if (index < source.length && source[index] == resolved) {
      index++;
      continue;
    }
    if (index < source.length) {
      if (source[index] == '\r') {
        index++;
        if (index < source.length && source[index] == '\n') index++;
      } else {
        index++;
      }
    }
    records.add(fields);
    fields = <_Field>[];
    if (index >= source.length) break;
  }
  // A blank record is a single unquoted empty field.
  records.removeWhere(
    (record) =>
        record.length == 1 &&
        record.single.start == record.single.end &&
        record.single.value.isEmpty,
  );
  if (records.isEmpty) {
    throw const FormatException('No records.');
  }
  final columnCount = records.first.length;
  for (final record in records) {
    if (record.length != columnCount) {
      throw const FormatException('Records disagree on their field count.');
    }
  }
  final header = records.length > 1
      ? records.first.map((field) => field.value).toList()
      : const <String>[];
  final values = <CsvStringSegment>[];
  for (var row = 0; row < records.length; row++) {
    for (var column = 0; column < columnCount; column++) {
      final field = records[row][column];
      final name = column < header.length && header[column].isNotEmpty
          ? header[column]
          : 'Column ${column + 1}';
      values.add(
        CsvStringSegment(
          id: values.length,
          row: row + 1,
          column: column + 1,
          value: field.value,
          start: field.start,
          end: field.end,
          label: 'Row ${row + 1} · $name',
        ),
      );
    }
  }
  return CsvStringSegments._(
    source: source,
    delimiter: resolved,
    columnCount: columnCount,
    values: values,
  );
}

String _detectDelimiter(String source) {
  var commas = 0;
  var tabs = 0;
  var quoted = false;
  for (var index = 0; index < source.length; index++) {
    final char = source[index];
    if (char == '"') {
      quoted = !quoted;
    } else if (!quoted) {
      if (char == ',') commas++;
      if (char == '\t') tabs++;
    }
  }
  return tabs > 0 && tabs >= commas ? '\t' : ',';
}
