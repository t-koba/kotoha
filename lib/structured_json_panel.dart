import 'dart:convert';

import 'package:flutter/material.dart';

import 'json_translation_segments.dart';
import 'l10n/app_localizations.dart';
import 'structured_values_panel.dart';

/// A collapsed-by-default panel for editing string values in JSON source text.
///
/// A thin JSON adapter over [StructuredValuesPanel]: [parseJsonStringSegments]
/// locates raw value ranges and the translations are written back as JSON
/// string content, so no other byte of the document is re-serialized.
class StructuredJsonPanel extends StatelessWidget {
  const StructuredJsonPanel({
    super.key,
    required this.controller,
    this.sourceRevision = 0,
    this.enableIMEPersonalizedLearning = false,
  });

  final TextEditingController controller;
  final int sourceRevision;
  final bool enableIMEPersonalizedLearning;

  @override
  Widget build(BuildContext context) {
    final strings = AppLocalizations.of(context)!;
    return StructuredValuesPanel(
      keyPrefix: 'structured-json',
      controller: controller,
      sourceRevision: sourceRevision,
      enableIMEPersonalizedLearning: enableIMEPersonalizedLearning,
      strings: StructuredValuesStrings(
        title: strings.structuredJsonTitle,
        available: strings.structuredJsonAvailable,
        invalid: strings.structuredJsonInvalid,
        tooLarge: strings.structuredJsonTooLarge,
        tooMany: strings.structuredJsonTooMany,
        emptyHint: strings.structuredEmptyHint,
        apply: strings.structuredApply,
        applied: strings.structuredApplied,
        writeFailed: strings.structuredWriteFailed,
      ),
      parse: (source, rowLimit) =>
          _JsonValues(parseJsonStringSegments(source, maxValues: rowLimit)),
    );
  }
}

class _JsonValues implements StructuredValues {
  _JsonValues(this._segments);

  final JsonStringSegments _segments;

  @override
  late final List<StructuredValue> values = [
    for (final segment in _segments.values)
      StructuredValue(
        id: segment.id,
        label: segment.path,
        value: segment.value,
        start: segment.start,
        end: segment.end,
      ),
  ];

  @override
  bool hasSameIdentities(StructuredValues other) =>
      other is _JsonValues && _segments.hasSameIdentities(other._segments);

  @override
  String apply(Map<int, String> translations) => _segments.apply(translations);

  @override
  int encodedLength(int id, String translation) =>
      jsonEncode(translation).length - 2;
}
