import 'package:characters/characters.dart';

import '../editor_config.dart';

/// Text sent to inference and its verbatim trailing separator.
typedef TranslationChunk = ({String text, String separatorAfter});

/// Splits [source] into bounded chunks for sequential on-device passes.
///
/// Each cut prefers the last paragraph separator inside the window, then
/// the last sentence boundary, then a hard cut at a grapheme boundary
/// (never inside a surrogate pair or combining sequence). The limit
/// defaults to [translationChunkCodeUnits] and applies to piece text;
/// separators are not sent to the model and are rejoined verbatim.
Iterable<TranslationChunk> translationChunkParts(
  String source, {
  int? maxCodeUnits,
}) sync* {
  final requested = maxCodeUnits ?? translationChunkCodeUnits;
  final limit = requested < 1 ? 300 : requested;
  if (source.length <= limit) {
    yield (text: source, separatorAfter: '');
    return;
  }
  const sentenceEnds = {'.', '!', '?', '。', '！', '？'};
  var start = 0;
  while (start < source.length) {
    final remaining = source.length - start;
    if (remaining <= limit) {
      yield (text: source.substring(start), separatorAfter: '');
      break;
    }
    final windowEnd = start + limit;
    var textEnd = -1;
    var separatorEnd = -1;
    // Paragraph separator: the last newline run starting inside the
    // window with text before it. The run itself may extend past the
    // window; separators are not bounded by the text limit.
    for (var i = windowEnd - 1; i > start; i--) {
      if (source[i] != '\n') continue;
      var runStart = i;
      while (runStart > start && source[runStart - 1] == '\n') {
        runStart--;
      }
      if (runStart == start) break;
      textEnd = runStart;
      separatorEnd = i + 1;
      while (separatorEnd < source.length && source[separatorEnd] == '\n') {
        separatorEnd++;
      }
      break;
    }
    // Sentence boundary, with following spaces/tabs as the separator.
    if (textEnd < 0) {
      for (var i = windowEnd; i > start; i--) {
        if (!sentenceEnds.contains(source[i - 1])) continue;
        textEnd = i;
        separatorEnd = i;
        while (separatorEnd < source.length &&
            (source[separatorEnd] == ' ' || source[separatorEnd] == '\t')) {
          separatorEnd++;
        }
        break;
      }
    }
    // Hard cut at a grapheme boundary inside the window.
    if (textEnd < 0) {
      textEnd = _graphemeSafeEnd(source, start, windowEnd);
      separatorEnd = textEnd;
    }
    yield (
      text: source.substring(start, textEnd),
      separatorAfter: source.substring(textEnd, separatorEnd),
    );
    start = separatorEnd;
  }
}

/// Splits [chunk] in two for a retry after output truncation, or null
/// when it cannot be split further (a single grapheme). The halves'
/// texts and separators reconstruct the chunk exactly.
List<TranslationChunk>? halvedChunk(TranslationChunk chunk) {
  if (chunk.text.length < 2) return null;
  final pieces = translationChunkParts(
    chunk.text,
    maxCodeUnits: chunk.text.length ~/ 2,
  );
  final first = pieces.first;
  final rest = chunk.text.substring(
    first.text.length + first.separatorAfter.length,
  );
  if (rest.isEmpty) return null;
  return [first, (text: rest, separatorAfter: chunk.separatorAfter)];
}

int _graphemeSafeEnd(String source, int start, int end) {
  final range = CharacterRange.at(source, end);
  final boundary = range.stringBeforeLength;
  return boundary > start ? boundary : source.length - range.stringAfterLength;
}
