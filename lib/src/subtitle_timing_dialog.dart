part of '../main.dart';

/// Edits subtitle cue times in a draft; the document changes only on apply.
class _SubtitleTimingDialog extends StatefulWidget {
  const _SubtitleTimingDialog({
    required this.document,
    required this.enableIMEPersonalizedLearning,
  });

  final SubtitleDocument document;
  final bool enableIMEPersonalizedLearning;

  @override
  State<_SubtitleTimingDialog> createState() => _SubtitleTimingDialogState();
}

class _SubtitleTimingDialogState extends State<_SubtitleTimingDialog> {
  late final List<SubtitleCue> _cues = List.of(widget.document.cues);
  late final TextEditingController _start = TextEditingController();
  late final TextEditingController _end = TextEditingController();
  late final TextEditingController _width = TextEditingController();
  late final TextEditingController _speaker = TextEditingController();
  String _initialWidth = '';
  String _initialSpeaker = '';
  int _index = 0;
  String? _error;
  late bool _resumed = appResumed;
  late final AppLifecycleListener _lifecycle = AppLifecycleListener(
    onStateChange: (state) =>
        setState(() => _resumed = state == AppLifecycleState.resumed),
  );

  @override
  void initState() {
    super.initState();
    _loadCue();
    _lifecycle;
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    _start.dispose();
    _end.dispose();
    _width.dispose();
    _speaker.dispose();
    super.dispose();
  }

  void _loadCue() {
    final cue = _cues[_index];
    _start.text = formatSubtitleTimestamp(cue.start, widget.document.format);
    _end.text = formatSubtitleTimestamp(cue.end, widget.document.format);
    _width.text = cue.webVttSizePercent ?? '';
    _initialWidth = _width.text.trim();
    _speaker.text = widget.document.format == SubtitleFormat.webVtt
        ? cue.webVttSpeaker ?? ''
        : '';
    _initialSpeaker = _speaker.text.trim();
    _error = null;
  }

  bool _saveCue() {
    final strings = AppLocalizations.of(context)!;
    final start = parseSubtitleTimestamp(_start.text, widget.document.format);
    final end = parseSubtitleTimestamp(_end.text, widget.document.format);
    if (start == null || end == null || end <= start) {
      _error = strings.subtitleTimingInvalid;
      return false;
    }
    var cue = _cues[_index].withTiming(start: start, end: end);
    if (widget.document.format == SubtitleFormat.webVtt &&
        _width.text.trim() != _initialWidth) {
      final value = _width.text.trim();
      final updated = cue.withWebVttSizePercent(value.isEmpty ? null : value);
      if (updated == null) {
        _error = strings.subtitleTimingWidthInvalid;
        return false;
      }
      cue = updated;
    }
    if (widget.document.format == SubtitleFormat.webVtt &&
        _speaker.text.trim() != _initialSpeaker) {
      final value = _speaker.text.trim();
      final updated = cue.withWebVttSpeaker(value.isEmpty ? null : value);
      if (updated == null) {
        _error = strings.subtitleTimingSpeakerInvalid;
        return false;
      }
      cue = updated;
    }
    _cues[_index] = cue;
    _initialWidth = _width.text.trim();
    _initialSpeaker = _speaker.text.trim();
    _error = null;
    return true;
  }

  bool get _canSplit =>
      _cues.length < maxSubtitleCues &&
      _cues[_index].splitAtLineBreak(format: widget.document.format) != null;

  bool get _canMerge =>
      _index + 1 < _cues.length &&
      _cues[_index].mergeWith(
            _cues[_index + 1],
            format: widget.document.format,
          ) !=
          null;

  void _move(int delta) {
    final next = _index + delta;
    if (!_resumed || next < 0 || next >= _cues.length) return;
    if (!_saveCue()) {
      setState(() {});
      return;
    }
    setState(() {
      _index = next;
      _loadCue();
    });
  }

  void _splitCue() {
    if (!_resumed || !_saveCue()) {
      setState(() {});
      return;
    }
    final parts = _cues[_index].splitAtLineBreak(
      format: widget.document.format,
    );
    if (parts == null || _cues.length >= maxSubtitleCues) return;
    setState(() {
      _cues.replaceRange(_index, _index + 1, parts);
      _index++;
      _loadCue();
    });
  }

  void _mergeWithNext() {
    if (!_resumed || !_saveCue()) {
      setState(() {});
      return;
    }
    final merged = _cues[_index].mergeWith(
      _cues[_index + 1],
      format: widget.document.format,
    );
    if (merged == null) return;
    setState(() {
      _cues[_index] = merged;
      _cues.removeAt(_index + 1);
      _loadCue();
    });
  }

  void _apply() {
    if (!_resumed || !appResumed) return;
    if (!_saveCue()) {
      setState(() {});
      return;
    }
    Navigator.pop<List<SubtitleCue>>(context, List.unmodifiable(_cues));
  }

