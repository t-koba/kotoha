/// A local, explainable hint that source text may need manual checking.
///
/// These flags never rewrite text and make no claim about translation quality.
enum DocumentReviewFlag { number, link, placeholder, code }

// Decimal digits in every script, so localized numerals (full-width,
// Arabic-Indic, ...) are flagged for review just like ASCII 0-9.
final RegExp _numberPattern = RegExp(r'\p{Nd}', unicode: true);
// A review hint, not an email validator: internationalized local parts and
// domains are flagged just like ASCII ones, with no normalization or rewriting.
final RegExp _urlPattern = RegExp(
  r'https?://|www\.',
  unicode: true,
  caseSensitive: false,
);
// Single-rune classes for the linear email-hint scan (same characters as
// the old local-part and domain runs).
final RegExp _localRunePattern = RegExp(
  r"[\p{L}\p{M}\p{N}.!#$%&'*+/=?^_`{|}~-]",
  unicode: true,
);
final RegExp _domainRunePattern = RegExp(r'[\p{L}\p{M}\p{N}.-]', unicode: true);

bool _isLocalRune(int rune) =>
    _localRunePattern.hasMatch(String.fromCharCode(rune));

bool _isDomainRune(int rune) =>
    _domainRunePattern.hasMatch(String.fromCharCode(rune));

const String _placeholderSource = r'\{[^{}]+\}|%[A-Za-z_][A-Za-z0-9_]*%';
final RegExp _placeholderPattern = RegExp(_placeholderSource);
// One inline code span (a backtick run around text on a single line).
const String _codeSource = r'`[^`\n]+`';
final RegExp _codePattern = RegExp(_codeSource);

/// Returns the categories present in [text], in stable display order.
Set<DocumentReviewFlag> detectDocumentReviewFlags(String text) {
  final flags = <DocumentReviewFlag>{};
  if (_numberPattern.hasMatch(text)) flags.add(DocumentReviewFlag.number);
  if (_urlPattern.hasMatch(text) || _hasEmailHint(text)) {
    flags.add(DocumentReviewFlag.link);
  }
  if (_placeholderPattern.hasMatch(text)) {
    flags.add(DocumentReviewFlag.placeholder);
  }
  if (_codePattern.hasMatch(text)) flags.add(DocumentReviewFlag.code);
  return flags;
}

/// A review hint, not an address validator: one dot with text on both sides
/// is enough. Malformed dot atoms stay flagged.
// '@' is in neither char class, so forward domain scans from successive
// markers and backward local scans to preceding markers do not overlap;
// each rune is inspected a bounded number of times, giving O(n) total work.
bool _hasEmailHint(String text) {
  final runes = text.runes.toList();
  for (var i = 0; i < runes.length; i++) {
    if (runes[i] != 0x40) {
      continue;
    }
    var end = i + 1;
    while (end < runes.length && _isDomainRune(runes[end])) {
      end++;
    }
    var hasInnerDot = false;
    for (var dot = i + 2; dot < end - 1; dot++) {
      if (runes[dot] == 0x2E) {
        hasInnerDot = true;
        break;
      }
    }
    if (!hasInnerDot) {
      continue;
    }
    var start = i - 1;
    while (start >= 0 && _isLocalRune(runes[start])) {
      start--;
    }
    if (start < i - 1) {
      return true;
    }
  }
  return false;
}

/// One source-side item that a translation should carry over.
enum StructureItemKind { number, link, placeholder, code }

/// A single source token worth preserving, with the category that explains it.
final class StructureItem {
  const StructureItem(this.kind, this.text);

  final StructureItemKind kind;
  final String text;

  @override
  bool operator ==(Object other) =>
      other is StructureItem && other.kind == kind && other.text == text;

  @override
  int get hashCode => Object.hash(kind, text);

  @override
  String toString() => 'StructureItem(${kind.name}, $text)';
}

/// Largest prefix of each text that the preservation check reads.
///
/// Like the document outline, this is a bounded local aid: it makes no claim
/// about text beyond the prefix, and a token cut by the bound is ignored
/// rather than reported as missing.
const int maxStructureCheckLength = 128 * 1024;

// One pass over a text: placeholders first, then explicit links, then digit
// runs. Alternation order keeps digits inside a placeholder or link from
// being counted as separate numbers.
final RegExp _structureTokenPattern = RegExp(
  '(?<placeholder>$_placeholderSource)'
  '|(?<code>$_codeSource)'
  r'|(?<link>(?:https?://|www\.)\S+)'
  r'|(?<number>\p{Nd}+)',
  unicode: true,
  caseSensitive: false,
);
final RegExp _urlTrailingPunctuation = RegExp(r'[.,;:!?)\]}>]+$');

int _structureCheckEnd(String text) {
  var end = text.length < maxStructureCheckLength
      ? text.length
      : maxStructureCheckLength;
  // Never split a surrogate pair at the bound.
  if (end < text.length &&
      end > 0 &&
      (text.codeUnitAt(end - 1) & 0xFC00) == 0xD800) {
    end--;
  }
  return end;
}

Map<StructureItem, int> _structureTokens(String text) {
  final end = _structureCheckEnd(text);
  final window = end == text.length ? text : text.substring(0, end);
  final counts = <StructureItem, int>{};
  for (final match in _structureTokenPattern.allMatches(window)) {
    // The token may continue past the bound; ignoring it avoids a partial
    // token that could never match its complete counterpart.
    if (match.end == end && end < text.length) continue;
    final placeholder = match.namedGroup('placeholder');
    final code = match.namedGroup('code');
    final StructureItem item;
    if (placeholder != null) {
      item = StructureItem(StructureItemKind.placeholder, placeholder);
    } else if (code != null) {
      item = StructureItem(StructureItemKind.code, code);
    } else {
      final link = match.namedGroup('link');
      if (link != null) {
        item = StructureItem(
          StructureItemKind.link,
          link.replaceFirst(_urlTrailingPunctuation, ''),
        );
      } else {
        item = StructureItem(
          StructureItemKind.number,
          match.namedGroup('number')!,
        );
      }
    }
    counts.update(item, (count) => count + 1, ifAbsent: () => 1);
  }
  return counts;
}

/// A bounded, explainable inventory of preservable source tokens.
///
/// Backs the workspace's translation review hint (F05): it never rewrites
/// text and says nothing about translation quality. Read once per source
/// change, then compare each translation against it.
final class StructureInventory {
  StructureInventory._(this._source);

  /// Reads [maxStructureCheckLength] of [source].
  factory StructureInventory.fromSource(String source) =>
      StructureInventory._(_structureTokens(source));

  final Map<StructureItem, int> _source;

  /// Source tokens whose occurrences are not all present in [translation],
  /// distinct and in source order.
  ///
  /// An empty translation reports every source token; callers decide whether
  /// an untouched translation deserves a hint.
  List<StructureItem> missingFrom(String translation) {
    final remaining = Map<StructureItem, int>.of(_source);
    for (final entry in _structureTokens(translation).entries) {
      final left = remaining[entry.key];
      if (left == null) continue;
      remaining[entry.key] = entry.value >= left ? 0 : left - entry.value;
    }
    return [
      for (final entry in _source.entries)
        if ((remaining[entry.key] ?? 0) > 0) entry.key,
    ];
  }
}
