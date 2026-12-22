import 'package:flutter_test/flutter_test.dart';
import 'package:kotoha/segment_alignment.dart';

void main() {
  group('sourceSegments', () {
    test('keeps source blocks in order with their ranges', () {
      const source = '# Title\n\nFirst paragraph.\n\nSecond paragraph.';
      final segments = sourceSegments(source)!;
      expect(segments.map((segment) => segment.text), [
        'Title',
        'First paragraph.',
        'Second paragraph.',
      ]);
      for (final segment in segments) {
        expect(
          source.substring(segment.start, segment.end),
          contains(segment.text),
        );
      }
    });

    test('refuses overlong sources and too many segments', () {
      expect(sourceSegments('a' * (maxSegmentSourceLength + 1)), isNull);
      final many = List.filled(
        maxSourceSegments + 1,
        'paragraph.',
      ).join('\n\n');
      expect(sourceSegments(many), isNull);
    });
  });

  group('splitTranslation', () {
    test('fills empty segments for an empty translation', () {
      expect(splitTranslation('  ', 3), ['', '', '']);
    });

    test('splits on blank lines into the source segment count', () {
      expect(splitTranslation('one\n\n two \n\n\nthree', 3), [
        'one',
        'two',
        'three',
      ]);
    });

    test('recognizes CRLF blank lines', () {
      expect(splitTranslation('one\r\n\r\ntwo\r\n\r\nthree', 3), [
        'one',
        'two',
        'three',
      ]);
    });

    test('keeps empty parts in place', () {
      expect(splitTranslation('one\n\n\n\nthree', 3), ['one', '', 'three']);
    });

    test('refuses a translation that does not match the segment count', () {
      expect(splitTranslation('one\n\ntwo', 3), isNull);
    });
  });

  group('joinSegments', () {
    test('keeps every segment position through a round trip', () {
      final joined = joinSegments(['one', '', 'three']);
      expect(joined, 'one\n\n\n\nthree');
      expect(splitTranslation(joined, 3), ['one', '', 'three']);
    });
  });
}
