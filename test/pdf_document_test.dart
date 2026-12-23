import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:kotoha/pdf_document.dart';

// A minimal generator: one Helvetica font, one content stream per page.
String _pdf(List<String> pages) {
  final font = 3 + pages.length * 2;
  final objects = <String>[
    '<< /Type /Catalog /Pages 2 0 R >>',
    '<< /Type /Pages /Kids [${[for (var i = 0; i < pages.length; i++) '${3 + i * 2} 0 R'].join(' ')}] /Count ${pages.length} >>',
  ];
  for (var i = 0; i < pages.length; i++) {
    final page = 3 + i * 2;
    objects.add(
      '<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] '
      '/Contents ${page + 1} 0 R '
      '/Resources << /Font << /F1 $font 0 R >> >> >>',
    );
    final content = 'BT /F1 24 Tf 72 720 Td (${pages[i]}) Tj ET';
    objects.add('<< /Length ${content.length} >>\nstream\n$content\nendstream');
  }
  objects.add('<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>');
  final buffer = StringBuffer('%PDF-1.4\n');
  final offsets = <int>[];
  for (var i = 0; i < objects.length; i++) {
    offsets.add(buffer.length);
    buffer.write('${i + 1} 0 obj\n${objects[i]}\nendobj\n');
  }
  final xref = buffer.length;
  buffer.write('xref\n0 ${objects.length + 1}\n0000000000 65535 f \n');
  for (final offset in offsets) {
    buffer.write('${offset.toString().padLeft(10, '0')} 00000 n \n');
  }
  buffer.write(
    'trailer\n<< /Size ${objects.length + 1} /Root 1 0 R >>\n'
    'startxref\n$xref\n%%EOF\n',
  );
  return buffer.toString();
}

Uint8List _bytes(String value) => Uint8List.fromList(utf8.encode(value));

void main() {
  test('reads one page of text under a page heading', () {
    expect(pdfDocumentText(_bytes(_pdf(['Hello PDF']))), '# Page 1\nHello PDF');
  });

  test('keeps document page order and marks a page without text', () {
    final text = pdfDocumentText(_bytes(_pdf(['First', '', 'Third'])));
    expect(text, contains('# Page 1\nFirst'));
    expect(text, contains('# Page 2 $pdfPageWithoutTextMarker'));
    expect(text, contains('# Page 3\nThird'));
    expect(text.indexOf('First'), lessThan(text.indexOf('Third')));
  });

  test('marks every page of a document with no text layer', () {
    final text = pdfDocumentText(_bytes(_pdf(['', ''])));
    expect(
      text,
      '# Page 1 $pdfPageWithoutTextMarker\n\n'
      '# Page 2 $pdfPageWithoutTextMarker',
    );
  });

  test('rejects bytes that are not a PDF', () {
    expect(
      () => pdfDocumentText(_bytes('not a pdf at all')),
      throwsA(isA<PdfDocumentException>()),
    );
  });

  test('rejects a document over the page bound', () {
    expect(
      () => pdfDocumentText(_bytes(_pdf(['One', 'Two'])), maxPages: 1),
      throwsA(isA<PdfDocumentException>()),
    );
  });

  test('rejects a document over the text bound', () {
    expect(
      () => pdfDocumentText(_bytes(_pdf(['Hello PDF'])), maxLength: 3),
      throwsA(isA<PdfDocumentException>()),
    );
  });
}
