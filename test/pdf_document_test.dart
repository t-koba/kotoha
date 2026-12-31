import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:kotoha/pdf_document.dart';

import 'support/pdf_fixtures.dart';

Uint8List _bytes(String value) => Uint8List.fromList(utf8.encode(value));

void main() {
  test('reads one page of text under a page heading', () {
    expect(
      pdfDocumentText(pdfWithTextPages(['Hello PDF'])),
      '# Page 1\nHello PDF',
    );
  });

  test('keeps document page order and marks a page without text', () {
    final text = pdfDocumentText(pdfWithTextPages(['First', '', 'Third']));
    expect(text, contains('# Page 1\nFirst'));
    expect(text, contains('# Page 2 $pdfPageWithoutTextMarker'));
    expect(text, contains('# Page 3\nThird'));
    expect(text.indexOf('First'), lessThan(text.indexOf('Third')));
  });

  test('marks every page of a document with no text layer', () {
    final text = pdfDocumentText(pdfWithTextPages(['', '']));
    expect(
      text,
      '# Page 1 $pdfPageWithoutTextMarker\n\n'
      '# Page 2 $pdfPageWithoutTextMarker',
    );
  });

  test('retains two-column region identity and bounds when order changes', () {
    final layout = pdfDocumentLayout(
      pdfWithContents([
        'BT /F1 12 Tf 72 720 Td (Left top) Tj 0 -18 Td (Left bottom) Tj ET\n'
            'BT /F1 12 Tf 320 720 Td (Right top) Tj 0 -18 Td (Right bottom) Tj ET',
      ]),
    );
    final page = layout.pages.single;
    expect(layout.needsOrderReview, isTrue);
    expect(page.regions.length, greaterThanOrEqualTo(2));
    expect(page.regions.map((region) => region.bounds.left).toSet().length, 2);

    final original = page.regions;
    final moved = layout.reorderRegion(0, 0, 1);
    final corrected = moved.pages.single.regions;
    expect(corrected.map((region) => region.text), [
      original[1].text,
      original[0].text,
      ...original.skip(2).map((r) => r.text),
    ]);
    expect(corrected.first.regionIndex, original[1].regionIndex);
    expect(corrected.first.bounds.left, original[1].bounds.left);
    expect(corrected.first.bounds.bottom, original[1].bounds.bottom);
    expect(corrected.first.bounds.right, original[1].bounds.right);
    expect(corrected.first.bounds.top, original[1].bounds.top);
    expect(layout.text, contains(original.first.text));
    expect(
      moved.text.indexOf(original[1].text),
      lessThan(moved.text.indexOf(original[0].text)),
    );
  });

  test(
    'reassembles translated regions in page order and keeps OCR markers',
    () {
      final layout = pdfDocumentLayout(
        pdfWithTextPages(['First page', '', 'Third page']),
      );

      expect(
        layout.translatedText([
          ['First translation'],
          [],
          ['Third translation'],
        ]),
        '# Page 1\nFirst translation\n\n'
        '# Page 2 $pdfPageWithoutTextMarker\n\n'
        '# Page 3\nThird translation',
      );
      expect(
        () => layout.translatedText([
          ['Only one page'],
        ]),
        throwsArgumentError,
      );
      expect(
        () => layout.translatedText([
          ['First translation'],
          ['Must not translate an image page'],
          ['Third translation'],
        ]),
        throwsArgumentError,
      );
    },
  );

  test('keeps page rotation and region bounds from a rotated page', () {
    final layout = pdfDocumentLayout(
      pdfWithContents(
        ['BT /F1 18 Tf 72 720 Td (Rotated page text) Tj ET'],
        rotations: [90],
      ),
    );
    final page = layout.pages.single;
    expect(page.rotation, 90);
    expect(page.regions.single.text, 'Rotated page text');
    expect(page.regions.single.bounds.width, greaterThan(0));
    expect(page.regions.single.bounds.height, greaterThan(0));
  });

  test('rejects bytes that are not a PDF', () {
    expect(
      () => pdfDocumentText(_bytes('not a pdf at all')),
      throwsA(isA<PdfDocumentException>()),
    );
  });

  test('rejects a document over the page bound', () {
    expect(
      () => pdfDocumentText(pdfWithTextPages(['One', 'Two']), maxPages: 1),
      throwsA(isA<PdfDocumentException>()),
    );
  });

  test('rejects a document over the text bound', () {
    expect(
      () => pdfDocumentText(pdfWithTextPages(['Hello PDF']), maxLength: 3),
      throwsA(isA<PdfDocumentException>()),
    );
  });
}
