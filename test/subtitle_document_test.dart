import 'package:flutter_test/flutter_test.dart';
import 'package:kotoha/segment_alignment.dart';
import 'package:kotoha/subtitle_document.dart';

const _srt =
    '1\r\n'
    '00:00:01,000 --> 00:00:02,500 X1:10 X2:20\r\n'
    'Hello\r\n'
    'second line\r\n'
    '\r\n'
    '2\r\n'
    '00:00:03,000 --> 00:00:04,000\r\n'
    'World\r\n';

const _webVtt =
    'WEBVTT - Kotoha fixture\n'
    'Kind: captions\n'
    'Language: ja\n'
    'X-TIMESTAMP-MAP=MPEGTS:900000,LOCAL:00:00:00.000\n'
    '\n'
    'intro\n'
    '00:01.000 --> 00:02.500 align:start position:10%\n'
    'Hello\n'
    'second line\n'
    '\n'
    '00:00:03.000 --> 00:00:04.000\n'
    'World\n';

void main() {
  group('parseSubtitleDocument', () {
    test('parses SRT cues with timings, text and settings', () {
      final document = parseSubtitleDocument(_srt)!;
      expect(document.format, SubtitleFormat.srt);
      expect(document.cues, hasLength(2));
      expect(document.cues.first.start, const Duration(seconds: 1));
      expect(document.cues.first.end, const Duration(milliseconds: 2500));
      expect(document.cues.first.text, 'Hello\nsecond line');
      expect(document.cues.first.settings, 'X1:10 X2:20');
      expect(document.cues.first.identifier, isNull);
      expect(document.cues.last.text, 'World');
      expect(document.header, isEmpty);
    });

    test('parses WebVTT with identifiers, settings and short stamps', () {
      final document = parseSubtitleDocument(_webVtt)!;
      expect(document.format, SubtitleFormat.webVtt);
      expect(document.cues, hasLength(2));
      expect(document.cues.first.identifier, 'intro');
      expect(document.cues.first.start, const Duration(seconds: 1));
      expect(document.cues.first.end, const Duration(milliseconds: 2500));
      expect(document.cues.first.settings, 'align:start position:10%');
      expect(document.cues.last.text, 'World');
      expect(document.headerSuffix, ' - Kotoha fixture');
      expect(document.header, [
        'Kind: captions',
        'Language: ja',
        'X-TIMESTAMP-MAP=MPEGTS:900000,LOCAL:00:00:00.000',
      ]);
    });

    test('preserves a tab-delimited WebVTT magic-line suffix', () {
      const source = 'WEBVTT\tchapters\n\n00:01.000 --> 00:02.000\nTitle';
      final document = parseSubtitleDocument(source)!;
      expect(document.headerSuffix, '\tchapters');
      final formatted = formatSubtitleDocument(
        document.format,
        document.cues,
        header: document.header,
        headerSuffix: document.headerSuffix,
      );
      expect(formatted.split('\n').first, 'WEBVTT\tchapters');
      expect(parseSubtitleDocument(formatted)?.headerSuffix, '\tchapters');
    });

    test('rejects cues with zero display duration in both formats', () {
      expect(
        parseSubtitleDocument(
          '1\n00:00:01,000 --> 00:00:01,000\nNo display interval',
        ),
        isNull,
      );
      expect(
        parseSubtitleDocument(
          'WEBVTT\n\n00:01.000 --> 00:01.000\nNo display interval',
        ),
        isNull,
      );
    });

    test('rejects anything it cannot rewrite without losing text', () {
      expect(parseSubtitleDocument(''), isNull);
      expect(parseSubtitleDocument('# Title\n\nParagraph.'), isNull);
      // A malformed later block rejects the whole document, not just the block.
      expect(
        parseSubtitleDocument('$_srt\n3\nnot a timing line\ntext'),
        isNull,
      );
      expect(
        parseSubtitleDocument('1\n00:00:02,000 --> 00:00:01,000\ntext'),
        isNull,
      );
      expect(
        parseSubtitleDocument('1\n00:00:01.000 --> 00:00:02.000\ntext'),
        isNull,
      );
      expect(parseSubtitleDocument('WEBVTT\n\nNOTE a comment\n'), isNull);
      expect(
        parseSubtitleDocument('WEBVTTtitled\n\n00:01.000 --> 00:02.000\nx'),
        isNull,
      );
    });

    test('refuses overlong sources and too many cues', () {
      expect(
        parseSubtitleDocument('a' * (maxSubtitleSourceLength + 1)),
        isNull,
      );
      final cues = [
        for (var index = 0; index < maxSubtitleCues + 1; index++)
          '${index + 1}\n00:00:01,000 --> 00:00:02,000\ntext',
      ].join('\n\n');
      expect(parseSubtitleDocument(cues), isNull);
    });
  });

  group('SubtitleCue WebVTT speaker editing', () {
    test('edits a whole-cue voice span without losing its payload', () {
      final cue = parseSubtitleDocument(
        'WEBVTT\n\n00:01.000 --> 00:02.000\n<v Alice>Hello',
      )!.cues.single;
      expect(cue.webVttSpeaker, 'Alice');
      expect(cue.webVttText, 'Hello');
      expect(cue.canEditWebVttSpeaker, isTrue);

      final renamed = cue.withWebVttSpeaker('Bob')!;
      expect(renamed.text, '<v Bob>Hello');
      expect(renamed.withWebVttSpeaker(null)!.text, 'Hello');
      expect(cue.withWebVttSpeaker('bad&name'), isNull);
      expect(cue.withWebVttSpeaker('bad\nname'), isNull);

      final plain = SubtitleCue(
        start: Duration.zero,
        end: const Duration(seconds: 1),
        text: 'Hello',
      );
      expect(plain.canEditWebVttSpeaker, isTrue);
      expect(plain.withWebVttSpeaker('Alice')!.text, '<v Alice>Hello</v>');
    });

    test('leaves classed and multi-voice markup uneditable', () {
      for (final text in [
        '<v.loud Alice>Hello</v>',
        '<v Alice>Hello</v><v Bob>Goodbye</v>',
        '<v Alice>Hello</v',
      ]) {
        final cue = SubtitleCue(
          start: Duration.zero,
          end: const Duration(seconds: 1),
          text: text,
        );
        expect(cue.canEditWebVttSpeaker, isFalse);
        expect(cue.withWebVttSpeaker('Bob'), isNull);
      }
    });

    test('merge keeps speaker spans scoped to their original cue text', () {
      final labeled = SubtitleCue(
        start: Duration.zero,
        end: const Duration(seconds: 1),
        text: '<v Alice>Hello',
      );
      final plain = SubtitleCue(
        start: const Duration(seconds: 1),
        end: const Duration(seconds: 2),
        text: 'Goodbye',
      );
      expect(
        labeled.mergeWith(plain, format: SubtitleFormat.webVtt)?.text,
        '<v Alice>Hello</v>\nGoodbye',
      );
      expect(
        plain.mergeWith(labeled, format: SubtitleFormat.webVtt)?.text,
        'Goodbye\n<v Alice>Hello</v>',
      );
      expect(
        labeled
            .mergeWith(
              plain.withText('<v Bob>Goodbye'),
              format: SubtitleFormat.webVtt,
            )
            ?.text,
        '<v Alice>Hello</v>\n<v Bob>Goodbye</v>',
      );

      final unsupported = labeled.withText('<v.loud Alice>Hello</v>');
      expect(
        unsupported.mergeWith(plain, format: SubtitleFormat.webVtt),
        isNull,
      );
    });

    test('split and merge keep one speaker span over the cue text', () {
      final cue = SubtitleCue(
        start: Duration.zero,
        end: const Duration(seconds: 4),
        text: '<v Alice>First line\nSecond line</v>',
      );
      final parts = cue.splitAtLineBreak(format: SubtitleFormat.webVtt)!;
      expect(parts.map((part) => part.text), [
        '<v Alice>First line</v>',
        '<v Alice>Second line</v>',
      ]);
      final merged = parts.first.mergeWith(
        parts.last,
        format: SubtitleFormat.webVtt,
      )!;
      expect(merged.text, '<v Alice>First line\nSecond line</v>');
      expect(merged.webVttSpeaker, 'Alice');
    });
  });

  group('formatSubtitleDocument', () {
    test('round-trips SRT and WebVTT through parse', () {
      for (final source in [_srt, _webVtt]) {
        final document = parseSubtitleDocument(source)!;
        final formatted = formatSubtitleDocument(
          document.format,
          document.cues,
          header: document.header,
          headerSuffix: document.headerSuffix,
        );
        final reparsed = parseSubtitleDocument(formatted)!;
        expect(reparsed.format, document.format);
        expect(reparsed.header, document.header);
        expect(reparsed.headerSuffix, document.headerSuffix);
        expect(reparsed.cues, hasLength(document.cues.length));
        for (var index = 0; index < document.cues.length; index++) {
          expect(reparsed.cues[index].start, document.cues[index].start);
          expect(reparsed.cues[index].end, document.cues[index].end);
          expect(reparsed.cues[index].text, document.cues[index].text);
          expect(
            reparsed.cues[index].identifier,
            document.cues[index].identifier,
          );
          expect(reparsed.cues[index].settings, document.cues[index].settings);
        }
      }
    });
  });

  group('subtitle cue editing', () {
    test('splits and merges while retaining WebVTT document metadata', () {
      const source =
          'WEBVTT - imported\n'
          'Kind: captions\n'
          '\n'
          '00:00.001 --> 00:00.008 align:start\n'
          'Line one\n'
          'Line two\n'
          '\n'
          '00:00.010 --> 00:00.015 align:start\n'
          'Line three';
      final document = parseSubtitleDocument(source)!;
      final parts = document.cues.first.splitAtLineBreak()!;
      expect(parts, hasLength(2));
      expect(parts.map((cue) => cue.text), ['Line one', 'Line two']);
      expect(parts.first.start, const Duration(milliseconds: 1));
      expect(parts.first.end, const Duration(milliseconds: 4));
      expect(parts.last.start, parts.first.end);
      expect(parts.last.end, const Duration(milliseconds: 8));
      expect(parts.map((cue) => cue.settings), ['align:start', 'align:start']);

      final joined = parts.first
          .mergeWith(parts.last)!
          .mergeWith(document.cues.last)!;
      expect(joined.start, const Duration(milliseconds: 1));
      expect(joined.end, const Duration(milliseconds: 15));
      expect(joined.text, 'Line one\nLine two\nLine three');
      final formatted = formatSubtitleDocument(
        document.format,
        [joined],
        header: document.header,
        headerSuffix: document.headerSuffix,
      );
      final roundTrip = parseSubtitleDocument(formatted)!;
      expect(roundTrip.header, document.header);
      expect(roundTrip.headerSuffix, document.headerSuffix);
      expect(roundTrip.cues.single.settings, 'align:start');
      expect(roundTrip.cues.single.text, joined.text);
    });

    test('edits WebVTT width while retaining the other cue settings', () {
      const cue = SubtitleCue(
        start: Duration(seconds: 1),
        end: Duration(seconds: 2),
        text: 'Caption',
        settings: 'align:start position:10%',
      );
      final sized = cue.withWebVttSizePercent('12.5')!;
      expect(sized.settings, 'align:start position:10% size:12.5%');
      expect(sized.webVttSizePercent, '12.5');
      final fullWidth = sized.withWebVttSizePercent('100')!;
      expect(fullWidth.settings, 'align:start position:10% size:100%');
      final zeroWidth = fullWidth.withWebVttSizePercent('0')!;
      expect(zeroWidth.webVttSizePercent, '0');
      expect(
        zeroWidth.withWebVttSizePercent(null)!.settings,
        'align:start position:10%',
      );
      expect(cue.withWebVttSizePercent(null), same(cue));
    });

    test(
      'refuses invalid or ambiguous WebVTT widths without rewriting them',
      () {
        const cue = SubtitleCue(
          start: Duration.zero,
          end: Duration(seconds: 1),
          text: 'Caption',
        );
        for (final value in ['-1', '100.01', 'NaN', '1e2', '100.']) {
          expect(cue.withWebVttSizePercent(value), isNull, reason: value);
        }
        for (final settings in [
          'align:start size:wide',
          'size:150%',
          'size:10% size:20%',
        ]) {
          final malformed = SubtitleCue(
            start: Duration.zero,
            end: const Duration(seconds: 1),
            text: 'Caption',
            settings: settings,
          );
          expect(malformed.webVttSizePercent, isNull, reason: settings);
          expect(
            malformed.withWebVttSizePercent('50'),
            isNull,
            reason: settings,
          );
          expect(
            malformed.withWebVttSizePercent(null),
            isNull,
            reason: settings,
          );
          final roundTrip = parseSubtitleDocument(
            formatSubtitleDocument(SubtitleFormat.webVtt, [malformed]),
          )!;
          expect(roundTrip.cues.single.settings, settings);
        }
      },
    );

    test('refuses ambiguous identifiers, settings and split points', () {
      const cue = SubtitleCue(
        start: Duration.zero,
        end: Duration(seconds: 2),
        text: 'First\nSecond',
      );
      expect(
        const SubtitleCue(
          start: Duration.zero,
          end: Duration(seconds: 2),
          text: 'First\nSecond',
          identifier: 'cue-id',
        ).splitAtLineBreak(),
        isNull,
      );
      expect(
        const SubtitleCue(
          start: Duration.zero,
          end: Duration(milliseconds: 1),
          text: 'First\nSecond',
        ).splitAtLineBreak(),
        isNull,
      );
      expect(
        const SubtitleCue(
          start: Duration.zero,
          end: Duration(seconds: 2),
          text: '  \nSecond',
        ).splitAtLineBreak(),
        isNull,
      );
      expect(
        cue.mergeWith(
          const SubtitleCue(
            start: Duration(seconds: 2),
            end: Duration(seconds: 3),
            text: 'Next',
            settings: 'align:start',
          ),
        ),
        isNull,
      );
      expect(
        cue.mergeWith(
          const SubtitleCue(
            start: Duration(seconds: 2),
            end: Duration(seconds: 3),
            text: 'Next',
            identifier: 'cue-id',
          ),
        ),
        isNull,
      );
    });
  });

  group('splitSubtitleTranslation', () {
    test('fills empty cue texts for an empty translation', () {
      expect(splitSubtitleTranslation('  ', 2), ['', '']);
    });

    test('reads cue texts from a translated subtitle', () {
      expect(splitSubtitleTranslation(_srt, 2), [
        'Hello\nsecond line',
        'World',
      ]);
      expect(splitSubtitleTranslation(_webVtt, 2), [
        'Hello\nsecond line',
        'World',
      ]);
    });

    test('refuses a subtitle with a different cue count', () {
      expect(splitSubtitleTranslation(_srt, 3), isNull);
    });

    test('falls back to blank-line parts for plain text', () {
      expect(splitSubtitleTranslation('one\n\ntwo', 2), ['one', 'two']);
      expect(splitSubtitleTranslation('one', 2), isNull);
    });
  });

  group('subtitleFileExtension', () {
    test('matches the parsed format and falls back to text', () {
      expect(subtitleFileExtension(_srt), '.srt');
      expect(subtitleFileExtension(_webVtt), '.vtt');
      expect(subtitleFileExtension('plain text'), '.txt');
      expect(subtitleFileExtension('1\nnot a cue'), '.txt');
    });
  });

  group('applySubtitleTranslation', () {
    test(
      'keeps a whole-cue WebVTT speaker out of translation and restores it',
      () {
        const source = 'WEBVTT\n\n00:01.000 --> 00:02.000\n<v Alice>Hello</v>';
        final document = parseSubtitleDocument(source)!;
        expect(splitSubtitleTranslation(source, 1), ['Hello']);
        final translated = applySubtitleTranslation(document, ['こんにちは']);
        expect(
          parseSubtitleDocument(translated)?.cues.single.text,
          '<v Alice>こんにちは</v>',
        );
        expect(splitSubtitleTranslation(translated, 1), ['こんにちは']);
      },
    );

    test('keeps source timings, format and settings', () {
      final source = parseSubtitleDocument(_webVtt)!;
      final applied = applySubtitleTranslation(source, [
        'こんにちは',
        ' World\n\nagain ',
      ]);
      final result = parseSubtitleDocument(applied)!;
      expect(result.format, SubtitleFormat.webVtt);
      expect(result.header, source.header);
      expect(result.headerSuffix, source.headerSuffix);
      expect(result.cues.first.identifier, 'intro');
      expect(result.cues.first.settings, 'align:start position:10%');
      expect(result.cues.first.start, source.cues.first.start);
      expect(result.cues.first.end, source.cues.first.end);
      expect(result.cues.first.text, 'こんにちは');
      expect(result.cues.last.text, 'World\nagain');
      expect(result.cues.last.start, source.cues.last.start);
    });
  });
}
