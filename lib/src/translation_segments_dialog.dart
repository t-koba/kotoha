part of '../main.dart';

/// Edits one translation as one field per source segment or subtitle cue.
///
/// A rejected apply leaves all fields available to copy before closing.
class _TranslationSegmentsDialog extends StatefulWidget {
  const _TranslationSegmentsDialog({
    required this.labels,
    required this.initial,
    required this.apply,
    required this.inputEnabled,
    required this.enableIMEPersonalizedLearning,
    this.notice,
  });

  /// One source label per field: the segment text, or a cue's timing and text.
  final List<String> labels;
  final List<String> initial;
  final bool Function(List<String>) apply;

  /// Whether the workspace accepts input right now (the app is resumed).
  final bool Function() inputEnabled;

  /// The workspace's IME privacy setting, applied to every field.
  final bool enableIMEPersonalizedLearning;

  /// Explains how [initial] relates to [labels] when they do not align.
  final String? notice;

  @override
  State<_TranslationSegmentsDialog> createState() =>
      _TranslationSegmentsDialogState();
}

class _TranslationSegmentsDialogState
    extends State<_TranslationSegmentsDialog> {
  late final List<TextEditingController> _fields = [
    for (var index = 0; index < widget.labels.length; index++)
      TextEditingController(text: widget.initial[index]),
  ];

  bool _stale = false;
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
    final notice = _stale ? strings.segmentTranslationChanged : widget.notice;
    return AlertDialog(
      title: Text(strings.segmentTranslationTitle),
      content: SizedBox(
        width: double.maxFinite,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (notice != null) ...[
              Semantics(liveRegion: true, child: Text(notice)),
              const SizedBox(height: 12),
            ],
            Flexible(
              child: ListView.separated(
                shrinkWrap: true,
                itemCount: widget.labels.length,
                separatorBuilder: (context, index) =>
                    const SizedBox(height: 16),
                itemBuilder: (context, index) => Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      widget.labels[index],
                      textDirection: firstStrongDirection(widget.labels[index]),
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
          onPressed: _resumed && !_stale && _hasText
              ? () {
                  if (!widget.inputEnabled()) return;
                  if (widget.apply([for (final field in _fields) field.text])) {
                    Navigator.pop(context);
                  } else {
                    setState(() => _stale = true);
                  }
                }
              : null,
          child: Text(strings.segmentTranslationApply),
        ),
      ],
    );
  }
}
