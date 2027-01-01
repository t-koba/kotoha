/// Bounded SRT and WebVTT support for cue-wise translation and timing edits.
///
/// Parsing is strict: a document is accepted only when every block is a
/// well-formed cue, so text this library rewrites is never silently dropped.
/// Unsupported WebVTT constructs (NOTE, STYLE and REGION blocks) make the
/// document non-editable instead of being discarded. The optional WebVTT
/// magic-line suffix and header metadata (Kind, Language, X-TIMESTAMP-MAP,
/// ...) are kept verbatim so a rewrite never drops part of the document. The
/// bounds match segment editing.
library;

/// Longest subtitle source accepted for cue editing, in UTF-16 code units.
const int maxSubtitleSourceLength = 128 * 1024;

/// Most cues offered by cue editing.
const int maxSubtitleCues = 200;

/// The subtitle formats understood by cue editing.
enum SubtitleFormat { srt, webVtt }

/// One subtitle cue: a time range and the text shown during it.
class SubtitleCue {
  const SubtitleCue({
    required this.start,
    required this.end,
    required this.text,
    this.identifier,
    this.settings,
  });

  final Duration start;
  final Duration end;
  final String text;

  /// WebVTT cue identifier, preserved verbatim.
  final String? identifier;

  /// Cue settings after the end timestamp (WebVTT settings or SRT position
  /// coordinates), preserved verbatim.
  final String? settings;

  /// A simple whole-cue WebVTT voice annotation, if [text] has one.
  ///
  /// More complex voice markup remains available verbatim in [text] but is
  /// intentionally not exposed as one editable speaker.
  String? get webVttSpeaker => _parseWholeWebVttVoice(text)?.speaker.trim();

  /// Text inside a simple whole-cue WebVTT voice annotation, otherwise [text].
  String get webVttText => _parseWholeWebVttVoice(text)?.text ?? text;

  /// Whether a speaker can be edited without changing unsupported voice markup.
  bool get canEditWebVttSpeaker =>
      _parseWholeWebVttVoice(text) != null ||
      !_webVttVoiceTagPattern.hasMatch(text);

  /// Replaces, adds, or removes a simple whole-cue WebVTT voice annotation.
  ///
  /// Returns null for unsupported voice markup or an invalid speaker name.
  /// New annotations use a closing tag; an existing annotation keeps whether
  /// its closing tag was omitted.
  SubtitleCue? withWebVttSpeaker(String? speaker) {
    final voice = _parseWholeWebVttVoice(text);
    if (voice == null && _webVttVoiceTagPattern.hasMatch(text)) return null;
    final normalizedSpeaker = speaker?.trim();
    if (normalizedSpeaker != null &&
        !_isValidWebVttSpeaker(normalizedSpeaker)) {
      return null;
    }
    final content = voice?.text ?? text;
    if (normalizedSpeaker == null) return withText(content);
    final closing = voice?.closing ?? '</v>';
    return withText('<v $normalizedSpeaker>$content$closing');
  }

  /// Replaces translated WebVTT cue text while retaining a simple voice span.
  SubtitleCue withTranslatedWebVttText(String text) {
    final voice = _parseWholeWebVttVoice(this.text);
    if (voice == null) return withText(text);
    return withText('<v ${voice.speaker}>$text${voice.closing}');
  }

  SubtitleCue withText(String text) => SubtitleCue(
    start: start,
    end: end,
    text: text,
    identifier: identifier,
    settings: settings,
  );

  /// The explicit WebVTT `size` setting, without its percent sign.
  ///
  /// Invalid or duplicate settings are not interpreted as editable values.
  String? get webVttSizePercent {
    final rawSettings = settings;
    if (rawSettings == null) return null;
    final matches = _webVttSizeSettingPattern.allMatches(rawSettings).toList();
    if (matches.length != 1) return null;
    final setting = matches.single.group(0)!;
    final value = setting.substring('size:'.length);
    if (!value.endsWith('%')) return null;
    final percentage = value.substring(0, value.length - 1);
    return _isValidWebVttPercentage(percentage) ? percentage : null;
  }

