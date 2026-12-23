import 'package:flutter/material.dart';

import 'first_strong_direction.dart';
import 'workspace_export.dart';

/// One editable value located in a source document by UTF-16 offsets.
class StructuredValue {
  const StructuredValue({
    required this.id,
    required this.label,
    required this.value,
    required this.start,
    required this.end,
  });

  /// Source-order index, also the key used by [StructuredValues.apply].
  final int id;

  /// Short human label for the value's location.
  final String label;

  /// Decoded value as the user sees it.
  final String value;

  /// Raw range of the value in the source; [end] is exclusive.
  final int start;
  final int end;
}

/// Format-specific behavior behind [StructuredValuesPanel].
///
/// Implementations locate values in one source document and write
/// translations back without re-serializing anything else.
abstract interface class StructuredValues {
  /// Frozen, source-ordered values; index equals [StructuredValue.id].
  List<StructuredValue> get values;

  /// Whether [other] has the same ordered labels and decoded values,
  /// regardless of raw ranges or spelling.
  bool hasSameIdentities(StructuredValues other);

  /// Returns the source with the values named by [translations] replaced.
  String apply(Map<int, String> translations);

  /// Raw length the replacement of [id] by [translation] would occupy;
  /// used to map an existing selection through an apply.
  int encodedLength(int id, String translation);
}

/// Localized labels for [StructuredValuesPanel].
class StructuredValuesStrings {
  const StructuredValuesStrings({
    required this.title,
    required this.available,
    required this.invalid,
    required this.tooLarge,
    required this.tooMany,
    required this.emptyHint,
    required this.apply,
    required this.applied,
    required this.writeFailed,
  });

  final String title;
  final String Function(int count) available;
  final String invalid;
  final String tooLarge;
  final String tooMany;
  final String emptyHint;
  final String apply;
  final String applied;
  final String writeFailed;
}

/// A collapsed-by-default panel for editing values located in source text.
///
/// The panel never re-serializes the source: [parse] locates raw value ranges
/// and [StructuredValues.apply] writes the rewritten text back to the supplied
/// source [controller]. Empty translation fields leave values alone. A changed
/// [sourceRevision] means a different source document was loaded in the same
/// controller, so pending fields and status are discarded. Formatting edits to
/// the same document leave pending fields intact.
class StructuredValuesPanel extends StatefulWidget {
  const StructuredValuesPanel({
    super.key,
    required this.controller,
    required this.keyPrefix,
    required this.strings,
    required this.parse,
    this.sourceRevision = 0,
    this.enableIMEPersonalizedLearning = false,
    this.sourceLimit = 128 * 1024,
    this.rowLimit = 200,
    this.initiallyExpanded = false,
  });

  final TextEditingController controller;

  /// Prefix of the widget keys this panel exposes.
  final String keyPrefix;

  final StructuredValuesStrings strings;

  /// Parses [source]; throws [FormatException] when it is not well formed.
  /// The [rowLimit] lets a parser stop after one value beyond the budget.
  final StructuredValues Function(String source, int rowLimit) parse;

  final int sourceRevision;
  final bool enableIMEPersonalizedLearning;
  final int sourceLimit;
  final int rowLimit;

  /// Whether the panel body is visible on first build.
  final bool initiallyExpanded;

  @override
  State<StructuredValuesPanel> createState() => _StructuredValuesPanelState();
}

enum _PanelState { valid, invalid, tooLarge, tooMany }

/// Maps an old UTF-16 selection offset through source-ordered [edits].
///
/// An offset strictly inside a replaced raw range maps by relative clamped
/// position; an offset exactly at a range end is a boundary and shifts by
/// the cumulative delta to the new end, consistently for longer and shorter
/// replacements.
int _mapOffset(
  int offset,
  List<({int start, int end, int newLength})> edits,
  int rewrittenLength,
) {
  var shift = 0;
  for (final edit in edits) {
    if (offset < edit.start) break;
    if (offset < edit.end) {
      final inner = offset - edit.start;
      return _clamp(
        edit.start + shift + (inner < edit.newLength ? inner : edit.newLength),
        rewrittenLength,
      );
    }
    shift += edit.newLength - (edit.end - edit.start);
  }
  return _clamp(offset + shift, rewrittenLength);
}

int _clamp(int offset, int length) =>
    offset < 0 ? 0 : (offset > length ? length : offset);

