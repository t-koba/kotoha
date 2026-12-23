import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kotoha/epub_document.dart';

Uint8List _package(Map<String, String> parts) {
  final archive = Archive();
  parts.forEach(
    (name, content) => archive.addFile(ArchiveFile.string(name, content)),
  );
  return Uint8List.fromList(ZipEncoder().encode(archive));
}

const _container =
    '<?xml version="1.0"?>'
    '<container version="1.0" '
    'xmlns="urn:oasis:names:tc:opendocument:xmlns:container">'
    '<rootfiles><rootfile full-path="OEBPS/content.opf" '
    'media-type="application/oebps-package+xml"/></rootfiles></container>';

String _opf({required String manifest, required String spine}) =>
    '<?xml version="1.0"?>'
    '<package xmlns="http://www.idpf.org/2007/opf" version="3.0">'
    '<metadata/><manifest>$manifest</manifest><spine>$spine</spine></package>';

String _chapter(String body) =>
    '<?xml version="1.0" encoding="UTF-8"?>'
    '<html xmlns="http://www.w3.org/1999/xhtml"><head><title>T</title></head>'
    '<body>$body</body></html>';

void main() {
  group('epubDocumentText', () {
    test('reads the spine in reading order with structure', () {
      final bytes = _package({
        'META-INF/container.xml': _container,
        'OEBPS/content.opf': _opf(
          manifest:
              '<item id="c1" href="ch1.xhtml" '
              'media-type="application/xhtml+xml"/>'
              '<item id="c2" href="ch2.xhtml" '
              'media-type="application/xhtml+xml"/>'
              '<item id="nav" href="nav.xhtml" '
              'media-type="application/xhtml+xml" properties="nav"/>'
              '<item id="notes" href="notes.xhtml" '
              'media-type="application/xhtml+xml"/>'
              '<item id="img" href="pic.png" media-type="image/png"/>',
          spine:
              '<itemref idref="c2"/><itemref idref="c1"/>'
              '<itemref idref="img"/><itemref idref="nav" linear="no"/>'
              '<itemref idref="notes" linear="no"/>',
        ),
        'OEBPS/ch1.xhtml': _chapter(
          '<h1>First</h1><ul><li>one</li></ul>'
          '<table><tr><td>a</td><td>b</td></tr></table>',
        ),
        'OEBPS/ch2.xhtml': _chapter(
          '<h2>Second</h2><p>Two <a href="/x">link</a>.</p>',
        ),
        'OEBPS/nav.xhtml': _chapter('<nav><p>Contents</p></nav>'),
        'OEBPS/notes.xhtml': _chapter('<p>Note</p>'),
        'OEBPS/pic.png': 'PNG',
      });

      expect(
        epubDocumentText(bytes),
        '## Second\n\nTwo link (/x).\n\n# First\n\n- one\n\na\tb\n',
      );
    });

    test('resolves relative and percent-encoded content paths', () {
      final bytes = _package({
        'META-INF/container.xml': _container.replaceFirst(
          'OEBPS/content.opf',
          'OEBPS/package.opf',
        ),
        'OEBPS/package.opf': _opf(
          manifest:
              '<item id="c1" href="../Text/ch%201.xhtml" '
              'media-type="application/xhtml+xml"/>',
          spine: '<itemref idref="c1"/>',
        ),
        'Text/ch 1.xhtml': _chapter('<p>Chapter one</p>'),
      });

      expect(epubDocumentText(bytes), 'Chapter one\n');
    });

    test('bounds the total bytes read', () {
      final bytes = _package({
        'META-INF/container.xml': _container,
        'OEBPS/content.opf': _opf(
          manifest:
              '<item id="c1" href="ch1.xhtml" '
              'media-type="application/xhtml+xml"/>'
              '<item id="c2" href="ch2.xhtml" '
              'media-type="application/xhtml+xml"/>',
          spine: '<itemref idref="c1"/><itemref idref="c2"/>',
        ),
        'OEBPS/ch1.xhtml': _chapter('<p>${'x' * 100}</p>'),
        'OEBPS/ch2.xhtml': _chapter('<p>${'y' * 100}</p>'),
      });

      expect(
        () => epubDocumentText(bytes, maxTotalBytes: 150),
        throwsA(isA<EpubDocumentException>()),
      );
    });

    test('falls back to the package document in the zip', () {
      final bytes = _package({
        'book.opf': _opf(
          manifest:
              '<item id="c1" href="ch.xhtml" '
              'media-type="application/xhtml+xml"/>',
          spine: '<itemref idref="c1"/>',
        ),
        'ch.xhtml': _chapter('<p>Hi</p>'),
      });

      expect(epubDocumentText(bytes), 'Hi\n');
    });

    test('fails clearly for unreadable packages', () {
      expect(
        () => epubDocumentText(Uint8List.fromList(utf8.encode('not a zip'))),
        throwsA(isA<EpubDocumentException>()),
      );
      expect(
        () => epubDocumentText(_package({'readme.txt': 'x'})),
        throwsA(isA<EpubDocumentException>()),
      );
      final oversized = _package({
        'META-INF/container.xml': _container,
        'OEBPS/content.opf': _opf(
          manifest:
              '<item id="c1" href="ch.xhtml" '
              'media-type="application/xhtml+xml"/>',
          spine: '<itemref idref="c1"/>',
        ),
        'OEBPS/ch.xhtml': _chapter('<p>${'x' * 500}</p>'),
      });
      expect(
        () => epubDocumentText(oversized, maxPartBytes: 400),
        throwsA(isA<EpubDocumentException>()),
      );
    });
  });
}