  /// Sets or removes one WebVTT `size` setting without rewriting other tokens.
  ///
  /// Returns null for an invalid new value or ambiguous existing `size`
  /// settings. A malformed existing token is never silently replaced.
  SubtitleCue? withWebVttSizePercent(String? percentage) {
    if (percentage != null && !_isValidWebVttPercentage(percentage)) {
      return null;
    }
    final rawSettings = settings ?? '';
    final matches = _webVttSizeSettingPattern.allMatches(rawSettings).toList();
    if (matches.length > 1) return null;
    var updatedSettings = rawSettings;
    if (matches.isEmpty) {
      if (percentage == null) return this;
      updatedSettings = rawSettings.isEmpty
          ? 'size:$percentage%'
          : '$rawSettings size:$percentage%';
    } else {
      final match = matches.single;
      final setting = match.group(0)!;
      final value = setting.substring('size:'.length);
      if (!value.endsWith('%') ||
          !_isValidWebVttPercentage(value.substring(0, value.length - 1))) {
        return null;
      }
      updatedSettings = percentage == null
          ? rawSettings.replaceRange(match.start, match.end, '').trim()
          : rawSettings.replaceRange(
              match.start,
              match.end,
              'size:$percentage%',
            );
    }
    return SubtitleCue(
      start: start,
      end: end,
      text: text,
      identifier: identifier,
      settings: updatedSettings.isEmpty ? null : updatedSettings,
    );
  }

  /// Returns a cue with new times while preserving text and cue metadata.
  SubtitleCue withTiming({required Duration start, required Duration end}) =>
      SubtitleCue(
        start: start,
        end: end,
        text: text,
        identifier: identifier,
        settings: settings,
      );

  /// Splits a two-line cue at its existing line break and time midpoint.
  ///
  /// A cue identifier cannot safely be copied to both WebVTT cues, so cues
  /// with identifiers are not split. Empty lines and durations under 2 ms
  /// also have no unambiguous split point.
  List<SubtitleCue>? splitAtLineBreak({SubtitleFormat? format}) {
    if (identifier != null) return null;
    final webVtt = format == SubtitleFormat.webVtt;
    final voice = webVtt ? _parseWholeWebVttVoice(text) : null;
    if (webVtt && voice == null && _webVttVoiceTagPattern.hasMatch(text)) {
      return null;
    }
    final content = voice?.text ?? text;
    final lineBreak = content.indexOf('\n');
    if (lineBreak <= 0 || lineBreak == content.length - 1) return null;
    final firstText = content.substring(0, lineBreak);
    final secondText = content.substring(lineBreak + 1);
    if (firstText.trim().isEmpty || secondText.trim().isEmpty) return null;
    final duration = end - start;
    if (duration.inMilliseconds < 2) return null;
    final midpoint =
        start + Duration(milliseconds: duration.inMilliseconds ~/ 2);
    String cueText(String value) =>
        voice == null ? value : '<v ${voice.speaker}>$value${voice.closing}';
    return List.unmodifiable([
      SubtitleCue(
        start: start,
        end: midpoint,
        text: cueText(firstText),
        settings: settings,
      ),
      SubtitleCue(
        start: midpoint,
        end: end,
        text: cueText(secondText),
        settings: settings,
      ),
    ]);
  }

