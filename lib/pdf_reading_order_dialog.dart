import 'package:flutter/material.dart';

import 'l10n/app_localizations.dart';
import 'pdf_document.dart';

/// Lets a user correct inferred text-region order without editing its text.
class PdfReadingOrderDialog extends StatefulWidget {
  const PdfReadingOrderDialog({
    super.key,
    required this.layout,
    this.recognizePage,
  });

  final PdfDocumentLayout layout;
  final Future<PdfTextPage> Function(PdfTextPage page)? recognizePage;

  @override
  State<PdfReadingOrderDialog> createState() => _PdfReadingOrderDialogState();
}

class _PdfReadingOrderDialogState extends State<PdfReadingOrderDialog> {
  late PdfDocumentLayout _layout = widget.layout;
  int? _recognizingPageIndex;
  int? _failedPageIndex;

  Future<void> _recognize(PdfTextPage page) async {
    final recognizePage = widget.recognizePage;
    if (recognizePage == null || _recognizingPageIndex != null) return;
    setState(() {
      _recognizingPageIndex = page.pageIndex;
      _failedPageIndex = null;
    });
    try {
      final recognized = await recognizePage(page);
      if (!mounted) return;
      setState(() => _layout = _layout.replacePage(recognized));
    } on Exception {
      if (mounted) setState(() => _failedPageIndex = page.pageIndex);
    } finally {
      if (mounted) setState(() => _recognizingPageIndex = null);
    }
  }

  void _move(int pageIndex, int fromIndex, int offset) {
    setState(() {
      _layout = _layout.reorderRegion(pageIndex, fromIndex, fromIndex + offset);
    });
  }

  @override
  Widget build(BuildContext context) {
    final strings = AppLocalizations.of(context)!;
    final height = MediaQuery.sizeOf(context).height * 0.55;
    return AlertDialog(
      key: const ValueKey('pdf-reading-order-dialog'),
      title: Text(strings.pdfReadingOrderTitle),
      content: SizedBox(
        width: 560,
        height: height,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(strings.pdfReadingOrderDescription),
            const SizedBox(height: 12),
            Expanded(
              child: ListView.builder(
                itemCount: _itemCount,
                findChildIndexCallback: _childIndexForKey,
                itemBuilder: (context, index) =>
                    _itemAt(context, strings, index),
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          key: const ValueKey('pdf-reading-order-cancel'),
          onPressed: () => Navigator.of(context).pop(),
          child: Text(strings.cancelImport),
        ),
        FilledButton(
          key: const ValueKey('pdf-reading-order-use'),
          onPressed: _recognizingPageIndex == null
              ? () => Navigator.of(context).pop(_layout)
              : null,
          child: Text(strings.pdfReadingOrderUse),
        ),
      ],
    );
  }

  int get _itemCount => _layout.pages.fold<int>(
    0,
    (count, page) => count + 1 + (page.needsOcr ? 1 : page.regions.length),
  );

  int? _childIndexForKey(Key key) {
    if (key is! ValueKey<(int, int)>) return null;
    final (pageIndex, regionIndex) = key.value;
    var childIndex = 0;
    for (final page in _layout.pages) {
      if (page.pageIndex == pageIndex) {
        if (page.needsOcr) return null;
        final position = page.regions.indexWhere(
          (region) => region.regionIndex == regionIndex,
        );
        return position < 0 ? null : childIndex + 1 + position;
      }
      childIndex += 1 + (page.needsOcr ? 1 : page.regions.length);
    }
    return null;
  }

  Widget _itemAt(BuildContext context, AppLocalizations strings, int index) {
    for (final page in _layout.pages) {
      if (index == 0) {
        return Padding(
          padding: const EdgeInsets.only(top: 8, bottom: 4),
          child: Text(
            strings.pdfReadingOrderPage(page.pageIndex + 1),
            style: Theme.of(context).textTheme.titleSmall,
          ),
        );
      }
      index--;
      if (page.needsOcr) {
        if (index == 0) {
          return _ocrPrompt(context, strings, page);
        }
        index--;
      } else if (index < page.regions.length) {
        return _regionCard(
          context,
          strings: strings,
          page: page,
          position: index,
        );
      } else {
        index -= page.regions.length;
      }
    }
    throw StateError('PDF reading-order item index was not resolved');
  }

  Widget _ocrPrompt(
    BuildContext context,
    AppLocalizations strings,
    PdfTextPage page,
  ) {
    final recognizing = _recognizingPageIndex == page.pageIndex;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(strings.pdfReadingOrderOcrNeeded),
          if (widget.recognizePage != null)
            TextButton.icon(
              key: ValueKey('pdf-page-${page.pageIndex}-recognize'),
              onPressed: _recognizingPageIndex == null
                  ? () => _recognize(page)
                  : null,
              icon: recognizing
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.document_scanner_outlined),
              label: Text(
                recognizing
                    ? strings.pdfReadingOrderOcrWorking
                    : strings.pdfReadingOrderRecognizePage,
              ),
            )
          else
            Text(strings.pdfReadingOrderOcrUnavailable),
          if (_failedPageIndex == page.pageIndex)
            Text(
              strings.pdfReadingOrderOcrFailed,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
        ],
      ),
    );
  }

  Widget _regionCard(
    BuildContext context, {
    required AppLocalizations strings,
    required PdfTextPage page,
    required int position,
  }) {
    final region = page.regions[position];
    return Card(
      key: ValueKey<(int, int)>((page.pageIndex, region.regionIndex)),
      child: Row(
        children: [
          Expanded(
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    strings.pdfReadingOrderRegion(
                      page.pageIndex + 1,
                      region.regionIndex + 1,
                    ),
                    style: Theme.of(context).textTheme.labelLarge,
                  ),
                  const SizedBox(height: 4),
                  Text(
                    region.text,
                    maxLines: 4,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              ),
            ),
          ),
          Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              IconButton(
                key: ValueKey(
                  'pdf-page-${page.pageIndex}-region-${region.regionIndex}-move-up',
                ),
                tooltip: strings.pdfReadingOrderMoveUp,
                onPressed: position == 0
                    ? null
                    : () => _move(page.pageIndex, position, -1),
                icon: const Icon(Icons.arrow_upward),
              ),
              IconButton(
                key: ValueKey(
                  'pdf-page-${page.pageIndex}-region-${region.regionIndex}-move-down',
                ),
                tooltip: strings.pdfReadingOrderMoveDown,
                onPressed: position == page.regions.length - 1
                    ? null
                    : () => _move(page.pageIndex, position, 1),
                icon: const Icon(Icons.arrow_downward),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
