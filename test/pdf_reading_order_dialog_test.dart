import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kotoha/l10n/app_localizations.dart';
import 'package:kotoha/pdf_document.dart';
import 'package:kotoha/pdf_reading_order_dialog.dart';

void main() {
  testWidgets('large PDF review builds regions lazily and keeps reordering', (
    tester,
  ) async {
    final layout = PdfDocumentLayout(
      pages: [
        PdfTextPage(
          pageIndex: 0,
          width: 612,
          height: 792,
          rotation: 0,
          regions: [
            for (var index = 0; index < 200; index++)
              PdfTextRegion(
                regionIndex: index,
                bounds: PdfTextBounds(
                  left: index.toDouble(),
                  bottom: 0,
                  right: index + 1,
                  top: 1,
                ),
                text: 'Region $index',
              ),
          ],
        ),
        PdfTextPage(
          pageIndex: 1,
          width: 612,
          height: 792,
          rotation: 0,
          regions: const [],
        ),
      ],
    );
    PdfDocumentLayout? corrected;

    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              key: const ValueKey('open-reading-order'),
              onPressed: () async {
                corrected = await showDialog<PdfDocumentLayout>(
                  context: context,
                  builder: (_) => PdfReadingOrderDialog(layout: layout),
                );
              },
              child: const Text('Open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.byKey(const ValueKey('open-reading-order')));
    await tester.pumpAndSettle();

    final list = tester.widget<ListView>(find.byType(ListView));
    expect(list.childrenDelegate, isA<SliverChildBuilderDelegate>());
    final moveLastRegionUp = find.byKey(
      const ValueKey('pdf-page-0-region-199-move-up'),
    );
    await tester.scrollUntilVisible(
      moveLastRegionUp,
      1200,
      scrollable: find.byType(Scrollable),
      maxScrolls: 200,
    );
    await tester.pumpAndSettle();
    expect(moveLastRegionUp, findsOneWidget);
    final buttonFocus = find.descendant(
      of: moveLastRegionUp,
      matching: find.byType(Focus),
    );
    final focusNode =
        (tester.state(buttonFocus.first) as dynamic).focusNode as FocusNode;
    focusNode.requestFocus();
    await tester.pump();
    expect(focusNode.hasPrimaryFocus, isTrue);
    await tester.tap(moveLastRegionUp);
    await tester.pumpAndSettle();
    expect(focusNode.hasPrimaryFocus, isTrue);
    final ocrNotice = find.text('No text layer; OCR is needed for this page.');
    await tester.scrollUntilVisible(
      ocrNotice,
      1200,
      scrollable: find.byType(Scrollable),
      maxScrolls: 200,
    );
    expect(ocrNotice, findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('pdf-reading-order-use')));
    await tester.pumpAndSettle();

    final regions = corrected!.pages.first.regions;
    expect(regions[198].regionIndex, 199);
    expect(regions[198].text, 'Region 199');
    expect(regions[198].bounds.left, 199);
    expect(regions[199].regionIndex, 198);
    expect(regions[199].text, 'Region 198');
    expect(corrected!.pages.last.needsOcr, isTrue);
  });

  testWidgets('recognizes one image-only page and preserves source geometry', (
    tester,
  ) async {
    final page = PdfTextPage(
      pageIndex: 0,
      width: 612,
      height: 792,
      rotation: 90,
      regions: [],
    );
    final layout = PdfDocumentLayout(pages: [page]);
    PdfTextPage? requestedPage;
    PdfDocumentLayout? imported;
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () async {
                imported = await showDialog<PdfDocumentLayout>(
                  context: context,
                  builder: (_) => PdfReadingOrderDialog(
                    layout: layout,
                    recognizePage: (sourcePage) async {
                      requestedPage = sourcePage;
                      return PdfTextPage(
                        pageIndex: sourcePage.pageIndex,
                        width: sourcePage.width,
                        height: sourcePage.height,
                        rotation: sourcePage.rotation,
                        regions: const [
                          PdfTextRegion(
                            regionIndex: 0,
                            bounds: PdfTextBounds(
                              left: 30,
                              bottom: 40,
                              right: 200,
                              top: 80,
                            ),
                            text: 'Recognized source text',
                          ),
                        ],
                      );
                    },
                  ),
                );
              },
              child: const Text('Open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('pdf-page-0-recognize')));
    await tester.pumpAndSettle();

    expect(requestedPage, same(page));
    expect(find.text('Recognized source text'), findsOneWidget);
    expect(
      find.text('No text layer; OCR is needed for this page.'),
      findsNothing,
    );
    await tester.tap(find.byKey(const ValueKey('pdf-reading-order-use')));
    await tester.pumpAndSettle();
    expect(imported!.pages.single.width, page.width);
    expect(imported!.pages.single.height, page.height);
    expect(imported!.pages.single.rotation, page.rotation);
    expect(imported!.pages.single.regions.single.bounds.left, 30);
    expect(imported!.pages.single.text, contains('Recognized source text'));
  });
}
