import 'document_blocks.dart';

/// Longest source accepted by segment editing, in UTF-16 code units.
const int maxSegmentSourceLength = 128 * 1024;

/// Most source segments offered by segment editing.
const int maxSourceSegments = 200;

/// One source block offered for segment-by-segment translation.
///
/// [text] is the block's label text (Markdown markers and fences removed);
/// [start] and [end] are its UTF-16 range in the source, [end] exclusive.
class SourceSegment {
  const SourceSegment({
    required this.text,
    required this.start,
    required this.end,
  });

  final String text;
  final int start;
  final int end;
}

/// Segments of [source] for segment editing, or null when the source is over
/// [maxSegmentSourceLength] or has more than [maxSourceSegments] blocks.
List<SourceSegment>? sourceSegments(String source) {
  if (source.length > maxSegmentSourceLength) return null;
  final blocks = parseDocumentBlocks(source);
  if (blocks.length > maxSourceSegments) return null;
  return [
    for (final block in blocks)
      SourceSegment(text: block.text, start: block.start, end: block.end),
  ];
}

/// Splits [translation] at blank lines into exactly [count] segments.
///
/// Blank lines are matched with either LF or CRLF endings. An empty
/// translation yields [count] empty segments, and empty parts are kept so an
/// untranslated segment keeps its position. Returns null when the text has a
/// different number of blank-line-separated parts, so a caller never silently
/// reassigns text to the wrong source segment.
List<String>? splitTranslation(String translation, int count) {
  if (translation.trim().isEmpty) return List<String>.filled(count, '');
  final parts = translation
      .split(RegExp(r'\r?\n[ \t]*\r?\n'))
      .map((part) => part.trim())
      .toList();
  return parts.length == count ? parts : null;
}

/// Joins every segment in source order, a blank line between them.
///
/// Empty segments stay in place, so the result splits back into the same
/// positions instead of shifting later text under earlier segments.
String joinSegments(Iterable<String> segments) => segments.join('\n\n');
