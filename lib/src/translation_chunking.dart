import 'package:characters/characters.dart';

import '../editor_config.dart';

/// Text sent to inference and its verbatim trailing separator.
typedef TranslationChunk = ({String text, String separatorAfter});

/// Keep outer whitespace out of prompts, including on short inputs. The
/// caller restores stringBefore and stringAfter around the complete result.
/// Trim whole graphemes only: a space can carry a combining mark.
CharacterRange translationContent(String source) =>
    CharacterRange.at(source, 0, source.length)
      ..dropWhile(_isSeparator)
      ..dropBackWhile(_isSeparator);

/// Splits [source] into bounded chunks for sequential on-device passes.
///
/// Each cut prefers the last paragraph separator inside the window, then
/// a sentence end, then whitespace, then a hard cut at a grapheme boundary
/// (never inside a surrogate pair or combining sequence). The limit
/// defaults to [translationChunkCodeUnits] and applies to piece text;
/// a single oversized grapheme stays intact. Separators bypass inference.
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
  const spacedEnds = {'.', '!', '?'};
  const unspacedEnds = {'。', '！', '？'};
  var start = 0;
  while (start < source.length) {
    final remaining = source.length - start;
    if (remaining <= limit) {
      yield (text: source.substring(start), separatorAfter: '');
      break;
    }
    final windowEnd = start + limit;
    final cursor = CharacterRange.at(source, start);
    int? paragraph, sentence, word;
    var afterSpacedEnd = false;
    var hardEnd = start;
    var separatorStart = start;
    while (cursor.moveNext()) {
      final before = cursor.stringBeforeLength;
      final after = source.length - cursor.stringAfterLength;
      final char = cursor.current;
      if (_isSeparator(char)) {
        if (separatorStart > start) {
          word = separatorStart;
          // A dot inside a number or hostname is not a preferred cut.
          if (afterSpacedEnd) sentence = separatorStart;
          if (char.contains('\n') || char == '\r') paragraph = separatorStart;
        }
      } else {
        separatorStart = after;
        afterSpacedEnd = spacedEnds.contains(char);
        if (after <= windowEnd && unspacedEnds.contains(char)) sentence = after;
      }
      if (after <= windowEnd || before == start) hardEnd = after;
      if (after > windowEnd) break;
    }
    final textEnd = paragraph ?? sentence ?? word ?? hardEnd;
    // A separator run can extend beyond the text budget. Keep CRLF and
    // whitespace with combining marks intact, just like other graphemes.
    final trailing = CharacterRange.at(source, textEnd);
    var separatorEnd = textEnd;
    while (trailing.moveNext() && _isSeparator(trailing.current)) {
      separatorEnd = source.length - trailing.stringAfterLength;
    }
    yield (
      text: source.substring(start, textEnd),
      separatorAfter: source.substring(textEnd, separatorEnd),
    );
    start = separatorEnd;
  }
}

/// Splits [chunk] in two for a retry after unusable output, or null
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

bool _isSeparator(String char) => char.trim().isEmpty;
