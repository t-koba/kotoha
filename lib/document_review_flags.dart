import 'document_blocks.dart';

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
enum StructureItemKind {
  number,
  link,
  placeholder,
  code,
  heading,
  listItem,
  codeBlock,
  tabSeparator,
}

/// A single source token or block worth preserving, with its category.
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

// Match preservable inline tokens and table separators in the bounded text.
// Block markers are added from the shared document parser below; alternation
// order keeps digits inside a placeholder or link from becoming numbers.
final RegExp _structureTokenPattern = RegExp(
  '(?<placeholder>$_placeholderSource)'
  '|(?<code>$_codeSource)'
  r'|(?<link>(?:https?://|www\.)\S+)'
  r'|(?<number>\p{Nd}+)'
  r'|(?<tab>\t)',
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
  final blocks = parseDocumentBlocks(window);
  final tokens = <({int start, int order, StructureItem item})>[];
  var order = 0;
  for (final block in blocks) {
    final StructureItem? item = switch (block.kind) {
      DocumentBlockKind.heading => StructureItem(
        StructureItemKind.heading,
        block.level.toString(),
      ),
      DocumentBlockKind.listItem => const StructureItem(
        StructureItemKind.listItem,
        '',
      ),
      DocumentBlockKind.codeBlock =>
        end == text.length || hasClosingFence(window, block)
            ? const StructureItem(StructureItemKind.codeBlock, '')
            : null,
      DocumentBlockKind.paragraph => null,
    };
    if (item != null) {
      tokens.add((start: block.start, order: order++, item: item));
    }
  }

  var blockIndex = 0;
  for (final match in _structureTokenPattern.allMatches(window)) {
    // The token may continue past the bound; ignoring it avoids a partial
    // token that could never match its complete counterpart.
    if (match.end == end &&
        end < text.length &&
        match.namedGroup('tab') == null) {
      continue;
    }
    while (blockIndex < blocks.length &&
        match.start >= blocks[blockIndex].end) {
      blockIndex++;
    }
    final block =
        blockIndex < blocks.length && match.start >= blocks[blockIndex].start
        ? blocks[blockIndex]
        : null;
    final placeholder = match.namedGroup('placeholder');
    final code = match.namedGroup('code');
    final StructureItem? item;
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
      } else if (match.namedGroup('number') case final number?) {
        item = StructureItem(StructureItemKind.number, number);
      } else if (match.namedGroup('tab') != null &&
          block?.kind == DocumentBlockKind.paragraph) {
        item = const StructureItem(StructureItemKind.tabSeparator, '');
      } else {
        item = null;
      }
    }
    if (item != null) {
      tokens.add((start: match.start, order: order++, item: item));
    }
  }
  tokens.sort((a, b) {
    final byStart = a.start.compareTo(b.start);
    return byStart == 0 ? a.order.compareTo(b.order) : byStart;
  });
  final counts = <StructureItem, int>{};
  for (final token in tokens) {
    counts.update(token.item, (count) => count + 1, ifAbsent: () => 1);
  }
  return counts;
}

/// A bounded, explainable inventory of preservable source tokens and blocks.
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
