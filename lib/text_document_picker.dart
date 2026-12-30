import 'dart:convert';
import 'dart:typed_data' show BytesBuilder;

import 'package:file_selector_platform_interface/file_selector_platform_interface.dart';

import 'docx_document.dart';
import 'epub_document.dart';
import 'html_document.dart';
import 'odp_document.dart';
import 'ods_document.dart';
import 'odt_document.dart';
import 'pdf_document.dart';
import 'pptx_document.dart';
import 'xlsx_document.dart';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

const _mobileImport = MethodChannel('org.kotoha/text_import');

// Bound raw source-file I/O before decode and keep the draft intact. This is
// not a measured editor-safe size: decoded documents and images use more memory
// than their bytes, and the 16 MiB profile failure cause is unconfirmed.
const maxTextImportBytes = 8 * 1024 * 1024;

class TextDocument {
  const TextDocument(this.name, this.readAsBytes);

  final String name;
  final Future<Uint8List> Function() readAsBytes;
}

// A size refusal is not a malformed document. Subclassing FormatException
// keeps existing import callers fail-closed while restore reports it distinctly.
class TextDocumentTooLarge extends FormatException {
  const TextDocumentTooLarge() : super('Document exceeds size limit.');
}

// The OS file filter is advisory. Callers reject unsupported names themselves;
// this type lets restore distinguish a wrong file type from a malformed workspace document.
class UnsupportedTextDocument extends FormatException {
  const UnsupportedTextDocument() : super('Unsupported text document.');
}

class ImageRecognitionLanguageUnavailable extends FormatException {
  const ImageRecognitionLanguageUnavailable()
    : super('Source language is unavailable for image recognition.');
}

class ImageTextNotRecognized extends FormatException {
  const ImageTextNotRecognized()
    : super('No text was recognized in the image.');
}

class ImageRecognitionFileTooLarge extends FormatException {
  const ImageRecognitionFileTooLarge()
    : super('Image exceeds the import size limit.');
}

class ImageRecognitionFailed extends FormatException {
  const ImageRecognitionFailed() : super('Image text recognition failed.');
}

/// File-name extensions a source import accepts.
const sourceImportExtensions = [
  'txt',
  'md',
  'markdown',
  'srt',
  'vtt',
  'docx',
  'odt',
  'ods',
  'odp',
  'html',
  'htm',
  'epub',
  'pptx',
  'xlsx',
  'pdf',
  'json',
  'csv',
  'tsv',
  'xml',
];

/// File-name extensions a workspace export or backup uses.
const workspaceDocumentExtensions = ['txt', 'md', 'markdown'];

/// Whether [name] ends with one of [extensions], ignoring case.
bool hasDocumentExtension(String name, List<String> extensions) {
  final lower = name.toLowerCase();
  return extensions.any((extension) => lower.endsWith('.$extension'));
}

/// Opens one user-selected iOS image and returns recognized plain text only.
/// The native adapter reads image bytes in memory and applies Vision locally;
/// this channel never returns or retains the selected path or image bytes.
Future<String?> recognizeImageText({required String sourceLanguage}) async {
  if (kIsWeb || defaultTargetPlatform != TargetPlatform.iOS) {
    throw UnsupportedError(
      'On-device image recognition is only available on iOS.',
    );
  }
  try {
    final text = await _mobileImport.invokeMethod<String?>('openImageText', {
      'maxBytes': maxTextImportBytes,
      'sourceLanguage': sourceLanguage,
    });
    if (text != null && text.trim().isEmpty) {
      throw const ImageTextNotRecognized();
    }
    return text;
  } on MissingPluginException {
    throw const ImageRecognitionFailed();
  } on PlatformException catch (error) {
    switch (error.code) {
      case 'too_large':
        throw const ImageRecognitionFileTooLarge();
      case 'image_language_unavailable':
        throw const ImageRecognitionLanguageUnavailable();
      case 'no_text_recognized':
        throw const ImageTextNotRecognized();
      default:
        throw const ImageRecognitionFailed();
    }
  }
}

