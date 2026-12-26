import 'dart:math' show min;

import 'package:flutter/material.dart';

import 'src/draft_controller.dart';
import 'document_blocks.dart';
import 'document_review_flags.dart';
import 'first_strong_direction.dart';
import 'l10n/app_localizations.dart';

/// Longest source prefix parsed for an outline, in UTF-16 code units.
const int maxOutlineSourceLength = 128 * 1024;

/// Most outline entries built for one source value.
const int maxVisibleOutlineBlocks = 200;

/// Extra source inspected only to decide whether a boundary block continues.
const int maxOutlineLookaheadLength = 4 * 1024;

/// Largest source prefix the outline may parse for [sourceLength] code units.
int outlineParseEnd(int sourceLength) =>
    min(sourceLength, maxOutlineSourceLength + maxOutlineLookaheadLength);

/// Collapses Unicode whitespace runs (including ideographic spaces and NBSP)
/// to one ASCII space and trims the ends, so display labels and typed queries
/// are compared in the same form.
// Dart's RegExp uses ECMAScript \s, which omits U+0085 (next line) even
// though Unicode classifies it as whitespace. Include it so labels and
// queries collapse the same set of whitespace characters.
String _normalizeOutlineWhitespace(String text) =>
    text.replaceAll(RegExp(r'[\s\u0085]+'), ' ').trim();

/// The normalized label shared by outline display and search matching.
String _outlineLabel(DocumentBlock block) =>
    _normalizeOutlineWhitespace(block.text);

/// Case-folds a label or query for matching. Dart's lowercase leaves the
/// Greek final sigma (U+03C2) distinct from the regular sigma (U+03C3), and
/// the German sharp s (U+00DF) distinct from "ss", even though Unicode case
/// folding maps both pairs together.
String _caseFold(String text) => text
    .toLowerCase()
    .replaceAll('\u03c2', '\u03c3')
    .replaceAll('\u00df', 'ss');

class _OutlineData {
  _OutlineData({
    required this.text,
    required this.blocks,
    required this.prefixTruncated,
    required this.blocksTruncated,
  }) : _labels = List<String?>.filled(blocks.length, null, growable: false),
       _searchLabels = List<String?>.filled(
         blocks.length,
         null,
         growable: false,
       ),
       _flags = List<Set<DocumentReviewFlag>?>.filled(
         blocks.length,
         null,
         growable: false,
       );

  final String text;
  final List<DocumentBlock> blocks;
  final bool prefixTruncated;
  final bool blocksTruncated;
  final List<String?> _labels;
  final List<String?> _searchLabels;
  final List<Set<DocumentReviewFlag>?> _flags;

  /// Derived view data is computed on first use and reused until the source
  /// changes, so source typing never pays for blocks the view does not need.
  String labelAt(int index) => _labels[index] ??= _outlineLabel(blocks[index]);

  String searchLabelAt(int index) =>
      _searchLabels[index] ??= _caseFold(labelAt(index));

  Set<DocumentReviewFlag> flagsAt(int index) =>
      _flags[index] ??= detectDocumentReviewFlags(blocks[index].text);
}

/// The exact, source-ordered blocks the outline may offer for [text].
///
/// Only a bounded prefix is parsed. A block is offered only when its whole
/// range is established inside the disclosed prefix. A closed fence may end at
/// the boundary; an unclosed block's end must be strictly inside it. The
/// lookahead window can end in the middle of a line, so a whitespace-only final
/// line is not a known blank separator: unseen text can turn it into a
/// continuation. A paragraph whose end rests on such a false separator is
/// omitted rather than offered with an inexact range.
List<DocumentBlock> parseOutlineBlocks(String text) {
  final boundary = min(text.length, maxOutlineSourceLength);
  final prefixTruncated = boundary < text.length;
  final parseEnd = outlineParseEnd(text.length);
  final window = text.substring(0, parseEnd);
  var blocks = parseDocumentBlocks(window);
  if (!prefixTruncated) return blocks;

  final lastLf = window.lastIndexOf('\n');
  final tailStart = lastLf + 1;
  final tail = window.substring(tailStart);
  final uncertainTail =
      parseEnd < text.length &&
      tailStart < parseEnd &&
      (tail.trim().isEmpty || startsUnconfirmedFence(tail));
  // The content end of the line just before the partial tail: with CRLF the
  // content ends at the carriage return, one code unit before the line feed.
  final falseSeparatorEnd = lastLf > 0 && window.codeUnitAt(lastLf - 1) == 0x0D
      ? lastLf - 1
      : lastLf;

  return blocks.where((block) {
    if (block.start >= boundary) return false;
    if (block.kind == DocumentBlockKind.codeBlock) {
      // A closer whose fence ends exactly at the boundary is fully known, so
      // the block is exact even though nothing follows it in the prefix.
      return block.end < boundary ||
          (block.end == boundary && hasClosingFence(window, block));
    }
    if (block.end > boundary) return false;
    if (uncertainTail &&
        block.kind == DocumentBlockKind.paragraph &&
        block.end == falseSeparatorEnd) {
      return false;
    }
    return true;
  }).toList();
}

