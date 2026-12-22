import 'workspace.dart';

/// Column header written by [formatGlossaryTsv] and skipped by
/// [parseGlossaryTsv], so a copied glossary can be pasted back unchanged.
const String glossaryTsvHeader =
    'term\trendering\tsource_language\ttarget_language';

/// The readable part of one pasted term list.
class GlossaryTsvParse {
  const GlossaryTsvParse({required this.terms, required this.invalidLines});

  /// Valid, distinct terms in paste order.
  final List<GlossaryTerm> terms;

  /// 1-based line numbers that held text but no readable term: an empty term,
  /// or more than the four supported tab-separated fields.
  final List<int> invalidLines;
}

String _escapeField(String value) => value
    .replaceAll('\\', r'\\')
    .replaceAll('\t', r'\t')
    .replaceAll('\r', r'\r')
    .replaceAll('\n', r'\n');

String _unescapeField(String value) {
  final result = StringBuffer();
  for (var index = 0; index < value.length; index++) {
    final char = value[index];
    if (char != '\\' || index + 1 == value.length) {
      result.write(char);
      continue;
    }
    final next = value[index + 1];
    if (next == '\\') {
      result.write('\\');
      index++;
    } else if (next == 't') {
      result.write('\t');
      index++;
    } else if (next == 'r') {
      result.write('\r');
      index++;
    } else if (next == 'n') {
      result.write('\n');
      index++;
    } else {
      // Unknown escape: keep the backslash and read the next character
      // normally, so pasted text is never silently shortened.
      result.write(char);
    }
  }
  return result.toString();
}

/// Writes [terms] as a tab-separated table with a header line.
///
/// Fields are escaped, so terms containing tabs, line breaks or backslashes
/// round-trip through [parseGlossaryTsv]. This is plain local text: writing
/// it nowhere and sending it nowhere is the caller's decision.
String formatGlossaryTsv(List<GlossaryTerm> terms) {
  final lines = <String>[glossaryTsvHeader];
  for (final term in terms) {
    lines.add(
      [
        _escapeField(term.term),
        _escapeField(term.rendering),
        _escapeField(term.sourceLanguage),
        _escapeField(term.targetLanguage),
      ].join('\t'),
    );
  }
  return lines.join('\n');
}

/// Reads a pasted term table: one term per line with up to four
/// tab-separated fields (term, rendering, source language, target language).
///
/// Blank lines and [glossaryTsvHeader] are skipped, fields are trimmed and
/// exact duplicates are kept once. Unreadable lines are reported by number
/// instead of failing the whole paste.
GlossaryTsvParse parseGlossaryTsv(String text) {
  final terms = <GlossaryTerm>[];
  final seen = <GlossaryTerm>{};
  final invalidLines = <int>[];
  final lines = text.split('\n');
  for (var index = 0; index < lines.length; index++) {
    final lineNumber = index + 1;
    var line = lines[index];
    if (line.endsWith('\r')) line = line.substring(0, line.length - 1);
    if (line.trim().isEmpty || line.trim() == glossaryTsvHeader) continue;
    final fields = line.split('\t');
    if (fields.length > 4) {
      invalidLines.add(lineNumber);
      continue;
    }
    final values = [for (final field in fields) _unescapeField(field).trim()];
    while (values.length < 4) {
      values.add('');
    }
    if (values.every((value) => value.isEmpty)) continue;
    final term = GlossaryTerm(
      term: values[0],
      rendering: values[1],
      sourceLanguage: values[2],
      targetLanguage: values[3],
    );
    if (term.term.isEmpty) {
      invalidLines.add(lineNumber);
    } else if (seen.add(term)) {
      terms.add(term);
    }
  }
  return GlossaryTsvParse(terms: terms, invalidLines: invalidLines);
}
