import 'package:flutter/material.dart';

import 'l10n/app_localizations.dart';
import 'structured_values_panel.dart';
import 'xml_translation_segments.dart';

/// A panel for editing XML element text and attribute values in place.
///
/// A thin XML adapter over [StructuredValuesPanel]: [parseXmlStringSegments]
/// locates each translatable value and a translation is escaped for its
/// context, so markup, comments and every other byte stay untouched. HTML and
/// other tag-shaped text is not necessarily well-formed XML, so the workspace
/// only builds this panel on an explicit user request.
class StructuredXmlPanel extends StatelessWidget {
  const StructuredXmlPanel({
    super.key,
    required this.controller,
    this.sourceRevision = 0,
    this.enableIMEPersonalizedLearning = false,
    this.initiallyExpanded = false,
  });

  final TextEditingController controller;
  final int sourceRevision;
  final bool enableIMEPersonalizedLearning;

  /// Whether the value list is visible on first build; the workspace opens it
  /// expanded because the panel itself is only built on request.
  final bool initiallyExpanded;

  @override
  Widget build(BuildContext context) {
    final strings = AppLocalizations.of(context)!;
    return StructuredValuesPanel(
      keyPrefix: 'structured-xml',
      controller: controller,
      sourceRevision: sourceRevision,
      enableIMEPersonalizedLearning: enableIMEPersonalizedLearning,
      initiallyExpanded: initiallyExpanded,
      strings: StructuredValuesStrings(
        title: strings.structuredXmlTitle,
        available: strings.structuredXmlAvailable,
        invalid: strings.structuredXmlInvalid,
        tooLarge: strings.structuredXmlTooLarge,
        tooMany: strings.structuredXmlTooMany,
        emptyHint: strings.structuredEmptyHint,
        apply: strings.structuredApply,
        applied: strings.structuredApplied,
        writeFailed: strings.structuredWriteFailed,
      ),
      parse: (source, rowLimit) =>
          _XmlValues(parseXmlStringSegments(source, maxValues: rowLimit)),
    );
  }
}

class _XmlValues implements StructuredValues {
  _XmlValues(this._document);

  final XmlStringSegments _document;

  @override
  late final List<StructuredValue> values = [
    for (final segment in _document.values)
      StructuredValue(
        id: segment.id,
        label: segment.label,
        value: segment.value,
        start: segment.start,
        end: segment.end,
      ),
  ];

  @override
  bool hasSameIdentities(StructuredValues other) =>
      other is _XmlValues && _document.hasSameIdentities(other._document);

  @override
  String apply(Map<int, String> translations) => _document.apply(translations);

  @override
  int encodedLength(int id, String translation) =>
      _document.encodedLength(id, translation);
}
