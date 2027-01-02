import 'subtitle_document.dart';

/// A final Apple Speech segment with timing and a UTF-16 range in its text.
class TimedSpeechSegment {
  const TimedSpeechSegment({
    required this.startSeconds,
    required this.durationSeconds,
    required this.textRangeStart,
    required this.textRangeLength,
  });

  final double startSeconds;
  final double durationSeconds;
  final int textRangeStart;
  final int textRangeLength;
}

/// A final transcript did not contain usable source ranges or timing.
class AudioSubtitleTimingUnavailable extends FormatException {
  const AudioSubtitleTimingUnavailable()
    : super('Speech recognition did not return usable subtitle timing.');
}

const _maxExactMicroseconds = 9007199254740991;

int _microseconds(double seconds) {
  final value = seconds * Duration.microsecondsPerSecond;
  if (!value.isFinite || value < 0 || value > _maxExactMicroseconds) {
    throw const AudioSubtitleTimingUnavailable();
  }
  return value.round();
}

final RegExp _sentenceEnd = RegExp(
  r'\p{Sentence_Terminal}[\p{Close_Punctuation}\p{Final_Punctuation}\p{Quotation_Mark}]*$',
  unicode: true,
);

/// Builds an editable WebVTT source from final recognizer segments.
///
/// Segment ranges use UTF-16 offsets, as does Dart [String]. Text between
/// ranges stays in the cue, preserving the recognizer's spacing and
/// punctuation. Cues end only at recognized sentence-terminal punctuation;
/// an unfinished final sentence remains one editable cue.
String timedSpeechTranscriptAsWebVtt(
  String transcript,
  List<TimedSpeechSegment> segments,
) {
  if (transcript.trim().isEmpty ||
      transcript.length > maxSubtitleSourceLength ||
      segments.isEmpty) {
    throw const AudioSubtitleTimingUnavailable();
  }

  final cues = <SubtitleCue>[];
  var cueStart = 0;
  int? cueStartMicros;
  var cueEndMicros = 0;
  var previousRangeEnd = 0;
  var previousStartMicros = -1;

  for (var index = 0; index < segments.length; index++) {
    final segment = segments[index];
    final start = segment.startSeconds;
    final duration = segment.durationSeconds;
    final rangeStart = segment.textRangeStart;
    final rangeLength = segment.textRangeLength;
    if (!start.isFinite ||
        !duration.isFinite ||
        start < 0 ||
        duration <= 0 ||
        rangeStart < previousRangeEnd ||
        rangeStart < 0 ||
        rangeStart > transcript.length ||
        rangeLength <= 0 ||
        rangeLength > transcript.length - rangeStart) {
      throw const AudioSubtitleTimingUnavailable();
    }

    final endSeconds = start + duration;
    final startMicros = _microseconds(start);
    final endMicros = _microseconds(endSeconds);
    if (startMicros < previousStartMicros || endMicros <= startMicros) {
      throw const AudioSubtitleTimingUnavailable();
    }

    if (cueStartMicros == null) {
      cueStartMicros = startMicros;
      cueEndMicros = startMicros;
    }
    cueEndMicros = endMicros > cueEndMicros ? endMicros : cueEndMicros;
    final rangeEnd = rangeStart + rangeLength;
    previousRangeEnd = rangeEnd;
    previousStartMicros = startMicros;

    final textEnd = index + 1 < segments.length
        ? segments[index + 1].textRangeStart
        : transcript.length;
    if (textEnd < rangeEnd || textEnd > transcript.length) {
      throw const AudioSubtitleTimingUnavailable();
    }
    final cueText = transcript.substring(cueStart, textEnd);
    if (_sentenceEnd.hasMatch(cueText.trimRight())) {
      final visibleText = cueText.trimRight();
      if (visibleText.trim().isEmpty || cues.length >= maxSubtitleCues) {
        throw const AudioSubtitleTimingUnavailable();
      }
      cues.add(
        SubtitleCue(
          start: Duration(microseconds: cueStartMicros!),
          end: Duration(microseconds: cueEndMicros),
          text: visibleText,
        ),
      );
      cueStart = textEnd;
      cueStartMicros = null;
      cueEndMicros = 0;
    }
  }

  if (cueStart < transcript.length) {
    final text = transcript.substring(cueStart).trimRight();
    if (text.trim().isEmpty || cues.length >= maxSubtitleCues) {
      throw const AudioSubtitleTimingUnavailable();
    }
    cues.add(
      SubtitleCue(
        start: Duration(microseconds: cueStartMicros!),
        end: Duration(microseconds: cueEndMicros),
        text: text,
      ),
    );
  }
  if (cues.isEmpty || cues.any((cue) => cue.end <= cue.start)) {
    throw const AudioSubtitleTimingUnavailable();
  }
  final webVtt = formatSubtitleDocument(SubtitleFormat.webVtt, cues);
  if (parseSubtitleDocument(webVtt)?.format != SubtitleFormat.webVtt) {
    throw const AudioSubtitleTimingUnavailable();
  }
  return webVtt;
}
