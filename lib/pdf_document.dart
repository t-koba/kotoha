import 'dart:typed_data';

import 'package:pdf_document/pdf_document.dart' as pdf;
import 'package:pdf_graphics/pdf_graphics.dart';

/// Upper bound on the pages read from one PDF document.
const maxPdfPages = 500;

/// Upper bound on the characters extracted from one PDF document.
const maxPdfTextLength = 4 * 1024 * 1024;

/// A PDF that cannot be read as document text.
///
/// Extends [FormatException] so import callers treat it like any other
/// malformed document and keep the current draft.
class PdfDocumentException extends FormatException {
  const PdfDocumentException(super.message);
}

/// Marker for a page the engine returned no text for.
///
/// Such a page usually has no text layer at all (a scan or an image), which
/// needs OCR; Kotoha adopts no OCR engine, so the state is only made visible.
const pdfPageWithoutTextMarker = '(no text layer; OCR needed)';

/// Page-space bounds in PDF points (origin at the page's bottom-left).
final class PdfTextBounds {
  const PdfTextBounds({
    required this.left,
    required this.bottom,
    required this.right,
    required this.top,
  });

  final double left;
  final double bottom;
  final double right;
  final double top;

  double get width => right - left;
  double get height => top - bottom;
}

/// One text region inferred by the PDF extractor.
///
/// [regionIndex] identifies the region in the extractor's suggested order;
/// reordering a page does not change that identity or its source bounds.
final class PdfTextRegion {
  const PdfTextRegion({
    required this.regionIndex,
    required this.bounds,
    required this.text,
  });

  final int regionIndex;
  final PdfTextBounds bounds;
  final String text;
}

/// Text regions from one PDF page, with their page-space positions.
final class PdfTextPage {
  PdfTextPage({
    required this.pageIndex,
    required this.width,
    required this.height,
    required this.rotation,
    required List<PdfTextRegion> regions,
  }) : regions = List.unmodifiable(regions);

  final int pageIndex;
  final double width;
  final double height;
  final int rotation;
  final List<PdfTextRegion> regions;

  bool get needsOcr => regions.isEmpty;

  PdfTextPage reorderRegions(int fromIndex, int toIndex) {
    RangeError.checkValidIndex(fromIndex, regions, 'fromIndex');
    RangeError.checkValidIndex(toIndex, regions, 'toIndex');
    if (fromIndex == toIndex) return this;
    final reordered = List<PdfTextRegion>.of(regions);
    final region = reordered.removeAt(fromIndex);
    reordered.insert(toIndex, region);
    return PdfTextPage(
      pageIndex: pageIndex,
      width: width,
      height: height,
      rotation: rotation,
      regions: reordered,
    );
  }

  String get text => needsOcr
      ? '# Page ${pageIndex + 1} $pdfPageWithoutTextMarker'
      : '# Page ${pageIndex + 1}\n${regions.map((region) => region.text).join('\n\n')}';
}

/// Inferred text regions for a document, in page order.
///
/// The package's reflow is a suggestion: PDF files do not carry a universal
/// reading-order contract. Moving a region changes only the order in [text],
/// not its extracted wording, page identity, or bounds.
final class PdfDocumentLayout {
  PdfDocumentLayout({required List<PdfTextPage> pages})
    : pages = List.unmodifiable(pages);

  final List<PdfTextPage> pages;

  bool get needsOrderReview => pages.any((page) => page.regions.length > 1);

  PdfDocumentLayout reorderRegion(int pageIndex, int fromIndex, int toIndex) {
    RangeError.checkValidIndex(pageIndex, pages, 'pageIndex');
    final reordered = List<PdfTextPage>.of(pages);
    reordered[pageIndex] = pages[pageIndex].reorderRegions(fromIndex, toIndex);
    return PdfDocumentLayout(pages: reordered);
  }

  /// Replaces a page's OCR-needed marker with regions for the same source page.
  PdfDocumentLayout replacePage(PdfTextPage page) {
    RangeError.checkValidIndex(page.pageIndex, pages, 'pageIndex');
    final original = pages[page.pageIndex];
    if (!original.needsOcr ||
        page.needsOcr ||
        original.pageIndex != page.pageIndex ||
        original.width != page.width ||
        original.height != page.height ||
        original.rotation != page.rotation) {
      throw ArgumentError.value(
        page,
        'page',
        'must fill an OCR-needed page without changing its geometry',
      );
    }
    final existingLength = pages.fold<int>(
      0,
      (length, current) =>
          length +
          current.regions.fold<int>(
            0,
            (sum, region) => sum + region.text.length,
          ),
    );
    final recognizedLength = page.regions.fold<int>(
      0,
      (length, region) => length + region.text.length,
    );
    if (existingLength + recognizedLength > maxPdfTextLength) {
      throw const PdfDocumentException('The PDF document is too large.');
    }
    final updated = List<PdfTextPage>.of(pages);
    updated[page.pageIndex] = page;
    return PdfDocumentLayout(pages: updated);
  }