  @override
  Widget build(BuildContext context) {
    final strings = AppLocalizations.of(context)!;
    final cue = _cues[_index];
    final previewText = widget.document.format == SubtitleFormat.webVtt
        ? cue.webVttText
        : cue.text;
    final speaker = widget.document.format == SubtitleFormat.webVtt
        ? cue.webVttSpeaker
        : null;
    final preview = speaker == null ? previewText : '$speaker: $previewText';
    final theme = Theme.of(context);
    return AlertDialog(
      scrollable: true,
      title: Text(strings.subtitleTimingTitle),
      content: SizedBox(
        width: double.maxFinite,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                IconButton(
                  key: const ValueKey('subtitle-timing-previous'),
                  tooltip: strings.subtitleTimingPreviousCue,
                  onPressed: _resumed && _index > 0 ? () => _move(-1) : null,
                  icon: const Icon(Icons.chevron_left),
                ),
                Expanded(
                  child: Text(
                    strings.subtitleTimingCueNumber(_index + 1, _cues.length),
                    textAlign: TextAlign.center,
                    style: theme.textTheme.titleSmall,
                  ),
                ),
                IconButton(
                  key: const ValueKey('subtitle-timing-next'),
                  tooltip: strings.subtitleTimingNextCue,
                  onPressed: _resumed && _index + 1 < _cues.length
                      ? () => _move(1)
                      : null,
                  icon: const Icon(Icons.chevron_right),
                ),
              ],
            ),
            if (preview.isNotEmpty) ...[
              Text(
                preview,
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
                textDirection: firstStrongDirection(preview),
                style: theme.textTheme.bodySmall,
              ),
              const SizedBox(height: 8),
            ],
            Wrap(
              alignment: WrapAlignment.center,
              spacing: 12,
              children: [
                IconButton(
                  key: const ValueKey('subtitle-timing-split'),
                  tooltip: strings.subtitleTimingSplitCue,
                  onPressed: _resumed && _canSplit ? _splitCue : null,
                  icon: const Icon(Icons.call_split),
                ),
                IconButton(
                  key: const ValueKey('subtitle-timing-merge'),
                  tooltip: strings.subtitleTimingMergeNextCue,
                  onPressed: _resumed && _canMerge ? _mergeWithNext : null,
                  icon: const Icon(Icons.call_merge),
                ),
              ],
            ),
            const SizedBox(height: 4),
            TextField(
              key: const ValueKey('subtitle-timing-start'),
              controller: _start,
              readOnly: !_resumed,
              keyboardType: TextInputType.datetime,
              autofillHints: null,
              enableIMEPersonalizedLearning:
                  widget.enableIMEPersonalizedLearning,
              decoration: InputDecoration(
                labelText: strings.subtitleTimingStart,
                border: const OutlineInputBorder(),
              ),
              onChanged: (_) => setState(() => _error = null),
            ),
            const SizedBox(height: 12),
            TextField(
              key: const ValueKey('subtitle-timing-end'),
              controller: _end,
              readOnly: !_resumed,
              keyboardType: TextInputType.datetime,
              autofillHints: null,
              enableIMEPersonalizedLearning:
                  widget.enableIMEPersonalizedLearning,
              decoration: InputDecoration(
                labelText: strings.subtitleTimingEnd,
                border: const OutlineInputBorder(),
              ),
              onChanged: (_) => setState(() => _error = null),
            ),
            if (widget.document.format == SubtitleFormat.webVtt) ...[
              const SizedBox(height: 12),
              TextField(
                key: const ValueKey('subtitle-timing-speaker'),
                controller: _speaker,
                enabled: cue.canEditWebVttSpeaker,
                readOnly: !_resumed,
                keyboardType: TextInputType.text,
                autofillHints: null,
                enableIMEPersonalizedLearning:
                    widget.enableIMEPersonalizedLearning,
                decoration: InputDecoration(
                  labelText: strings.subtitleTimingSpeaker,
                  helperText: cue.canEditWebVttSpeaker
                      ? null
                      : strings.subtitleTimingSpeakerUnsupported,
                  border: const OutlineInputBorder(),
                ),
                onChanged: (_) => setState(() => _error = null),
              ),
              const SizedBox(height: 12),
              TextField(
                key: const ValueKey('subtitle-timing-width'),
                controller: _width,
                readOnly: !_resumed,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                autofillHints: null,
                enableIMEPersonalizedLearning:
                    widget.enableIMEPersonalizedLearning,
                decoration: InputDecoration(
                  labelText: strings.subtitleTimingWidth,
                  helperText: strings.subtitleTimingWidthHint,
                  border: const OutlineInputBorder(),
                ),
                onChanged: (_) => setState(() => _error = null),
              ),
            ],
            if (_error != null) ...[
              const SizedBox(height: 8),
              Semantics(liveRegion: true, child: Text(_error!)),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          key: const ValueKey('subtitle-timing-cancel'),
          onPressed: () => Navigator.pop(context),
          child: Text(strings.cancelImport),
        ),
        TextButton(
          key: const ValueKey('subtitle-timing-apply'),
          onPressed: _resumed ? _apply : null,
          child: Text(strings.subtitleTimingApply),
        ),
      ],
    );
  }
}
