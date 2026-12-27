import 'dart:convert';
import 'dart:typed_data';

/// Builds a minimal PDF with one content stream per page for parser tests.
Uint8List pdfWithContents(
  List<String> pageContents, {
  List<int> rotations = const [],
}) {
  if (rotations.isNotEmpty && rotations.length != pageContents.length) {
    throw ArgumentError.value(rotations, 'rotations');
  }
  final font = 3 + pageContents.length * 2;
  final objects = <String>[
    '<< /Type /Catalog /Pages 2 0 R >>',
    '<< /Type /Pages /Kids '
        '[${[for (var i = 0; i < pageContents.length; i++) '${3 + i * 2} 0 R'].join(' ')}] '
        '/Count ${pageContents.length} >>',
  ];
  for (var i = 0; i < pageContents.length; i++) {
    final page = 3 + i * 2;
    final rotation = rotations.isEmpty ? '' : ' /Rotate ${rotations[i]}';
    objects.add(
      '<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792]$rotation '
      '/Contents ${page + 1} 0 R '
      '/Resources << /Font << /F1 $font 0 R >> >> >>',
    );
    final content = pageContents[i];
    objects.add(
      '<< /Length ${utf8.encode(content).length} >>\nstream\n$content\nendstream',
    );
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
  return Uint8List.fromList(utf8.encode(buffer.toString()));
}

/// Builds simple Helvetica text pages, retaining the historical test fixture.
Uint8List pdfWithTextPages(List<String> pages) => pdfWithContents([
  for (final page in pages) 'BT /F1 24 Tf 72 720 Td ($page) Tj ET',
]);
