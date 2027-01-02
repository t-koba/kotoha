import 'dart:convert';
import 'dart:typed_data' show BytesBuilder;

import 'package:file_selector_platform_interface/file_selector_platform_interface.dart';

import 'audio_subtitles.dart';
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
final Set<String> _activeMacAudioRequests = {};
final Set<String> _cancelledMacAudioRequests = {};

// Bound raw source-file I/O before decode and keep the draft intact. This is
// not a measured editor-safe size: decoded documents and images use more memory
// than their bytes, and the 16 MiB profile failure cause is unconfirmed.
const maxTextImportBytes = 8 * 1024 * 1024;
const maxAudioImportBytes = 16 * 1024 * 1024;
const audioTextImportExtensions = ['aif', 'aiff', 'caf', 'm4a', 'mp3', 'wav'];

/// Installs the one-shot Android share-intent notification handler.
/// The native adapter retains only an in-memory payload until [takeSharedText].
void setSharedTextDeliveryHandler(Future<void> Function()? handler) {
  if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return;
  _mobileImport.setMethodCallHandler(
    handler == null
        ? null
        : (call) async {
            if (call.method != 'sharedTextAvailable') {
              throw MissingPluginException('Unknown text-import callback.');
            }
            await handler();
          },
  );
}

/// Consumes one Android plain-text share, if one is pending.
Future<String?> takeSharedText() async {
  if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return null;
  try {
    final value = await _mobileImport.invokeMapMethod<String, Object?>(
      'takeSharedText',
    );
    if (value == null) return null;
    if (value['error'] == 'too_large') throw const TextDocumentTooLarge();
    final text = value['text'];
    if (text is! String || text.isEmpty) return null;
    if (utf8.encode(text).length > maxTextImportBytes) {
      throw const TextDocumentTooLarge();
    }
    return text;
  } on MissingPluginException {
    return null;
  } on PlatformException {
    throw const FormatException('Shared text import failed.');
  }
}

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

class AudioRecognitionLanguageUnavailable extends FormatException {
  const AudioRecognitionLanguageUnavailable()
    : super('Source language is unavailable for audio recognition.');
}

class AudioRecognitionUnavailable extends FormatException {
  const AudioRecognitionUnavailable()
    : super('On-device speech recognition is unavailable.');
}

class AudioSpeechPermissionDenied extends FormatException {
  const AudioSpeechPermissionDenied()
    : super('Speech recognition permission is required.');
}

class AudioTextNotRecognized extends FormatException {
  const AudioTextNotRecognized() : super('No speech was recognized.');
}

class AudioRecognitionFileTooLarge extends FormatException {
  const AudioRecognitionFileTooLarge()
    : super('Audio exceeds the import size or duration limit.');
}