  /// Merges [next] while preserving both cues' complete time range.
  ///
  /// Different cue identifiers or settings would be lost or ambiguous, so
  /// they are not merged.
  SubtitleCue? mergeWith(SubtitleCue next, {SubtitleFormat? format}) {
    if (identifier != null ||
        next.identifier != null ||
        settings != next.settings) {
      return null;
    }
    String join(String first, String second) => first.isEmpty
        ? second
        : second.isEmpty
        ? first
        : '$first\n$second';
    var mergedText = join(text, next.text);
    if (format == SubtitleFormat.webVtt) {
      final firstVoice = _parseWholeWebVttVoice(text);
      final secondVoice = _parseWholeWebVttVoice(next.text);
      if ((firstVoice == null && _webVttVoiceTagPattern.hasMatch(text)) ||
          (secondVoice == null && _webVttVoiceTagPattern.hasMatch(next.text))) {
        return null;
      }
      String closedVoice(_WebVttVoiceSpan voice) =>
          '<v ${voice.speaker}>${voice.text}</v>';
      if (firstVoice != null && secondVoice != null) {
        mergedText = firstVoice.speaker.trim() == secondVoice.speaker.trim()
            ? '<v ${firstVoice.speaker}>${join(firstVoice.text, secondVoice.text)}</v>'
            : join(closedVoice(firstVoice), closedVoice(secondVoice));
      } else if (firstVoice != null) {
        mergedText = join(closedVoice(firstVoice), next.text);
      } else if (secondVoice != null) {
        mergedText = join(text, closedVoice(secondVoice));
      }
    }
    return SubtitleCue(
      start: start < next.start ? start : next.start,
      end: end > next.end ? end : next.end,
      text: mergedText,
      settings: settings,
    );
  }
}

/// A parsed subtitle document in one format.
class SubtitleDocument {
  const SubtitleDocument({
    required this.format,
    required this.cues,
    this.header = const [],
    this.headerSuffix = '',
  });

  final SubtitleFormat format;
  final List<SubtitleCue> cues;

  /// WebVTT header metadata lines between the magic line and the first blank
  /// line, preserved verbatim. Empty for SRT.
  final List<String> header;

  /// Exact optional suffix after `WEBVTT` on its magic line, including its
  /// leading space or tab. Empty when the suffix is absent or for SRT.
  final String headerSuffix;
}

typedef _WebVttVoiceSpan = ({String speaker, String text, String closing});

final RegExp _timestampPattern = RegExp(
  r'^(?:(\d{1,3}):)?([0-5]\d):([0-5]\d)([.,])(\d{3})$',
);
final RegExp _webVttVoiceTagPattern = RegExp(r'<v(?=[\t .>])');
final RegExp _webVttWholeVoicePattern = RegExp(
  r'^<v[ \t]+([^<>]+)>(.*?)(</v>)?$',
  dotAll: true,
);
final RegExp _webVttSpeakerForbiddenPattern = RegExp(r'[&<>\r\n\t]');
final RegExp _webVttSizeSettingPattern = RegExp(r'(?<!\S)size:\S+');
final RegExp _webVttPercentagePattern = RegExp(r'^[0-9]+(?:\.[0-9]+)?$');

_WebVttVoiceSpan? _parseWholeWebVttVoice(String text) {
  final match = _webVttWholeVoicePattern.firstMatch(text);
  if (match == null) return null;
  final speaker = match.group(1)!;
  final content = match.group(2)!;
  final closing = match.group(3) ?? '';
  if (!_isValidWebVttSpeaker(speaker) ||
      _webVttVoiceTagPattern.hasMatch(content) ||
      content.contains('</v')) {
    return null;
  }
  return (speaker: speaker, text: content, closing: closing);
}

bool _isValidWebVttSpeaker(String value) =>
    value.trim().isNotEmpty && !_webVttSpeakerForbiddenPattern.hasMatch(value);

bool _isValidWebVttPercentage(String value) {
  if (!_webVttPercentagePattern.hasMatch(value)) return false;
  final percentage = double.tryParse(value);
  return percentage != null &&
      percentage.isFinite &&
      percentage >= 0 &&
      percentage <= 100;
}

