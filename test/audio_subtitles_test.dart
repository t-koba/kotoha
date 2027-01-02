import 'package:flutter_test/flutter_test.dart';
import 'package:kotoha/audio_subtitles.dart';
import 'package:kotoha/subtitle_document.dart';

void main() {
  test('keeps final segment text and builds Unicode sentence-timed cues', () {
    const transcript = 'Hi 👋! 次です。';
    final webVtt = timedSpeechTranscriptAsWebVtt(transcript, const [
      TimedSpeechSegment(
        startSeconds: 0,
        durationSeconds: 0.4,
        textRangeStart: 0,
        textRangeLength: 2,
      ),
      TimedSpeechSegment(
        startSeconds: 0.5,
        durationSeconds: 0.4,
        textRangeStart: 3,
        textRangeLength: 3,
      ),
      TimedSpeechSegment(
        startSeconds: 1.2,
        durationSeconds: 0.8,
        textRangeStart: 7,
        textRangeLength: 3,
      ),
    ]);

    final parsed = parseSubtitleDocument(webVtt);
    expect(parsed, isNotNull);
    expect(parsed!.format, SubtitleFormat.webVtt);
    expect(parsed.cues.map((cue) => cue.text), ['Hi 👋!', '次です。']);
    expect(parsed.cues.map((cue) => cue.start.inMilliseconds), [0, 1200]);
    expect(parsed.cues.map((cue) => cue.end.inMilliseconds), [900, 2000]);

    final srt = formatSubtitleDocument(SubtitleFormat.srt, parsed.cues);
    final parsedSrt = parseSubtitleDocument(srt);
    expect(parsedSrt, isNotNull);
    expect(parsedSrt!.format, SubtitleFormat.srt);
    final restored = parseSubtitleDocument(
      formatSubtitleDocument(SubtitleFormat.webVtt, parsedSrt.cues),
    );
    expect(restored, isNotNull);
    expect(restored!.cues.map((cue) => cue.text), ['Hi 👋!', '次です。']);
    expect(
      restored.cues.map(
        (cue) => [cue.start.inMilliseconds, cue.end.inMilliseconds],
      ),
      [
        [0, 900],
        [1200, 2000],
      ],
    );
  });

  test('recognizes closing quotes as part of a sentence boundary', () {
    const transcript = 'He said “go.”';
    final start = transcript.indexOf('go');
    final webVtt = timedSpeechTranscriptAsWebVtt(transcript, [
      TimedSpeechSegment(
        startSeconds: 0.2,
        durationSeconds: 0.5,
        textRangeStart: start,
        textRangeLength: 2,
      ),
    ]);

    final parsed = parseSubtitleDocument(webVtt);
    expect(parsed, isNotNull);
    expect(parsed!.cues.single.text, transcript);
  });

  test('bounds unpunctuated and long sentence cues using segment timing', () {
    const transcript = 'one two three four five six seven eight';
    const words = [
      'one',
      'two',
      'three',
      'four',
      'five',
      'six',
      'seven',
      'eight',
    ];
    final segments = <TimedSpeechSegment>[];
    var searchFrom = 0;
    for (var index = 0; index < words.length; index++) {
      final word = words[index];
      final textStart = transcript.indexOf(word, searchFrom);
      segments.add(
        TimedSpeechSegment(
          startSeconds: index.toDouble(),
          durationSeconds: 0.5,
          textRangeStart: textStart,
          textRangeLength: word.length,
        ),
      );
      searchFrom = textStart + word.length;
    }

    final parsed = parseSubtitleDocument(
      timedSpeechTranscriptAsWebVtt(transcript, segments),
    );
    expect(parsed, isNotNull);
    expect(parsed!.cues.map((cue) => cue.text), [
      'one two three four five',
      'six seven eight',
    ]);
    expect(parsed.cues.map((cue) => cue.start.inMilliseconds), [0, 5000]);
    expect(parsed.cues.map((cue) => cue.end.inMilliseconds), [4500, 7500]);
    expect(
      parsed.cues.every(
        (cue) => cue.end - cue.start <= const Duration(seconds: 5),
      ),
      isTrue,
    );

    final longSentence = parseSubtitleDocument(
      timedSpeechTranscriptAsWebVtt('$transcript.', segments),
    );
    expect(longSentence, isNotNull);
    expect(longSentence!.cues.map((cue) => cue.text), [
      'one two three four five',
      'six seven eight.',
    ]);
    expect(
      longSentence.cues.every(
        (cue) => cue.end - cue.start <= const Duration(seconds: 5),
      ),
      isTrue,
    );

    expect(
      () => timedSpeechTranscriptAsWebVtt('one utterance', const [
        TimedSpeechSegment(
          startSeconds: 0,
          durationSeconds: 5.1,
          textRangeStart: 0,
          textRangeLength: 13,
        ),
      ]),
      throwsA(isA<AudioSubtitleTimingUnavailable>()),
    );
  });

  test('fails closed for unusable segment timing and cue bounds', () {
    expect(
      () => timedSpeechTranscriptAsWebVtt('hello', const []),
      throwsA(isA<AudioSubtitleTimingUnavailable>()),
    );
    expect(
      () => timedSpeechTranscriptAsWebVtt('hello', const [
        TimedSpeechSegment(
          startSeconds: 0,
          durationSeconds: 0.5,
          textRangeStart: 4,
          textRangeLength: 2,
        ),
      ]),
      throwsA(isA<AudioSubtitleTimingUnavailable>()),
    );
    expect(
      () => timedSpeechTranscriptAsWebVtt('A. B.', const [
        TimedSpeechSegment(
          startSeconds: 1,
          durationSeconds: 0.5,
          textRangeStart: 0,
          textRangeLength: 1,
        ),
        TimedSpeechSegment(
          startSeconds: 0.5,
          durationSeconds: 0.5,
          textRangeStart: 3,
          textRangeLength: 1,
        ),
      ]),
      throwsA(isA<AudioSubtitleTimingUnavailable>()),
    );

    expect(
      () => timedSpeechTranscriptAsWebVtt(
        'x' * (maxSubtitleSourceLength + 1),
        const [
          TimedSpeechSegment(
            startSeconds: 0,
            durationSeconds: 0.5,
            textRangeStart: 0,
            textRangeLength: 1,
          ),
        ],
      ),
      throwsA(isA<AudioSubtitleTimingUnavailable>()),
    );

    final transcript = List.filled(201, 'A.').join(' ');
    final segments = List.generate(
      201,
      (index) => TimedSpeechSegment(
        startSeconds: index * 0.02,
        durationSeconds: 0.01,
        textRangeStart: index * 3,
        textRangeLength: 1,
      ),
    );
    expect(
      () => timedSpeechTranscriptAsWebVtt(transcript, segments),
      throwsA(isA<AudioSubtitleTimingUnavailable>()),
    );
  });
}