class AudioRecognitionFailed extends FormatException {
  const AudioRecognitionFailed() : super('Audio transcription failed.');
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

/// Opens one user-selected image and returns recognized plain text only.
/// iOS selects it in the native document picker; macOS and Windows use the
/// shared file selector and pass bounded bytes to their local OS recognizer
/// (Apple Vision or Windows.Media.Ocr). The path and image bytes never leave
/// the active import.
Future<String?> recognizeImageText({required String sourceLanguage}) async {
  final platform = defaultTargetPlatform;
  if (kIsWeb ||
      (platform != TargetPlatform.iOS &&
          platform != TargetPlatform.macOS &&
          platform != TargetPlatform.windows)) {
    throw UnsupportedError(
      'On-device image recognition is only available on Apple platforms and '
      'Windows.',
    );
  }
  final String? text;
  try {
    if (platform == TargetPlatform.iOS) {
      text = await _mobileImport.invokeMethod<String?>('openImageText', {
        'maxBytes': maxTextImportBytes,
        'sourceLanguage': sourceLanguage,
      });
    } else {
      final image = await pickImageDocument();
      if (image == null) return null;
      final bytes = await image.readAsBytes();
      text = await _mobileImport.invokeMethod<String?>('recognizeImageBytes', {
        'bytes': bytes,
        'maxBytes': maxTextImportBytes,
        'sourceLanguage': sourceLanguage,
      });
    }
  } on TextDocumentTooLarge {
    throw const ImageRecognitionFileTooLarge();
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
  } on Exception {
    throw const ImageRecognitionFailed();
  }
  if (text != null && text.trim().isEmpty) {
    throw const ImageTextNotRecognized();
  }
  return text;
}

/// Recognizes one image-only PDF page with Apple's on-device Vision service.
/// The caller keeps the selected PDF bytes only for the active import.
Future<PdfTextPage> recognizePdfPageText({
  required Uint8List bytes,
  required PdfTextPage page,
  required String sourceLanguage,
}) async {
  final platform = defaultTargetPlatform;
  if (kIsWeb ||
      (platform != TargetPlatform.iOS && platform != TargetPlatform.macOS)) {
    throw const ImageRecognitionFailed();
  }
  if (!page.needsOcr) throw const ImageRecognitionFailed();
  if (bytes.isEmpty || bytes.length > maxTextImportBytes) {
    throw const ImageRecognitionFileTooLarge();
  }
  try {
    final response = await _mobileImport.invokeMapMethod<String, Object?>(
      'recognizePdfPageText',
      {
        'bytes': bytes,
        'pageIndex': page.pageIndex,
        'sourceLanguage': sourceLanguage,
        'maxBytes': maxTextImportBytes,
      },
    );
    if (response == null || response['pageIndex'] != page.pageIndex) {
      throw const ImageRecognitionFailed();
    }
    final rawRegions = response['regions'];
    if (rawRegions is! List) throw const ImageRecognitionFailed();
    if (rawRegions.isEmpty) throw const ImageTextNotRecognized();
    final regions = <PdfTextRegion>[];
    for (final rawRegion in rawRegions) {
      if (rawRegion is! Map) throw const ImageRecognitionFailed();
      final text = rawRegion['text'];
      final left = rawRegion['left'];
      final bottom = rawRegion['bottom'];
      final right = rawRegion['right'];
      final top = rawRegion['top'];
      if (text is! String ||
          text.trim().isEmpty ||
          left is! num ||
          bottom is! num ||
          right is! num ||
          top is! num ||
          !left.isFinite ||
          !bottom.isFinite ||
          !right.isFinite ||
          !top.isFinite ||
          right <= left ||
          top <= bottom) {
        throw const ImageRecognitionFailed();
      }
      regions.add(
        PdfTextRegion(
          regionIndex: regions.length,
          bounds: PdfTextBounds(
            left: left.toDouble(),
            bottom: bottom.toDouble(),
            right: right.toDouble(),
            top: top.toDouble(),
          ),
          text: text,
        ),
      );
    }
    return PdfTextPage(
      pageIndex: page.pageIndex,
      width: page.width,
      height: page.height,
      rotation: page.rotation,
      regions: regions,
    );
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

/// Whether deployment configuration has enabled the native audio route.
/// Runtime language/on-device support is checked again after file selection.
Future<bool> isAudioTextEnabled() async {
  final platform = defaultTargetPlatform;
  if (kIsWeb ||
      (platform != TargetPlatform.iOS && platform != TargetPlatform.macOS)) {
    return false;
  }
  try {
    return await _mobileImport.invokeMethod<bool>('audioTextEnabled') ?? false;
  } on MissingPluginException {
    return false;
  } on PlatformException {
    return false;
  }
}

/// Returns final text from one user-selected file.
/// iOS also accepts a single-audio-track video; macOS stages bounded audio
/// bytes in private temporary storage. Both paths require Apple's on-device
/// recognizer.
Future<String?> recognizeAudioText({
  required String sourceLanguage,
  required String requestId,
}) => _recognizeAudio(
  sourceLanguage: sourceLanguage,
  requestId: requestId,
  includeTiming: false,
);

/// Returns an editable WebVTT source using final on-device speech timings.
Future<String?> recognizeAudioSubtitles({
  required String sourceLanguage,
  required String requestId,
}) => _recognizeAudio(
  sourceLanguage: sourceLanguage,
  requestId: requestId,
  includeTiming: true,
);

Future<String?> _recognizeAudio({
  required String sourceLanguage,
  required String requestId,
  required bool includeTiming,
}) async {
  final platform = defaultTargetPlatform;
  if (kIsWeb ||
      (platform != TargetPlatform.iOS && platform != TargetPlatform.macOS)) {
    throw UnsupportedError(
      'On-device audio transcription is only available on Apple platforms.',
    );
  }
  if (platform == TargetPlatform.macOS) {
    _activeMacAudioRequests.add(requestId);
  }
  try {
    final Object? result;
    if (platform == TargetPlatform.iOS) {
      result = await _mobileImport.invokeMethod<Object?>('openAudioText', {
        'maxBytes': maxAudioImportBytes,
        'sourceLanguage': sourceLanguage,
        'requestId': requestId,
        'includeTiming': includeTiming,
      });
    } else {
      final audio = await pickAudioDocument();
      if (audio == null || _cancelledMacAudioRequests.remove(requestId)) {
        return null;
      }
      final extension = _fileExtension(audio.name);
      if (!audioTextImportExtensions.contains(extension)) {
        throw const AudioRecognitionFailed();
      }
      final bytes = await audio.readAsBytes();
      if (_cancelledMacAudioRequests.remove(requestId)) return null;
      result = await _mobileImport.invokeMethod<Object?>(
        'recognizeAudioBytes',
        {
          'bytes': bytes,
          'maxBytes': maxAudioImportBytes,
          'sourceLanguage': sourceLanguage,
          'requestId': requestId,
          'sourceExtension': extension,
          'includeTiming': includeTiming,
        },
      );
    }
    if (result == null) return null;

    final String? text;
    if (includeTiming) {
      if (result is! Map ||
          result['text'] is! String ||
          result['segments'] is! List) {
        throw const AudioSubtitleTimingUnavailable();
      }
      final transcript = result['text'] as String;
      if (transcript.trim().isEmpty) throw const AudioTextNotRecognized();
      final rows = result['segments'] as List;
      final segments = <TimedSpeechSegment>[];
      for (final row in rows) {
        if (row is! Map ||
            row['startSeconds'] is! num ||
            row['durationSeconds'] is! num ||
            row['textRangeStart'] is! int ||
            row['textRangeLength'] is! int) {
          throw const AudioSubtitleTimingUnavailable();
        }
        segments.add(
          TimedSpeechSegment(
            startSeconds: (row['startSeconds'] as num).toDouble(),
            durationSeconds: (row['durationSeconds'] as num).toDouble(),
            textRangeStart: row['textRangeStart'] as int,
            textRangeLength: row['textRangeLength'] as int,
          ),
        );
      }
      text = timedSpeechTranscriptAsWebVtt(transcript, segments);
    } else {
      if (result is! String) throw const AudioRecognitionFailed();
      if (result.trim().isEmpty) throw const AudioTextNotRecognized();
      text = result;
    }
    return text;
  } on TextDocumentTooLarge {
    throw const AudioRecognitionFileTooLarge();
  } on MissingPluginException {
    throw const AudioRecognitionFailed();
  } on AudioSubtitleTimingUnavailable {
    rethrow;
  } on AudioTextNotRecognized {
    rethrow;
  } on PlatformException catch (error) {
    switch (error.code) {
      case 'audio_too_large':
        throw const AudioRecognitionFileTooLarge();
      case 'audio_language_unavailable':
        throw const AudioRecognitionLanguageUnavailable();
      case 'audio_on_device_unavailable':
        throw const AudioRecognitionUnavailable();
      case 'speech_permission_denied':
        throw const AudioSpeechPermissionDenied();
      case 'audio_no_speech':
        throw const AudioTextNotRecognized();
      default:
        throw const AudioRecognitionFailed();
    }
  } on Exception {
    throw const AudioRecognitionFailed();
  } finally {
    _activeMacAudioRequests.remove(requestId);
    _cancelledMacAudioRequests.remove(requestId);
  }
}

/// Cancels only the matching native audio request; late controls cannot cancel
/// a newer request after the previous operation has completed.
Future<void> cancelAudioTextRecognition({required String requestId}) async {
  final platform = defaultTargetPlatform;
  if (kIsWeb ||
      (platform != TargetPlatform.iOS && platform != TargetPlatform.macOS)) {
    return;
  }
  if (platform == TargetPlatform.macOS) {
    if (!_activeMacAudioRequests.contains(requestId)) return;
    _cancelledMacAudioRequests.add(requestId);
  }
  try {
    await _mobileImport.invokeMethod<void>('cancelAudioText', {
      'requestId': requestId,
    });
  } on MissingPluginException {
    // The corresponding recognition call reports the missing native adapter.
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

const imageTextImportExtensions = [
  'bmp',
  'gif',
  'heic',
  'heif',
  'jpg',
  'jpeg',
  'png',
  'tif',
  'tiff',
];

Future<TextDocument?> pickImageDocument() async {
  if (kIsWeb ||
      (defaultTargetPlatform != TargetPlatform.macOS &&
          defaultTargetPlatform != TargetPlatform.windows)) {
    return null;
  }
  final file = await FileSelectorPlatform.instance.openFile(
    acceptedTypeGroups: [
      XTypeGroup(
        extensions: imageTextImportExtensions,
        uniformTypeIdentifiers: ['public.image'],
      ),
    ],
  );
  if (file == null) return null;
  return TextDocument(
    file.name,
    () => _readBoundedSelection(
      length: () => file.length(),
      openRead: () => file.openRead(),
      maxBytes: maxTextImportBytes,
    ),
  );
}

Future<TextDocument?> pickAudioDocument() async {
  if (kIsWeb || defaultTargetPlatform != TargetPlatform.macOS) return null;
  final file = await FileSelectorPlatform.instance.openFile(
    acceptedTypeGroups: [
      XTypeGroup(
        extensions: audioTextImportExtensions,
        uniformTypeIdentifiers: ['public.audio'],
      ),
    ],
  );
  if (file == null) return null;
  return TextDocument(
    file.name,
    () => _readBoundedSelection(
      length: () => file.length(),
      openRead: () => file.openRead(),
      maxBytes: maxAudioImportBytes,
    ),
  );
}

String _fileExtension(String name) {
  final dot = name.lastIndexOf('.');
  return dot < 0 ? '' : name.substring(dot + 1).toLowerCase();
}

Future<Uint8List> _readBoundedSelection({
  required Future<int> Function() length,
  required Stream<List<int>> Function() openRead,
  required int maxBytes,
}) async {
  if (await length() > maxBytes) throw const TextDocumentTooLarge();
  final bytes = BytesBuilder(copy: false);
  await for (final chunk in openRead()) {
    if (chunk.length > maxBytes - bytes.length) {
      throw const TextDocumentTooLarge();
    }
    bytes.add(chunk);
  }
  return bytes.takeBytes();
}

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
  return TextDocument(
    file.name,
    () => _readBoundedSelection(
      length: () => file.length(),
      openRead: () => file.openRead(),
      maxBytes: maxTextImportBytes,
    ),
  );
}