/// Parses one timestamp using [format]'s strict separator and field rules.
Duration? parseSubtitleTimestamp(String value, SubtitleFormat format) {
  final match = _timestampPattern.firstMatch(value.trim());
  if (match == null) return null;
  final separator = match.group(4)!;
  if (format == SubtitleFormat.srt) {
    if (separator != ',' || match.group(1) == null) return null;
  } else if (separator != '.') {
    return null;
  }
  return Duration(
    hours: int.parse(match.group(1) ?? '0'),
    minutes: int.parse(match.group(2)!),
    seconds: int.parse(match.group(3)!),
    milliseconds: int.parse(match.group(5)!),
  );
}

/// Formats a timestamp using [format]'s separator and millisecond precision.
String formatSubtitleTimestamp(Duration value, SubtitleFormat format) {
  final separator = format == SubtitleFormat.srt ? ',' : '.';
  return '${value.inHours.toString().padLeft(2, '0')}:'
      '${value.inMinutes.remainder(60).toString().padLeft(2, '0')}:'
      '${value.inSeconds.remainder(60).toString().padLeft(2, '0')}'
      '$separator'
      '${value.inMilliseconds.remainder(1000).toString().padLeft(3, '0')}';
}

class _Timing {
  const _Timing(this.start, this.end, this.settings);

  final Duration start;
  final Duration end;
  final String? settings;
}

_Timing? _parseTimingLine(String line, SubtitleFormat format) {
  final arrow = line.indexOf('-->');
  if (arrow < 0) return null;
  final start = parseSubtitleTimestamp(line.substring(0, arrow), format);
  final rest = line.substring(arrow + 3).trim();
  final space = rest.indexOf(RegExp(r'\s'));
  final endText = space < 0 ? rest : rest.substring(0, space);
  final settings = space < 0 ? '' : rest.substring(space).trim();
  final end = parseSubtitleTimestamp(endText, format);
  if (start == null || end == null || end <= start) return null;
  return _Timing(start, end, settings.isEmpty ? null : settings);
}

SubtitleCue? _parseBlock(List<String> block, SubtitleFormat format) {
  if (format == SubtitleFormat.srt) {
    if (block.length < 2) return null;
    if (!RegExp(r'^\d+$').hasMatch(block.first.trim())) return null;
    final timing = _parseTimingLine(block[1], format);
    if (timing == null) return null;
    return SubtitleCue(
      start: timing.start,
      end: timing.end,
      text: block.skip(2).join('\n'),
      settings: timing.settings,
    );
  }
  final head = block.first.trim();
  if (head == 'STYLE' ||
      head == 'REGION' ||
      head == 'NOTE' ||
      head.startsWith('NOTE ') ||
      head.startsWith('NOTE\t')) {
    return null;
  }
  var line = 0;
  String? identifier;
  if (!block.first.contains('-->')) {
    if (block.length < 2) return null;
    identifier = block.first;
    line = 1;
  }
  final timing = _parseTimingLine(block[line], format);
  if (timing == null) return null;
  return SubtitleCue(
    start: timing.start,
    end: timing.end,
    text: block.skip(line + 1).join('\n'),
    identifier: identifier,
    settings: timing.settings,
  );
}

