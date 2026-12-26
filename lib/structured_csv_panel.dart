import 'package:flutter/material.dart';

import 'csv_translation_segments.dart';
import 'l10n/app_localizations.dart';
import 'structured_values_panel.dart';

/// A panel for editing cells of a delimited table (CSV or TSV) in place.
///
/// A thin CSV adapter over [StructuredValuesPanel]: [parseCsvStringSegments]
/// locates whole raw fields and a translation is re-encoded with the quoting it
/// needs, so delimiters, line endings and every other field stay untouched.
/// Ordinary prose containing commas also parses as a table, so the workspace
/// only builds this panel on an explicit user request.
class StructuredCsvPanel extends StatelessWidget {
  const StructuredCsvPanel({
    super.key,
    required this.controller,
    this.sourceRevision = 0,
    this.enableIMEPersonalizedLearning = false,
    this.initiallyExpanded = false,
  });

  final TextEditingController controller;
  final int sourceRevision;
  final bool enableIMEPersonalizedLearning;

  /// Whether the cell list is visible on first build; the workspace opens it
  /// expanded because the panel itself is only built on request.
  final bool initiallyExpanded;

  @override
  Widget build(BuildContext context) {
    final strings = AppLocalizations.of(context)!;
    return StructuredValuesPanel(
      keyPrefix: 'structured-csv',
      controller: controller,
      sourceRevision: sourceRevision,
      enableIMEPersonalizedLearning: enableIMEPersonalizedLearning,
      initiallyExpanded: initiallyExpanded,
      strings: StructuredValuesStrings(
        title: strings.structuredCsvTitle,
        available: strings.structuredCsvAvailable,
        invalid: strings.structuredCsvInvalid,
        tooLarge: strings.structuredCsvTooLarge,
        tooMany: strings.structuredCsvTooMany,
        emptyHint: strings.structuredEmptyHint,
        apply: strings.structuredApply,
        applied: strings.structuredApplied,
        writeFailed: strings.structuredWriteFailed,
      ),
      parse: (source, rowLimit) => _CsvValues(
        parseCsvStringSegments(source, maxValues: rowLimit),
        strings,
      ),
    );
  }
}

class _CsvValues implements StructuredValues {
  _CsvValues(this._table, this._strings);

  final CsvStringSegments _table;
  final AppLocalizations _strings;

  @override
  late final List<StructuredValue> values = [
    for (final cell in _table.values)
      StructuredValue(
        id: cell.id,
        label: _strings.structuredCsvCellLabel(
          cell.row,
          cell.header ?? _strings.structuredCsvColumnLabel(cell.column),
        ),
        value: cell.value,
        start: cell.start,
        end: cell.end,
      ),
  ];

  @override
  bool hasSameIdentities(StructuredValues other) =>
      other is _CsvValues && _table.hasSameIdentities(other._table);

  @override
  String apply(Map<int, String> translations) => _table.apply(translations);

  @override
  int encodedLength(int id, String translation) =>
      _table.encodedLength(id, translation);
}