  /// Rebuilds page-labelled plain text from one translation per text region.
  ///
  /// The outer and inner lists follow this layout's page and corrected region
  /// order. Pages without a text layer require an empty list and keep their OCR
  /// marker; other pages require exactly one translation per source region.
  String translatedText(List<List<String>> regionTranslationsByPage) {
    if (regionTranslationsByPage.length != pages.length) {
      throw ArgumentError.value(
        regionTranslationsByPage.length,
        'regionTranslationsByPage',
        'must match the PDF page count',
      );
    }
    final translatedPages = <String>[];
    for (var index = 0; index < pages.length; index++) {
      final page = pages[index];
      final translatedRegions = regionTranslationsByPage[index];
      if (page.needsOcr) {
        if (translatedRegions.isNotEmpty) {
          throw ArgumentError.value(
            translatedRegions.length,
            'regionTranslationsByPage[$index]',
            'a page without text must not have translations',
          );
        }
        translatedPages.add(page.text);
        continue;
      }
      if (translatedRegions.length != page.regions.length) {
        throw ArgumentError.value(
          translatedRegions.length,
          'regionTranslationsByPage[$index]',
          'must match the PDF region count',
        );
      }
      translatedPages.add(
        '# Page ${page.pageIndex + 1}\n${translatedRegions.join('\n\n')}',
      );
    }
    return translatedPages.join('\n\n');
  }

  String get text => pages.map((page) => page.text).join('\n\n');
}

/// Extracts text blocks and their page positions from a PDF.
///
/// Pages are preserved in document order. Each page's blocks use the
/// extractor's inferred paragraph order and retain page-space bounds for
/// optional user correction. A page with no text blocks keeps its heading and
/// carries [pdfPageWithoutTextMarker]. Images are not rendered or OCRed.
///
/// Throws [PdfDocumentException] when [bytes] is not a readable PDF (an
/// encrypted document without its password included), or when the document
/// exceeds [maxPages] or [maxLength].
PdfDocumentLayout pdfDocumentLayout(
  Uint8List bytes, {
  int maxPages = maxPdfPages,
  int maxLength = maxPdfTextLength,
}) {
  try {
    final document = pdf.PdfDocument.open(bytes);
    if (document.pageCount > maxPages) {
      throw const PdfDocumentException('The PDF document has too many pages.');
    }
    final pages = <PdfTextPage>[];
    var length = 0;
    for (var index = 0; index < document.pageCount; index++) {
      final page = document.page(index);
      final box = page.cropBox;
      final blocks = PdfTextExtractor.reflowPage(document, index).blocks;
      final regions = <PdfTextRegion>[];
      for (var regionIndex = 0; regionIndex < blocks.length; regionIndex++) {
        final block = blocks[regionIndex];
        if (block.text.trim().isEmpty) continue;
        length += block.text.length;
        if (length > maxLength) {
          throw const PdfDocumentException('The PDF document is too large.');
        }
        regions.add(
          PdfTextRegion(
            regionIndex: regionIndex,
            bounds: PdfTextBounds(
              left: block.bounds.left,
              bottom: block.bounds.bottom,
              right: block.bounds.right,
              top: block.bounds.top,
            ),
            text: block.text,
          ),
        );
      }
      pages.add(
        PdfTextPage(
          pageIndex: index,
          width: box.width,
          height: box.height,
          rotation: page.rotation,
          regions: regions,
        ),
      );
    }
    return PdfDocumentLayout(pages: pages);
  } on PdfDocumentException {
    rethrow;
  } on Object {
    // The engine reads untrusted bytes; any failure keeps the draft intact.
    throw const PdfDocumentException('The PDF document could not be read.');
  }
}

/// Extracts editable text in the PDF extractor's suggested reading order.
///
/// Use [pdfDocumentLayout] when the user should be able to correct the order.
String pdfDocumentText(
  Uint8List bytes, {
  int maxPages = maxPdfPages,
  int maxLength = maxPdfTextLength,
}) => pdfDocumentLayout(bytes, maxPages: maxPages, maxLength: maxLength).text;
