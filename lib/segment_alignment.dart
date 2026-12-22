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
/// An empty translation yields [count] empty segments. Returns null when the
/// text has a different number of blank-line-separated parts, so a caller
/// never silently reassigns text to the wrong source segment.
List<String>? splitTranslation(String translation, int count) {
  final trimmed = translation.trim();
  if (trimmed.isEmpty) return List<String>.filled(count, '');
  final parts = trimmed
      .split(RegExp(r'\n[ \t]*\n'))
      .map((part) => part.trim())
      .toList();
  return parts.length == count ? parts : null;
}

/// Joins nonempty [segments] in source order, a blank line between them.
String joinSegments(Iterable<String> segments) =>
    segments.where((segment) => segment.trim().isNotEmpty).join('\n\n');
