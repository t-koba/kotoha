import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kotoha/pptx_document.dart';

Uint8List _package(Map<String, String> parts) {
  final archive = Archive();
  parts.forEach(
    (name, content) => archive.addFile(ArchiveFile.string(name, content)),
  );
  return Uint8List.fromList(ZipEncoder().encode(archive));
}

const _namespaces =
    'xmlns:p="http://schemas.openxmlformats.org/presentationml/2006/main" '
    'xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main" '
    'xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships"';

const _presentation =
    '<?xml version="1.0"?>'
    '<p:presentation $_namespaces>'
    '<p:sldIdLst><p:sldId id="256" r:id="rId2"/>'
    '<p:sldId id="257" r:id="rId7"/></p:sldIdLst></p:presentation>';

const _presentationRelationships =
    '<?xml version="1.0"?>'
    '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
    '<Relationship Id="rId2" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/slide" Target="slides/slide2.xml"/>'
    '<Relationship Id="rId7" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/slide" Target="slides/slide1.xml"/>'
    '</Relationships>';

String _slide(String body) =>
    '<?xml version="1.0"?><p:sld $_namespaces>'
    '<p:cSld><p:spTree>$body</p:spTree></p:cSld></p:sld>';

String _notes(String body) =>
    '<?xml version="1.0"?><p:notes $_namespaces>'
    '<p:cSld><p:spTree>$body</p:spTree></p:cSld></p:notes>';

String _shape(String paragraphs) =>
    '<p:sp><p:txBody><a:bodyPr/>$paragraphs</p:txBody></p:sp>';

String _paragraph(String text) => '<a:p><a:r><a:t>$text</a:t></a:r></a:p>';

const _notesRelationships =
    '<?xml version="1.0"?>'
    '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
    '<Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/notesSlide" Target="../notesSlides/notesSlide1.xml"/>'
    '</Relationships>';

void main() {
  group('pptxDocumentText', () {
    test('reads slides in presentation order with shapes, tables and notes', () {
      final bytes = _package({
        'ppt/presentation.xml': _presentation,
        'ppt/_rels/presentation.xml.rels': _presentationRelationships,
        'ppt/slides/slide2.xml': _slide(
          '${_shape('${_paragraph('Second slide')}${_paragraph('- bullet')}')}'
          '<p:graphicFrame><a:graphic><a:graphicData><a:tbl>'
          '<a:tr><a:tc><a:txBody>${_paragraph('a')}</a:txBody></a:tc>'
          '<a:tc><a:txBody>${_paragraph('b')}</a:txBody></a:tc></a:tr>'
          '</a:tbl></a:graphicData></a:graphic></p:graphicFrame>',
        ),
        'ppt/slides/_rels/slide2.xml.rels': _notesRelationships,
        'ppt/notesSlides/notesSlide1.xml': _notes(
          _shape(_paragraph('Speaker note')) +
              _shape('<a:p><a:fld type="slidenum"><a:t>1</a:t></a:fld></a:p>'),
        ),
        'ppt/slides/slide1.xml': _slide(_shape(_paragraph('First slide'))),
      });

      expect(
        pptxDocumentText(bytes),
        '# Slide 1\nSecond slide\n- bullet\n\na\tb\n\nSpeaker note\n\n'
        '# Slide 2\nFirst slide\n',
      );
    });

    test('a presentation without slides has no text', () {
      final bytes = _package({
        'ppt/presentation.xml':
            '<?xml version="1.0"?><p:presentation $_namespaces>'
            '<p:sldIdLst/></p:presentation>',
      });

      expect(pptxDocumentText(bytes), '');
    });

    test('bounds the total bytes read', () {
      final bytes = _package({
        'ppt/presentation.xml': _presentation,
        'ppt/_rels/presentation.xml.rels': _presentationRelationships,
        'ppt/slides/slide2.xml': _slide(_shape(_paragraph('x' * 100))),
        'ppt/slides/slide1.xml': _slide(_shape(_paragraph('y' * 100))),
      });

      expect(
        () => pptxDocumentText(bytes, maxTotalBytes: 150),
        throwsA(isA<PptxDocumentException>()),
      );
    });

    test('fails clearly for unreadable packages', () {
      expect(
        () => pptxDocumentText(Uint8List.fromList(utf8.encode('not a zip'))),
        throwsA(isA<PptxDocumentException>()),
      );
      expect(
        () => pptxDocumentText(_package({'readme.txt': 'x'})),
        throwsA(isA<PptxDocumentException>()),
      );
      final oversized = _package({
        'ppt/presentation.xml': _presentation,
        'ppt/_rels/presentation.xml.rels': _presentationRelationships,
        'ppt/slides/slide2.xml': _slide(_shape(_paragraph('x' * 1000))),
      });
      expect(
        () => pptxDocumentText(oversized, maxPartBytes: 800),
        throwsA(isA<PptxDocumentException>()),
      );
    });
  });
}