_OutlineData _parseOutline(String text) {
  final blocks = parseOutlineBlocks(text);
  return _OutlineData(
    text: text,
    blocks: blocks,
    prefixTruncated: min(text.length, maxOutlineSourceLength) < text.length,
    blocksTruncated: blocks.length > maxVisibleOutlineBlocks,
  );
}

/// A compact outline of the beginning of the flat source text's blocks.
///
/// The controller's value is the only source of blocks: the outline reparses a
/// bounded prefix only when the text changes and holds no copy of the
/// document. Block ranges remain exact offsets into the full source. The local
/// search filters cached labels without changing the source or its offsets.
/// Activating an entry only moves the editor's selection to that block's exact
/// source range.
class DocumentOutline extends StatefulWidget {
  const DocumentOutline({
    super.key,
    required this.controller,
    required this.sourceFocusNode,
    required this.enableIMEPersonalizedLearning,
  });

  final TextEditingController controller;
  final FocusNode sourceFocusNode;
  final bool enableIMEPersonalizedLearning;

  @override
  State<DocumentOutline> createState() => _DocumentOutlineState();
}

class _DocumentOutlineState extends State<DocumentOutline> {
  final TextEditingController _searchController = DraftController();

  late _OutlineData _data;
  bool _reviewOnly = false;

  /// Increases whenever a new source snapshot is parsed. Encoding it in each
  /// row's key remounts rows on a source change, so an in-progress recognizer
  /// keeps the callback (and stale-data guard) of the generation it started in.
  int _generation = 0;

  @override
  void initState() {
    super.initState();
    _data = _parseOutline(widget.controller.text);
    widget.controller.addListener(_handleControllerChanged);
    _searchController.addListener(_handleSearchChanged);
  }

