part of '../main.dart';

/// Edits one translation as one field per source segment.
///
/// Returns the joined translation when applied, or null when cancelled. Each
/// field is prefilled from [initial], which the caller aligned with
/// [segments] beforehand; empty segments are omitted from the joined result.
class _TranslationSegmentsDialog extends StatefulWidget {
  const _TranslationSegmentsDialog({
    required this.segments,
    required this.initial,
    required this.inputEnabled,
    required this.enableIMEPersonalizedLearning,
    this.notice,
  });

  final List<SourceSegment> segments;
  final List<String> initial;

  /// Whether the workspace accepts input right now (the app is resumed).
  final bool Function() inputEnabled;

  /// The workspace's IME privacy setting, applied to every field.
  final bool enableIMEPersonalizedLearning;

  /// Explains how [initial] relates to [segments] when they do not align.
  final String? notice;

  @override
  State<_TranslationSegmentsDialog> createState() =>
      _TranslationSegmentsDialogState();
}

class _TranslationSegmentsDialogState
    extends State<_TranslationSegmentsDialog> {
  late final List<TextEditingController> _fields = [
    for (var index = 0; index < widget.segments.length; index++)
      TextEditingController(text: widget.initial[index]),
  ];

  late bool _resumed = widget.inputEnabled();
  late final AppLifecycleListener _lifecycle = AppLifecycleListener(
    onStateChange: (state) =>
        setState(() => _resumed = state == AppLifecycleState.resumed),
  );

  @override
  void initState() {
    super.initState();
    _lifecycle;
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    for (final field in _fields) {
      field.dispose();
    }
    super.dispose();
  }

  bool get _hasText => _fields.any((field) => field.text.trim().isNotEmpty);

  @override
  Widget build(BuildContext context) {
    final strings = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    return AlertDialog(
      title: Text(strings.segmentTranslationTitle),
      content: SizedBox(
        width: double.maxFinite,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (widget.notice != null) ...[
              Text(widget.notice!),
              const SizedBox(height: 12),
            ],
            Flexible(
              child: ListView.separated(
                shrinkWrap: true,
                itemCount: widget.segments.length,
                separatorBuilder: (context, index) =>
                    const SizedBox(height: 16),
                itemBuilder: (context, index) => Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      widget.segments[index].text,
                      textDirection: firstStrongDirection(
                        widget.segments[index].text,
                      ),
                      style: theme.textTheme.bodySmall,
                    ),
                    const SizedBox(height: 4),
                    TextField(
                      key: ValueKey('segment-translation-field-$index'),
                      controller: _fields[index],
                      minLines: 1,
                      maxLines: 4,
                      decoration: InputDecoration(
                        labelText: strings.segmentTranslationNumber(index + 1),
                        border: const OutlineInputBorder(),
                      ),
                      readOnly: !_resumed,
                      autofillHints: null,
                      enableIMEPersonalizedLearning:
                          widget.enableIMEPersonalizedLearning,
                      textDirection: firstStrongDirection(_fields[index].text),
                      onChanged: (value) => setState(() {}),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          key: const ValueKey('segment-translation-cancel'),
          onPressed: () => Navigator.pop(context),
          child: Text(strings.cancelImport),
        ),
        TextButton(
          key: const ValueKey('segment-translation-apply'),
          onPressed: _hasText
              ? () => Navigator.pop(
                  context,
                  joinSegments(_fields.map((field) => field.text)),
                )
              : null,
          child: Text(strings.segmentTranslationApply),
        ),
      ],
    );
  }
}
