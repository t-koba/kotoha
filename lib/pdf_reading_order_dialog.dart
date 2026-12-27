import 'package:flutter/material.dart';

import 'l10n/app_localizations.dart';
import 'pdf_document.dart';

/// Lets a user correct inferred text-region order without editing its text.
class PdfReadingOrderDialog extends StatefulWidget {
  const PdfReadingOrderDialog({super.key, required this.layout});

  final PdfDocumentLayout layout;

  @override
  State<PdfReadingOrderDialog> createState() => _PdfReadingOrderDialogState();
}

class _PdfReadingOrderDialogState extends State<PdfReadingOrderDialog> {
  late PdfDocumentLayout _layout = widget.layout;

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
              child: ListView(
                children: [
                  for (final page in _layout.pages) ...[
                    Padding(
                      padding: const EdgeInsets.only(top: 8, bottom: 4),
                      child: Text(
                        strings.pdfReadingOrderPage(page.pageIndex + 1),
                        style: Theme.of(context).textTheme.titleSmall,
                      ),
                    ),
                    if (page.needsOcr)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 8),
                        child: Text(strings.pdfReadingOrderOcrNeeded),
                      )
                    else
                      for (
                        var position = 0;
                        position < page.regions.length;
                        position++
                      )
                        _regionCard(
                          context,
                          strings: strings,
                          page: page,
                          position: position,
                        ),
                  ],
                ],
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
          onPressed: () => Navigator.of(context).pop(_layout),
          child: Text(strings.pdfReadingOrderUse),
        ),
      ],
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
      key: ValueKey('pdf-page-${page.pageIndex}-region-${region.regionIndex}'),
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