  @override
  void didUpdateWidget(covariant DocumentOutline oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.controller == oldWidget.controller) return;
    oldWidget.controller.removeListener(_handleControllerChanged);
    widget.controller.addListener(_handleControllerChanged);
    final text = widget.controller.text;
    if (!identical(text, _data.text) && text != _data.text) {
      _data = _parseOutline(text);
      _generation++;
    }
  }

  @override
  void dispose() {
    widget.controller.removeListener(_handleControllerChanged);
    _searchController.removeListener(_handleSearchChanged);
    _searchController.dispose();
    super.dispose();
  }

  void _handleControllerChanged() {
    final text = widget.controller.text;
    if (identical(text, _data.text) || text == _data.text) return;
    setState(() {
      _data = _parseOutline(text);
      _generation++;
    });
  }

  void _handleSearchChanged() => setState(() {});

  @override
  Widget build(BuildContext context) {
    final strings = AppLocalizations.of(context)!;
    final data = _data;
    final query = _caseFold(
      _normalizeOutlineWhitespace(_searchController.text),
    );
    final hasQuery = query.isNotEmpty;
    final hasFilter = hasQuery || _reviewOnly;
    final limit = hasFilter
        ? data.blocks.length
        : min(data.blocks.length, maxVisibleOutlineBlocks);
    final matches = <(int, DocumentBlock)>[];
    for (var index = 0; index < limit; index++) {
      final block = data.blocks[index];
      if (hasQuery && !data.searchLabelAt(index).contains(query)) continue;
      if (_reviewOnly && data.flagsAt(index).isEmpty) continue;
      matches.add((index, block));
    }
    final matchesTruncated =
        (hasQuery || _reviewOnly) && matches.length > maxVisibleOutlineBlocks;

    return Column(
      key: const ValueKey('document-outline'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          strings.documentOutline,
          style: Theme.of(context).textTheme.titleSmall,
        ),
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Semantics(
            identifier: 'document-outline-search',
            child: TextField(
              key: const ValueKey('document-outline-search'),
              controller: _searchController,
              textDirection: firstStrongDirection(_searchController.text),
              autofillHints: null,
              enableIMEPersonalizedLearning:
                  widget.enableIMEPersonalizedLearning,
              decoration: InputDecoration(
                labelText: strings.documentOutlineSearch,
                hintText: strings.documentOutlineSearchHint,
                isDense: true,
                border: const OutlineInputBorder(),
              ),
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: FilterChip(
            key: const ValueKey('document-outline-review-only'),
            label: Text(strings.documentOutlineReviewOnly),
            selected: _reviewOnly,
            onSelected: (selected) => setState(() => _reviewOnly = selected),
          ),
        ),
        if (data.prefixTruncated)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(strings.documentOutlineTruncated),
          ),
        if (!hasQuery && !_reviewOnly && data.blocksTruncated)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(strings.documentOutlineEntriesTruncated),
          ),
        if (matchesTruncated)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(strings.documentOutlineMatchesTruncated),
          ),
        if (matches.isEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(
              hasQuery
                  ? strings.documentOutlineNoMatches
                  : _reviewOnly
                  ? strings.documentOutlineNoReviewMatches
                  : strings.documentOutlineEmpty,
            ),
          )
        else
          ListView.builder(
            shrinkWrap: true,
            primary: false,
            physics: const NeverScrollableScrollPhysics(),
            itemCount: min(matches.length, maxVisibleOutlineBlocks),
            itemBuilder: (context, index) {
              final (originalIndex, block) = matches[index];
              return KeyedSubtree(
                key: ValueKey('outline-generation-$_generation-$index'),
                child: _OutlineEntry(
                  label: data.labelAt(originalIndex),
                  flags: data.flagsAt(originalIndex),
                  index: originalIndex,
                  onActivate: () {
                    // A source change since this build leaves the entry's block
                    // offsets stale; ignore the activation instead of applying
                    // them to different text.
                    if (!identical(_data, data)) return;
                    widget.controller.selection = TextSelection(
                      baseOffset: block.start,
                      extentOffset: block.end,
                    );
                    widget.sourceFocusNode.requestFocus();
                  },
                  emptyLabel: strings.documentOutlineUntitled,
                  strings: strings,
                ),
              );
            },
          ),
      ],
    );
  }
}

class _OutlineEntry extends StatelessWidget {
  const _OutlineEntry({
    required this.label,
    required this.flags,
    required this.index,
    required this.onActivate,
    required this.emptyLabel,
    required this.strings,
  });

  final String label;
  final Set<DocumentReviewFlag> flags;
  final int index;
  final VoidCallback onActivate;
  final String emptyLabel;
  final AppLocalizations strings;

  @override
  Widget build(BuildContext context) {
    final identifier = 'document-block-$index';
    final review = flags.isEmpty
        ? null
        : '${strings.documentReviewLabel} ${flags.map((flag) => switch (flag) {
            DocumentReviewFlag.number => strings.documentReviewNumber,
            DocumentReviewFlag.link => strings.documentReviewLink,
            DocumentReviewFlag.placeholder => strings.documentReviewPlaceholder,
            DocumentReviewFlag.code => strings.documentReviewCode,
          }).join(', ')}';
    final displayLabel = label.isEmpty ? emptyLabel : label;
    return Semantics(
      identifier: identifier,
      label: review == null ? displayLabel : '$displayLabel, $review',
      child: ListTile(
        key: ValueKey(identifier),
        dense: true,
        visualDensity: VisualDensity.compact,
        contentPadding: EdgeInsets.zero,
        title: Text(
          displayLabel,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          textDirection: firstStrongDirection(displayLabel),
        ),
        subtitle: review == null
            ? null
            : Text(review, style: Theme.of(context).textTheme.labelSmall),
        onTap: onActivate,
      ),
    );
  }
}