/// Decodes a picked source document into editable text.
///
/// Native apps run document parsers off the UI isolate. Send only the
/// bytes, not the selected path, file handle or workspace.
Future<String> decodeSourceDocument(String name, Uint8List bytes) async {
  final extension = name.substring(name.lastIndexOf('.') + 1).toLowerCase();
  final String Function(Uint8List)? convert = switch (extension) {
    'docx' => docxDocumentText,
    'odt' => odtDocumentText,
    'ods' => odsDocumentText,
    'odp' => odpDocumentText,
    'epub' => epubDocumentText,
    'pptx' => pptxDocumentText,
    'xlsx' => xlsxDocumentText,
    'pdf' => pdfDocumentText,
    'html' || 'htm' => _decodeHtml,
    _ => null,
  };
  if (convert != null) return compute(convert, bytes);
  return utf8.decode(bytes, allowMalformed: false);
}

/// Extracts a PDF layout off the UI isolate so its inferred order can be
/// reviewed before the text is applied to the workspace.
Future<PdfDocumentLayout> decodePdfDocumentLayout(Uint8List bytes) =>
    compute(pdfDocumentLayout, bytes);

String _decodeHtml(Uint8List bytes) => htmlDocumentText(utf8.decode(bytes));

Future<TextDocument?> pickTextDocument({
  required List<String> extensions,
}) async {
  if (defaultTargetPlatform == TargetPlatform.android ||
      defaultTargetPlatform == TargetPlatform.iOS) {
    Object? reply;
    try {
      reply = await _mobileImport.invokeMethod<Object?>('open', {
        'maxBytes': maxTextImportBytes,
      });
    } on PlatformException catch (e) {
      // Native adapters enforce maxBytes and report an oversized document as
      // too_large. Preserve the size cause; other codes stay distinct for restore.
      if (e.code == 'too_large') throw const TextDocumentTooLarge();
      rethrow;
    }
    if (reply == null) return null;
    if (reply is! Map ||
        reply['name'] is! String ||
        (reply['name'] as String).isEmpty ||
        reply['bytes'] is! Uint8List) {
      throw const FormatException('Invalid document response.');
    }
    final bytes = reply['bytes'] as Uint8List;
    if (bytes.length > maxTextImportBytes) {
      throw const TextDocumentTooLarge();
    }
    return TextDocument(reply['name'] as String, () async => bytes);
  }
  final file = await FileSelectorPlatform.instance.openFile(
    acceptedTypeGroups: [
      XTypeGroup(
        extensions: extensions,
        uniformTypeIdentifiers: [
          'public.utf8-plain-text',
          'net.daringfireball.markdown',
          if (extensions.contains('docx'))
            'org.openxmlformats.wordprocessingml.document',
          if (extensions.contains('odt')) 'org.oasis-open.opendocument.text',
          if (extensions.contains('ods'))
            'org.oasis-open.opendocument.spreadsheet',
          if (extensions.contains('odp'))
            'org.oasis-open.opendocument.presentation',
          if (extensions.contains('html')) 'public.html',
          if (extensions.contains('epub')) 'org.idpf.epub-container',
          if (extensions.contains('pptx'))
            'org.openxmlformats.presentationml.presentation',
          if (extensions.contains('xlsx'))
            'org.openxmlformats.spreadsheetml.sheet',
          if (extensions.contains('pdf')) 'com.adobe.pdf',
          if (extensions.contains('json')) 'public.json',
          if (extensions.contains('csv')) 'public.comma-separated-values-text',
          if (extensions.contains('tsv')) 'public.tab-separated-values-text',
          if (extensions.contains('xml')) 'public.xml',
        ],
      ),
    ],
  );
  if (file == null) return null;
  return TextDocument(file.name, () async {
    // The name is validated by the caller before this closure runs. Checking
    // the size here keeps an unsupported file from being reported as too large.
    if (await file.length() > maxTextImportBytes) {
      throw const TextDocumentTooLarge();
    }
    // The file may grow between the length check and the deferred read.
    final bytes = BytesBuilder(copy: false);
    await for (final chunk in file.openRead()) {
      if (chunk.length > maxTextImportBytes - bytes.length) {
        throw const TextDocumentTooLarge();
      }
      bytes.add(chunk);
    }
    return bytes.takeBytes();
  });
}