class _StructuredValuesPanelState extends State<StructuredValuesPanel> {
  String? _source;
  StructuredValues? _values;
  _PanelState _panelState = _PanelState.invalid;
  final List<TextEditingController> _fields = <TextEditingController>[];
  bool _applied = false;
  bool _writeFailed = false;
  bool _writing = false;

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_onSourceChanged);
    _recompute();
  }

  @override
  void didUpdateWidget(covariant StructuredValuesPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    final controllerChanged = !identical(
      oldWidget.controller,
      widget.controller,
    );
    final sourceReplaced = oldWidget.sourceRevision != widget.sourceRevision;
    if (!controllerChanged && !sourceReplaced) return;
    if (controllerChanged) {
      oldWidget.controller.removeListener(_onSourceChanged);
      widget.controller.addListener(_onSourceChanged);
    }
    // Identical controller text and identical parsed identities are not
    // evidence of the same document: loading another file can produce the
    // same bytes. Discard fields, identities and status before reparsing, so a
    // pending edit never survives into the replacement document.
    _clearFields();
    _recompute();
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onSourceChanged);
    _clearFields();
    super.dispose();
  }

  void _clearFields() {
    for (final field in _fields) {
      field.dispose();
    }
    _fields.clear();
    _values = null;
  }

  void _onSourceChanged() {
    if (widget.controller.text == _source) return;
    // An apply writes through this controller: refresh its fields but keep the
    // applied status visible until the source changes again.
    setState(() => _recompute(clearStatus: !_writing));
  }

  /// Keeps translation fields only when every parsed label and decoded source
  /// value still appears in the same order; any other change starts fresh.
  void _recompute({bool clearStatus = true}) {
    final source = widget.controller.text;
    _source = source;
    if (clearStatus) {
      _applied = false;
      _writeFailed = false;
    }

    if (source.length > widget.sourceLimit) {
      _clearFields();
      _panelState = _PanelState.tooLarge;
      return;
    }
    late final StructuredValues parsed;
    try {
      parsed = widget.parse(source, widget.rowLimit);
    } on FormatException {
      _clearFields();
      _panelState = _PanelState.invalid;
      return;
    }
    if (parsed.values.length > widget.rowLimit) {
      _clearFields();
      _panelState = _PanelState.tooMany;
      return;
    }

    if (_values?.hasSameIdentities(parsed) != true) {
      _clearFields();
      for (var index = 0; index < parsed.values.length; index++) {
        _fields.add(TextEditingController());
      }
    }
    _values = parsed;
    _panelState = _PanelState.valid;
  }

  void _apply() {
    final values = _values;
    if (values == null) return;

    final translations = <int, String>{};
    final edits = <({int start, int end, int newLength})>[];
    final String rewritten;
    try {
      for (final value in values.values) {
        final translation = _fields[value.id].text;
        if (translation.isEmpty || translation == value.value) continue;
        translations[value.id] = translation;
        edits.add((
          start: value.start,
          end: value.end,
          newLength: values.encodedLength(value.id, translation),
        ));
      }
      if (translations.isEmpty) return;
      rewritten = values.apply(translations);
    } on StateError {
      // The format refused the translation (for example a character XML
      // cannot represent): keep the document untouched and say so.
      setState(() {
        _applied = false;
        _writeFailed = true;
      });
      return;
    }
    final selection = widget.controller.selection;
    final base = _mapOffset(selection.baseOffset, edits, rewritten.length);
    final extent = _mapOffset(selection.extentOffset, edits, rewritten.length);

    _writing = true;
    try {
      widget.controller.value = widget.controller.value.copyWith(
        text: rewritten,
        selection: TextSelection(
          baseOffset: base,
          extentOffset: extent,
          affinity: selection.affinity,
          isDirectional: selection.isDirectional,
        ),
        composing: TextRange.empty,
      );
    } finally {
      _writing = false;
    }
    setState(() {
      _applied = true;
      _writeFailed = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    // The collapsed header stays in normal keyboard traversal so it can be
    // reached and activated without a pointer.
    return ExpansionTile(
      key: ValueKey('${widget.keyPrefix}-panel'),
      initiallyExpanded: widget.initiallyExpanded,
      // A compact header keeps existing short-viewport geometry and focus
      // order intact while the panel stays visible and tappable.
      dense: true,
      visualDensity: VisualDensity.compact,
      minTileHeight: 0,
      tilePadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 0),
      title: Text(
        widget.strings.title,
        style: Theme.of(context).textTheme.labelSmall,
      ),
      // Defer rendering value labels until the tile mounts its body.
      children: [Builder(builder: _buildBody)],
    );
  }

  Widget _buildBody(BuildContext context) {
    final style = Theme.of(context).textTheme.bodySmall;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: switch (_panelState) {
          _PanelState.tooLarge => [Text(widget.strings.tooLarge, style: style)],
          _PanelState.tooMany => [Text(widget.strings.tooMany, style: style)],
          _PanelState.invalid => [Text(widget.strings.invalid, style: style)],
          _PanelState.valid => _validChildren(),
        },
      ),
    );
  }

  List<Widget> _validChildren() => [
    Text(widget.strings.available(_values!.values.length)),
    const SizedBox(height: 8),
    for (final value in _values!.values)
      Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              replaceUnpairedSurrogates(value.label),
              textDirection: firstStrongDirection(value.label),
              style: Theme.of(context).textTheme.labelMedium,
            ),
            Text(
              replaceUnpairedSurrogates(value.value),
              textDirection: firstStrongDirection(value.value),
              style: Theme.of(context).textTheme.bodySmall,
            ),
            const SizedBox(height: 4),
            // The field's base direction follows its content while it is
            // edited, so right-to-left values keep the caret and selection
            // behaviour of their script.
            ValueListenableBuilder<TextEditingValue>(
              valueListenable: _fields[value.id],
              builder: (context, field, _) => TextField(
                key: ValueKey<String>('${widget.keyPrefix}-field-${value.id}'),
                controller: _fields[value.id],
                textDirection: firstStrongDirection(field.text),
                autofillHints: null,
                enableIMEPersonalizedLearning:
                    widget.enableIMEPersonalizedLearning,
                minLines: 1,
                maxLines: 3,
                decoration: InputDecoration(
                  hintText: widget.strings.emptyHint,
                  border: const OutlineInputBorder(),
                ),
              ),
            ),
          ],
        ),
      ),
    Align(
      alignment: Alignment.centerLeft,
      child: OutlinedButton.icon(
        key: ValueKey('${widget.keyPrefix}-apply'),
        onPressed: _apply,
        icon: const Icon(Icons.check),
        label: Text(widget.strings.apply),
      ),
    ),
    if (_applied)
      Padding(
        padding: const EdgeInsets.only(top: 8),
        child: Text(widget.strings.applied),
      ),
    if (_writeFailed)
      Padding(
        padding: const EdgeInsets.only(top: 8),
        child: Text(
          widget.strings.writeFailed,
          style: TextStyle(color: Theme.of(context).colorScheme.error),
        ),
      ),
  ];
}