/// Parses [source] as an SRT or WebVTT subtitle document.
///
/// Returns null when the text is not a subtitle document this library can
/// rewrite safely: over [maxSubtitleSourceLength], more than [maxSubtitleCues]
/// cues, empty, or containing any block it does not understand.
SubtitleDocument? parseSubtitleDocument(String source) {
  if (source.length > maxSubtitleSourceLength) return null;
  var text = source.replaceAll('\r\n', '\n').replaceAll('\r', '\n');
  if (text.startsWith('\ufeff')) text = text.substring(1);
  final lines = text.split('\n');
  final first = lines.firstWhere(
    (line) => line.trim().isNotEmpty,
    orElse: () => '',
  );
  final format = first.trimLeft().startsWith('WEBVTT')
      ? SubtitleFormat.webVtt
      : SubtitleFormat.srt;
  final header = <String>[];
  var headerSuffix = '';
  var index = 0;
  if (format == SubtitleFormat.webVtt) {
    final magicLine = lines.first;
    if (!magicLine.startsWith('WEBVTT')) return null;
    headerSuffix = magicLine.substring('WEBVTT'.length);
    if (headerSuffix.isNotEmpty &&
        !headerSuffix.startsWith(' ') &&
        !headerSuffix.startsWith('\t')) {
      return null;
    }
    index = 1;
    while (index < lines.length && lines[index].trim().isNotEmpty) {
      header.add(lines[index]);
      index++;
    }
  }
  final cues = <SubtitleCue>[];
  while (index < lines.length) {
    while (index < lines.length && lines[index].trim().isEmpty) {
      index++;
    }
    if (index >= lines.length) break;
    final block = <String>[];
    while (index < lines.length && lines[index].trim().isNotEmpty) {
      block.add(lines[index]);
      index++;
    }
    final cue = _parseBlock(block, format);
    if (cue == null || cues.length >= maxSubtitleCues) return null;
    cues.add(cue);
  }
  if (cues.isEmpty) return null;
  return SubtitleDocument(
    format: format,
    cues: cues,
    header: header,
    headerSuffix: headerSuffix,
  );
}

/// Writes [cues] as a subtitle document in [format].
///
/// [headerSuffix] carries the exact optional text after `WEBVTT` on the
/// magic line, including its leading space or tab. [header] carries WebVTT
/// metadata lines, written verbatim after that line. Cue text must not
/// contain a blank line: a blank line
/// separates cues. Use the cue-editing apply path, which removes them, when
/// text comes from a multi-line field.
String formatSubtitleDocument(
  SubtitleFormat format,
  List<SubtitleCue> cues, {
  List<String> header = const [],
  String headerSuffix = '',
}) {
  final buffer = StringBuffer();
  if (format == SubtitleFormat.webVtt) {
    buffer.write('WEBVTT$headerSuffix\n');
    for (final line in header) {
      buffer.writeln(line);
    }
    buffer.writeln();
  }
  for (var index = 0; index < cues.length; index++) {
    final cue = cues[index];
    if (format == SubtitleFormat.srt) {
      buffer.writeln(index + 1);
    } else if (cue.identifier != null) {
      buffer.writeln(cue.identifier);
    }
    buffer
      ..write(formatSubtitleTimestamp(cue.start, format))
      ..write(' --> ')
      ..write(formatSubtitleTimestamp(cue.end, format));
    if (cue.settings != null) buffer.write(' ${cue.settings}');
    buffer.writeln();
    if (cue.text.isNotEmpty) buffer.writeln(cue.text);
    if (index < cues.length - 1) buffer.writeln();
  }
  return buffer.toString();
}

/// The file extension matching [text] as a subtitle document, or `.txt`.
String subtitleFileExtension(String text) {
  final format = parseSubtitleDocument(text)?.format;
  return switch (format) {
    SubtitleFormat.srt => '.srt',
    SubtitleFormat.webVtt => '.vtt',
    null => '.txt',
  };
}

/// The label for one cue: source text under its time range.
String subtitleCueLabel(SubtitleCue cue, {SubtitleFormat? format}) {
  final timing =
      '${formatSubtitleTimestamp(cue.start, SubtitleFormat.webVtt)} → '
      '${formatSubtitleTimestamp(cue.end, SubtitleFormat.webVtt)}';
  final isWebVtt = format == SubtitleFormat.webVtt;
  final text = isWebVtt ? cue.webVttText : cue.text;
  final speaker = isWebVtt ? cue.webVttSpeaker : null;
  final labeledText = speaker == null ? text : '$speaker: $text';
  return labeledText.isEmpty ? timing : '$timing\n$labeledText';
}
