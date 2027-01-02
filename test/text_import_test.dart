import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:file_selector_platform_interface/file_selector_platform_interface.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kotoha/main.dart';
import 'package:kotoha/pdf_document.dart';
import 'package:kotoha/text_document_picker.dart';
import 'package:kotoha/subtitle_document.dart';
import 'package:kotoha/l10n/app_localizations.dart';
import 'package:kotoha/l10n/app_localizations_en.dart';
import 'package:kotoha/l10n/app_localizations_ja.dart';

import 'support/pdf_fixtures.dart';

class _Picker extends FileSelectorPlatform {
  Future<XFile?> Function() pick = () async => null;
  int calls = 0;

  @override
  Future<XFile?> openFile({
    List<XTypeGroup>? acceptedTypeGroups,
    String? initialDirectory,
    String? confirmButtonText,
  }) {
    calls++;
    expect(acceptedTypeGroups!.single.extensions, [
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
    ]);
    expect(acceptedTypeGroups.single.uniformTypeIdentifiers, [
      'public.utf8-plain-text',
      'net.daringfireball.markdown',
      'org.openxmlformats.wordprocessingml.document',
      'org.oasis-open.opendocument.text',
      'org.oasis-open.opendocument.spreadsheet',
      'org.oasis-open.opendocument.presentation',
      'public.html',
      'org.idpf.epub-container',
      'org.openxmlformats.presentationml.presentation',
      'org.openxmlformats.spreadsheetml.sheet',
      'com.adobe.pdf',
      'public.json',
      'public.comma-separated-values-text',
      'public.tab-separated-values-text',
      'public.xml',
    ]);
    expect(initialDirectory, isNull);
    return pick();
  }
}

class _SelectionPicker extends FileSelectorPlatform {
  Future<XFile?> Function() pick = () async => null;
  List<XTypeGroup>? acceptedTypes;

  @override
  Future<XFile?> openFile({
    List<XTypeGroup>? acceptedTypeGroups,
    String? initialDirectory,
    String? confirmButtonText,
  }) {
    acceptedTypes = acceptedTypeGroups;
    return pick();
  }
}

class _File extends XFile {
  _File(String name, this.byteLength, this.read) : super('/not-stored/$name');

  final int byteLength;
  final Future<Uint8List> Function() read;
  int reads = 0;

  @override
  Future<int> length() async => byteLength;

  @override
  Stream<Uint8List> openRead([int? start, int? end]) async* {
    yield await readAsBytes();
  }

  @override
  Future<Uint8List> readAsBytes() {
    reads++;
    return read();
  }
}

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  const genericNotice = 'Could not import this document.';
  final tooLargeNotice = AppLocalizationsEn().importSourceTooLargeNotice;
  late FileSelectorPlatform original;
  late _Picker picker;

  setUp(() {
    original = FileSelectorPlatform.instance;
    picker = _Picker();
    FileSelectorPlatform.instance = picker;
    binding.platformDispatcher.localesTestValue = [const Locale('en')];
  });
  tearDown(() {
    FileSelectorPlatform.instance = original;
    debugDefaultTargetPlatformOverride = null;
    binding.platformDispatcher.clearLocalesTestValue();
  });

  void importTest(String description, WidgetTesterCallback body) {
    testWidgets(description, (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.windows;
      try {
        await body(tester);
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    });
  }

  for (final platform in [TargetPlatform.macOS, TargetPlatform.windows]) {
    test(
      '$platform OCR sends bounded selected image bytes through the desktop picker',
      () async {
        debugDefaultTargetPlatformOverride = platform;
        const channel = MethodChannel('org.kotoha/text_import');
        final originalSelector = FileSelectorPlatform.instance;
        final picker = _SelectionPicker();
        FileSelectorPlatform.instance = picker;
        final calls = <MethodCall>[];
        binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
          call,
        ) async {
          calls.add(call);
          expect(call.method, 'recognizeImageBytes');
          expect(call.arguments, {
            'bytes': Uint8List.fromList([1, 2, 3]),
            'maxBytes': maxTextImportBytes,
            'sourceLanguage': 'en-US',
          });
          return 'recognized image text';
        });
        addTearDown(() {
          FileSelectorPlatform.instance = originalSelector;
          binding.defaultBinaryMessenger.setMockMethodCallHandler(
            channel,
            null,
          );
          debugDefaultTargetPlatformOverride = null;
        });
        final file = _File(
          'sample.PNG',
          3,
          () async => Uint8List.fromList([1, 2, 3]),
        );
        picker.pick = () async => file;

        expect(
          await recognizeImageText(sourceLanguage: 'en-US'),
          'recognized image text',
        );
        expect(
          picker.acceptedTypes!.single.extensions,
          imageTextImportExtensions,
        );
        expect(picker.acceptedTypes!.single.uniformTypeIdentifiers, [
          'public.image',
        ]);
        expect(file.reads, 1);
        expect(calls, hasLength(1));
      },
    );
  }

  test(
    'macOS image-only PDF page recognition uses the shared Vision channel',
    () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
      const channel = MethodChannel('org.kotoha/text_import');
      final page = PdfTextPage(
        pageIndex: 2,
        width: 612,
        height: 792,
        rotation: 90,
        regions: const [],
      );
      final bytes = Uint8List.fromList([0x25, 0x50, 0x44, 0x46]);
      final calls = <MethodCall>[];
      binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
        call,
      ) async {
        calls.add(call);
        expect(call.method, 'recognizePdfPageText');
        expect(call.arguments, {
          'bytes': bytes,
          'pageIndex': page.pageIndex,
          'sourceLanguage': 'en-US',
          'maxBytes': maxTextImportBytes,
        });
        return {
          'pageIndex': page.pageIndex,
          'regions': [
            {
              'left': 30.0,
              'bottom': 40.0,
              'right': 200.0,
              'top': 80.0,
              'text': 'Recognized page text',
            },
          ],
        };
      });
      addTearDown(() {
        binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, null);
        debugDefaultTargetPlatformOverride = null;
      });

      final recognized = await recognizePdfPageText(
        bytes: bytes,
        page: page,
        sourceLanguage: 'en-US',
      );
      expect(calls, hasLength(1));
      expect(recognized.pageIndex, page.pageIndex);
      expect(recognized.rotation, page.rotation);
      expect(recognized.regions.single.text, 'Recognized page text');
      expect(recognized.regions.single.bounds.left, 30);
      expect(recognized.regions.single.bounds.bottom, 40);
      expect(recognized.regions.single.bounds.right, 200);
      expect(recognized.regions.single.bounds.top, 80);
    },
  );

  test(
    'macOS audio transcription sends bounded selected bytes to Speech',
    () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
      const channel = MethodChannel('org.kotoha/text_import');
      final originalSelector = FileSelectorPlatform.instance;
      final picker = _SelectionPicker();
      FileSelectorPlatform.instance = picker;
      final calls = <MethodCall>[];
      binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
        call,
      ) async {
        calls.add(call);
        expect(call.method, 'recognizeAudioBytes');
        expect(call.arguments, {
          'bytes': Uint8List.fromList([1, 2, 3]),
          'maxBytes': maxAudioImportBytes,
          'sourceLanguage': 'en-US',
          'requestId': 'audio-file-1',
          'sourceExtension': 'wav',
          'includeTiming': false,
        });
        return 'recognized speech';
      });
      addTearDown(() {
        FileSelectorPlatform.instance = originalSelector;
        binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, null);
        debugDefaultTargetPlatformOverride = null;
      });
      final file = _File(
        'sample.WAV',
        3,
        () async => Uint8List.fromList([1, 2, 3]),
      );
      picker.pick = () async => file;

      expect(
        await recognizeAudioText(
          sourceLanguage: 'en-US',
          requestId: 'audio-file-1',
        ),
        'recognized speech',
      );
      expect(
        picker.acceptedTypes!.single.extensions,
        audioTextImportExtensions,
      );
      expect(picker.acceptedTypes!.single.uniformTypeIdentifiers, [
        'public.audio',
      ]);
      expect(file.reads, 1);
      expect(calls, hasLength(1));
    },
  );

  test('macOS audio subtitle import converts final segment timings', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    const channel = MethodChannel('org.kotoha/text_import');
    final originalSelector = FileSelectorPlatform.instance;
    final picker = _SelectionPicker();
    FileSelectorPlatform.instance = picker;
    binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
      call,
    ) async {
      expect(call.method, 'recognizeAudioBytes');
      expect((call.arguments as Map)['includeTiming'], true);
      return {
        'text': 'Hi. Bye.',
        'segments': [
          {
            'startSeconds': 0.0,
            'durationSeconds': 0.5,
            'textRangeStart': 0,
            'textRangeLength': 2,
          },
          {
            'startSeconds': 0.8,
            'durationSeconds': 0.5,
            'textRangeStart': 4,
            'textRangeLength': 3,
          },
        ],
      };
    });
    addTearDown(() {
      FileSelectorPlatform.instance = originalSelector;
      binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, null);
      debugDefaultTargetPlatformOverride = null;
    });
    picker.pick = () async =>
        _File('sample.wav', 3, () async => Uint8List.fromList([1, 2, 3]));

    final webVtt = await recognizeAudioSubtitles(
      sourceLanguage: 'en-US',
      requestId: 'audio-subtitles-1',
    );
    final parsed = parseSubtitleDocument(webVtt!);
    expect(parsed, isNotNull);
    expect(parsed!.format, SubtitleFormat.webVtt);
    expect(parsed.cues.map((cue) => cue.text), ['Hi.', 'Bye.']);
    expect(parsed.cues.map((cue) => cue.start.inMilliseconds), [0, 800]);
    expect(parsed.cues.map((cue) => cue.end.inMilliseconds), [500, 1300]);
  });

  test(
    'macOS audio selection enforces the byte bound and can be cancelled',
    () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
      const channel = MethodChannel('org.kotoha/text_import');
      final originalSelector = FileSelectorPlatform.instance;
      final picker = _SelectionPicker();
      FileSelectorPlatform.instance = picker;
      final calls = <MethodCall>[];
      binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
        call,
      ) async {
        calls.add(call);
        return null;
      });
      addTearDown(() {
        FileSelectorPlatform.instance = originalSelector;
        binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, null);
        debugDefaultTargetPlatformOverride = null;
      });
      final tooLarge = _File(
        'large.m4a',
        maxAudioImportBytes + 1,
        () async => throw StateError('oversized selections are not read'),
      );
      picker.pick = () async => tooLarge;
      await expectLater(
        recognizeAudioText(sourceLanguage: 'en', requestId: 'audio-large'),
        throwsA(isA<AudioRecognitionFileTooLarge>()),
      );
      expect(tooLarge.reads, 0);
      expect(calls, isEmpty);

      final selected = Completer<XFile?>();
      picker.pick = () => selected.future;
      final recognition = recognizeAudioText(
        sourceLanguage: 'en',
        requestId: 'audio-cancel',
      );
      await cancelAudioTextRecognition(requestId: 'audio-cancel');
      selected.complete(
        _File('cancel.wav', 1, () async => Uint8List.fromList([0])),
      );
      expect(await recognition, isNull);
      expect(calls.map((call) => call.method), ['cancelAudioText']);
    },
  );

  test(
    'iOS PDF page recognition preserves the native page-space regions',
    () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      const channel = MethodChannel('org.kotoha/text_import');
      final calls = <MethodCall>[];
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        return {
          'pageIndex': 2,
          'regions': [
            {
              'left': 72.0,
              'bottom': 80.0,
              'right': 310.0,
              'top': 112.0,
              'text': 'Recognized source',
            },
          ],
        };
      });
      addTearDown(() {
        messenger.setMockMethodCallHandler(channel, null);
        debugDefaultTargetPlatformOverride = null;
      });
      final sourcePage = PdfTextPage(
        pageIndex: 2,
        width: 612,
        height: 792,
        rotation: 90,
        regions: const [],
      );
      final bytes = Uint8List.fromList([1, 2, 3]);

      final result = await recognizePdfPageText(
        bytes: bytes,
        page: sourcePage,
        sourceLanguage: 'en-US',
      );

      expect(calls.single.method, 'recognizePdfPageText');
      final arguments = calls.single.arguments as Map<Object?, Object?>;
      expect(arguments['bytes'], bytes);
      expect(arguments['pageIndex'], 2);
      expect(arguments['sourceLanguage'], 'en-US');
      expect(arguments['maxBytes'], maxTextImportBytes);
      expect(result.pageIndex, sourcePage.pageIndex);
      expect(result.rotation, sourcePage.rotation);
      expect(result.regions.single.bounds.left, 72);
      expect(result.regions.single.bounds.bottom, 80);
      expect(result.regions.single.text, 'Recognized source');
    },
  );

  test(
    'native mobile document readers accept exactly the shared extensions',
    () {
      final expected = sourceImportExtensions.toSet();
      final readerMarkers = {
        'android/app/src/main/kotlin/org/kotoha/app/TextImportPlugin.kt': (
          'fun readDocument(',
          'fun readBackupDocument(',
        ),
        'ios/Runner/TextImportPlugin.swift': (
          'func read(_ url: URL',
          'func readImageText(',
        ),
      };
      for (final entry in readerMarkers.entries) {
        final path = entry.key;
        final source = File(path).readAsStringSync();
        final start = source.indexOf(entry.value.$1);
        expect(start, greaterThanOrEqualTo(0), reason: path);
        final end = source.indexOf(entry.value.$2, start);
        expect(end, greaterThan(start), reason: path);
        final reader = source.substring(start, end);
        final suffixes = RegExp(r'"\.([a-z0-9]+)"')
            .allMatches(reader)
            .map((match) => match[1])
            .toSet();
        expect(suffixes, expected, reason: path);
      }
    },
  );

  Finder field(String key) => find.byKey(ValueKey(key));
  TextEditingController controller(WidgetTester tester, String key) =>
      tester.widget<TextField>(field(key)).controller!;
  Future<void> open(WidgetTester tester, {String source = ''}) async {
    await tester.binding.setSurfaceSize(const Size(1200, 2200));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(const KotohaApp());
    await tester.enterText(field('source-text'), source);
  }

  Future<void> import(WidgetTester tester) async {
    final button = field('import-source');
    await tester.ensureVisible(button);
    expect(button.hitTestable(), findsOneWidget);
    await tester.tap(button);
    await tester.pumpAndSettle();
  }

  Future<void> waitForPdfOrderReview(WidgetTester tester) async {
    final dialog = field('pdf-reading-order-dialog');
    final failure = find.textContaining(genericNotice);
    for (var attempt = 0; attempt < 100; attempt++) {
      await tester.pump(const Duration(milliseconds: 50));
      if (dialog.evaluate().isNotEmpty) return;
      if (failure.evaluate().isNotEmpty) {
        fail('PDF import failed before presenting reading-order review.');
      }
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
    }
    fail('PDF import did not reach reading-order review.');
  }

  _File textFile(String name, String text) {
    final bytes = utf8.encode(text);
    return _File(name, bytes.length, () async => bytes);
  }

  importTest('a successful retry clears the previous failure notice', (
    tester,
  ) async {
    await open(tester);
    picker.pick = () async => _File(
      'bad.txt',
      4,
      () async => Uint8List.fromList([255, 254, 253, 252]),
    );
    await import(tester);
    expect(find.textContaining(genericNotice), findsOneWidget);

    picker.pick = () async => textFile('good.txt', 'new source');
    await import(tester);

    expect(controller(tester, 'source-text').text, 'new source');
    expect(find.textContaining(genericNotice), findsNothing);
  });

  importTest('a retry after the notice timed out still imports', (
    tester,
  ) async {
    await open(tester);
    picker.pick = () async => _File(
      'bad.txt',
      4,
      () async => Uint8List.fromList([255, 254, 253, 252]),
    );
    await import(tester);
    expect(find.textContaining(genericNotice), findsOneWidget);

    await tester.pump(const Duration(seconds: 6));
    await tester.pumpAndSettle();
    expect(find.textContaining(genericNotice), findsNothing);

    picker.pick = () async => textFile('good.txt', 'after timeout');
    await import(tester);
    expect(controller(tester, 'source-text').text, 'after timeout');
    expect(picker.calls, 2);
  });

  test('rich source imports extract body text and reject malformed files', () async {
    Uint8List package(String path, String xml) {
      final archive = Archive()..addFile(ArchiveFile.string(path, xml));
      return Uint8List.fromList(ZipEncoder().encode(archive));
    }

    final sources = {
      'note.DOCX': package(
        'word/document.xml',
        '<w:document xmlns:w="http://schemas.openxmlformats.org/'
            'wordprocessingml/2006/main"><w:body>'
            '<w:p><w:pPr><w:pStyle w:val="Heading1"/></w:pPr>'
            '<w:r><w:t>Title</w:t></w:r></w:p>'
            '<w:p><w:r><w:t>Body text</w:t></w:r></w:p></w:body></w:document>',
      ),
      'note.odt': package(
        'content.xml',
        '<office:document-content xmlns:office="urn:oasis:names:tc:'
            'opendocument:xmlns:office:1.0" xmlns:text="urn:oasis:names:tc:'
            'opendocument:xmlns:text:1.0"><office:body><office:text>'
            '<text:h text:outline-level="1">Title</text:h><text:p>Body text</text:p>'
            '</office:text></office:body></office:document-content>',
      ),
      'page.html': utf8.encode('<h1>Title</h1><p>Body <b>text</b></p>'),
    };
    for (final file in sources.entries) {
      expect(
        await decodeSourceDocument(file.key, file.value),
        '# Title\n\nBody text\n',
        reason: file.key,
      );
    }
    await expectLater(
      decodeSourceDocument('broken.docx', Uint8List(4)),
      throwsFormatException,
    );
  });

  importTest('PDF import lets a user correct inferred region order', (
    tester,
  ) async {
    await open(tester);
    final bytes = pdfWithContents([
      'BT /F1 12 Tf 72 720 Td (Left top) Tj 0 -18 Td (Left bottom) Tj ET\n'
          'BT /F1 12 Tf 320 720 Td (Right top) Tj 0 -18 Td (Right bottom) Tj ET',
    ]);
    final inferred = pdfDocumentLayout(bytes);
    expect(inferred.pages.single.regions.length, greaterThanOrEqualTo(2));
    final secondRegion = inferred.pages.single.regions[1];
    picker.pick = () async =>
        _File('two-column.pdf', bytes.length, () async => bytes);

    await import(tester);
    await waitForPdfOrderReview(tester);
    expect(field('pdf-reading-order-dialog'), findsOneWidget);
    final moveUp = field(
      'pdf-page-0-region-${secondRegion.regionIndex}-move-up',
    );
    expect(tester.widget<IconButton>(moveUp).onPressed, isNotNull);
    await tester.tap(moveUp);
    await tester.pumpAndSettle();
    await tester.tap(field('pdf-reading-order-use'));
    await tester.pumpAndSettle();

    expect(
      controller(tester, 'source-text').text,
      inferred.reorderRegion(0, 1, 0).text,
    );
    expect(controller(tester, 'source-text').text, isNot(inferred.text));
  });

  importTest('cancelling PDF order review leaves source text unchanged', (
    tester,
  ) async {
    await open(tester, source: 'existing source');
    final bytes = pdfWithContents([
      'BT /F1 12 Tf 72 720 Td (Left top) Tj 0 -18 Td (Left bottom) Tj ET\n'
          'BT /F1 12 Tf 320 720 Td (Right top) Tj 0 -18 Td (Right bottom) Tj ET',
    ]);
    picker.pick = () async =>
        _File('two-column.pdf', bytes.length, () async => bytes);

    await import(tester);
    await waitForPdfOrderReview(tester);
    expect(field('pdf-reading-order-dialog'), findsOneWidget);
    await tester.tap(field('pdf-reading-order-cancel'));
    await tester.pumpAndSettle();

    expect(controller(tester, 'source-text').text, 'existing source');
    expect(field('pdf-reading-order-dialog'), findsNothing);
  });

  importTest('a retry leaves an unrelated notice visible', (tester) async {
    await open(tester);
    picker.pick = () async => _File(
      'bad.txt',
      4,
      () async => Uint8List.fromList([255, 254, 253, 252]),
    );
    await import(tester);
    await tester.pump(const Duration(seconds: 6));
    await tester.pumpAndSettle();

    const foreignNotice = 'Enter a translation to copy.';
    await tester.tap(field('copy-translation-0'));
    await tester.pumpAndSettle();
    expect(find.text(foreignNotice), findsOneWidget);

    picker.pick = () async => textFile('good.txt', 'alongside notice');
    await import(tester);

    expect(controller(tester, 'source-text').text, 'alongside notice');
    expect(find.text(foreignNotice), findsOneWidget);
  });

  importTest('a failure queued behind a visible notice is never closed', (
    tester,
  ) async {
    await open(tester);
    const foreignNotice = 'Enter a translation to copy.';
    await tester.tap(field('copy-translation-0'));
    await tester.pump();
    expect(find.text(foreignNotice), findsOneWidget);

    picker.pick = () async => _File(
      'bad.txt',
      4,
      () async => Uint8List.fromList([255, 254, 253, 252]),
    );
    await import(tester);
    expect(find.text(foreignNotice), findsOneWidget);
    expect(
      find.descendant(
        of: find.byType(SnackBar),
        matching: find.textContaining(genericNotice),
      ),
      findsNothing,
    );
    final semantics = tester.ensureSemantics();
    final noticeSemantics = tester
        .getSemantics(field('source-import-notice'))
        .getSemanticsData();
    expect(noticeSemantics.flagsCollection.isLiveRegion, isTrue);
    expect(noticeSemantics.label, contains(genericNotice));
    semantics.dispose();

    picker.pick = () async => textFile('good.txt', 'over queued failure');
    await import(tester);

    expect(controller(tester, 'source-text').text, 'over queued failure');
    expect(find.text(foreignNotice), findsOneWidget);
    expect(field('source-import-notice'), findsNothing);
    expect(
      find.descendant(
        of: find.byType(SnackBar),
        matching: find.textContaining(genericNotice),
      ),
      findsNothing,
    );

    await tester.pump(const Duration(seconds: 6));
    await tester.pumpAndSettle();
    expect(find.text(foreignNotice), findsNothing);
    expect(find.textContaining(genericNotice), findsNothing);
  });

  importTest('cancellation keeps source without a replacement dialog', (
    tester,
  ) async {
    await open(tester, source: 'keep');
    await import(tester);
    expect(controller(tester, 'source-text').text, 'keep');
    expect(find.byType(AlertDialog), findsNothing);
    expect(find.byType(SnackBar), findsNothing);
    expect(picker.calls, 1);
  });

  for (final platform in [TargetPlatform.macOS, TargetPlatform.windows]) {
    importTest(
      '$platform imports multilingual BOM text, preserves all fields',
      (tester) async {
        debugDefaultTargetPlatformOverride = platform;
        picker.pick = () async =>
            textFile('sample.MaRkDoWn', '\uFEFF# 日本語\nمرحبا 🌏');
        await open(tester);
        await tester.enterText(field('source-language'), 'ja');
        await tester.enterText(field('target-language-0'), 'en');
        await tester.enterText(field('translation-text-0'), 'Manual one');
        final addTranslation = find.text('Add translation');
        await tester.scrollUntilVisible(
          addTranslation,
          300,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.tap(addTranslation);
        await tester.pumpAndSettle();
        await tester.enterText(field('target-language-1'), 'fr');
        await tester.enterText(field('translation-text-1'), 'Manual two');
        await import(tester);
        expect(controller(tester, 'source-text').text, '# 日本語\nمرحبا 🌏');
        expect(controller(tester, 'source-language').text, 'ja');
        expect(controller(tester, 'target-language-0').text, 'en');
        expect(controller(tester, 'translation-text-0').text, 'Manual one');
        expect(controller(tester, 'target-language-1').text, 'fr');
        expect(controller(tester, 'translation-text-1').text, 'Manual two');
        expect(field('mark-reviewed-0'), findsOneWidget);
        expect(field('mark-reviewed-1'), findsOneWidget);
        expect(find.byType(AlertDialog), findsNothing);
        // Existing manual editing remains available after importing.
        await tester.enterText(field('source-text'), 'edited');
        expect(controller(tester, 'source-text').text, 'edited');
      },
    );
  }

  for (final failure in [
    'extension',
    'UTF-8',
    'read',
    'picker',
    'size',
    'grew',
  ]) {
    importTest(
      '$failure failure reports the right notice and preserves source',
      (tester) async {
        final sizeFailure = failure == 'size' || failure == 'grew';
        final file = _File(
          failure == 'extension' ? 'private.xyz' : 'private.txt',
          failure == 'size' ? maxTextImportBytes + 1 : 2,
          () async {
            if (failure == 'read') throw Exception('/private/path');
            if (failure == 'size' || failure == 'grew') {
              return Uint8List(maxTextImportBytes + 1);
            }
            return Uint8List.fromList([0xc3, 0x28]);
          },
        );
        picker.pick = () async {
          if (failure == 'picker') {
            throw PlatformException(code: 'failure', message: '/private/path');
          }
          return file;
        };
        await open(tester, source: 'keep');
        await import(tester);
        expect(controller(tester, 'source-text').text, 'keep');
        expect(
          find.textContaining(sizeFailure ? tooLargeNotice : genericNotice),
          findsOneWidget,
        );
        expect(
          find.textContaining(sizeFailure ? genericNotice : tooLargeNotice),
          findsNothing,
        );
        expect(find.textContaining('private'), findsNothing);
        expect(find.byType(AlertDialog), findsNothing);
        expect(
          file.reads,
          ['extension', 'picker', 'size'].contains(failure) ? 0 : 1,
        );
      },
    );
  }

  importTest('replacement requires consent; decline leaves source intact', (
    tester,
  ) async {
    picker.pick = () async => textFile('sample.md', 'new text');
    await open(tester, source: 'keep');
    await import(tester);
    expect(controller(tester, 'source-text').text, 'keep');
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(controller(tester, 'source-text').text, 'keep');
    await import(tester);
    await tester.tap(find.text('Replace'));
    await tester.pumpAndSettle();
    expect(controller(tester, 'source-text').text, 'new text');
  });

  for (final phase in ['picker', 'read', 'confirmation']) {
    importTest('source edit during $phase is never replaced', (tester) async {
      final picked = Completer<XFile?>();
      final bytes = Completer<Uint8List>();
      picker.pick = phase == 'picker'
          ? () => picked.future
          : () async =>
                _File('sample.txt', 'imported'.length, () => bytes.future);
      await open(tester, source: phase == 'confirmation' ? 'original' : '');
      await import(tester);
      expect(
        tester.widget<OutlinedButton>(field('import-source')).onPressed,
        isNull,
      );
      if (phase == 'confirmation') {
        bytes.complete(Uint8List.fromList(utf8.encode('imported')));
        await tester.pumpAndSettle();
        expect(find.byType(AlertDialog), findsOneWidget);
      }
      // Simulate a source edit even while a native/modal picker has focus.
      controller(tester, 'source-text').text = 'new edit';
      if (phase == 'picker') {
        // A later undo must not make an outstanding import safe again.
        controller(tester, 'source-text').text = '';
        picked.complete(textFile('sample.txt', 'imported'));
      } else if (phase == 'read') {
        bytes.complete(Uint8List.fromList(utf8.encode('imported')));
      } else {
        await tester.tap(find.text('Replace'));
      }
      await tester.pumpAndSettle();
      expect(
        controller(tester, 'source-text').text,
        phase == 'picker' ? '' : 'new edit',
      );
      expect(
        find.textContaining('Source text changed during import.'),
        findsOneWidget,
      );
      expect(
        find.text(
          'Workspace changed during restore. Your edits were kept; choose Restore workspace again to retry.',
        ),
        findsNothing,
      );
    });
  }

  importTest(
    'same-text replacement resets JSON edits and flags existing translations',
    (tester) async {
      const source = '{"id":1,"name":"one"}';
      await open(tester, source: source);
      await tester.enterText(field('translation-text-0'), 'Manual');
      await tester.pumpAndSettle();
      expect(field('mark-reviewed-0'), findsNothing);

      const jsonField = ValueKey<String>('structured-json-field-0');
      final panel = find.byKey(const ValueKey('structured-json-panel'));
      await tester.ensureVisible(panel);
      await tester.tap(panel);
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byKey(jsonField));
      await tester.enterText(find.byKey(jsonField), 'un');
      expect(controller(tester, 'structured-json-field-0').text, 'un');

      picker.pick = () async => textFile('second.txt', source);
      await import(tester);
      await tester.tap(find.text('Replace'));
      await tester.pumpAndSettle();

      expect(controller(tester, 'source-text').text, source);
      expect(controller(tester, 'structured-json-field-0').text, isEmpty);
      expect(field('mark-reviewed-0'), findsOneWidget);

      final apply = find.byKey(const ValueKey('structured-json-apply'));
      await tester.ensureVisible(apply);
      await tester.tap(apply);
      await tester.pumpAndSettle();
      expect(controller(tester, 'source-text').text, source);
    },
  );

  importTest('table editor opens on request and applies cell translations', (
    tester,
  ) async {
    const source = 'name,note\nA,"hello, world"\n';
    await open(tester, source: source);

    final toggle = find.byKey(const ValueKey('structured-csv-toggle'));
    await tester.ensureVisible(toggle);
    await tester.tap(toggle);
    await tester.pumpAndSettle();

    const cell = ValueKey<String>('structured-csv-field-3');
    expect(find.byKey(cell), findsOneWidget);
    await tester.ensureVisible(find.byKey(cell));
    await tester.enterText(find.byKey(cell), 'bonjour, le monde');

    final apply = find.byKey(const ValueKey('structured-csv-apply'));
    await tester.ensureVisible(apply);
    await tester.tap(apply);
    await tester.pumpAndSettle();

    expect(
      controller(tester, 'source-text').text,
      'name,note\nA,"bonjour, le monde"\n',
    );

    await tester.ensureVisible(toggle);
    await tester.tap(toggle);
    await tester.pumpAndSettle();
    expect(find.byKey(cell), findsNothing);
  });

  importTest('XML editor opens on request and applies value translations', (
    tester,
  ) async {
    const source = '<r><v>hello</v><v k="a &amp; b">x &lt; y</v></r>';
    await open(tester, source: source);

    final toggle = find.byKey(const ValueKey('structured-xml-toggle'));
    await tester.ensureVisible(toggle);
    await tester.tap(toggle);
    await tester.pumpAndSettle();

    const value = ValueKey<String>('structured-xml-field-2');
    expect(find.byKey(value), findsOneWidget);
    await tester.ensureVisible(find.byKey(value));
    await tester.enterText(find.byKey(value), 'A & B <tag>');

    final apply = find.byKey(const ValueKey('structured-xml-apply'));
    await tester.ensureVisible(apply);
    await tester.tap(apply);
    await tester.pumpAndSettle();

    expect(
      controller(tester, 'source-text').text,
      '<r><v>hello</v><v k="a &amp; b">A &amp; B &lt;tag&gt;</v></r>',
    );

    await tester.ensureVisible(toggle);
    await tester.tap(toggle);
    await tester.pumpAndSettle();
    expect(find.byKey(value), findsNothing);
  });

  importTest('Japanese import controls and errors are localized', (
    tester,
  ) async {
    binding.platformDispatcher.localesTestValue = [const Locale('ja')];
    picker.pick = () async => textFile('unsupported.xyz', 'ignored');
    await open(tester);
    expect(find.text('テキストを読み込む'), findsOneWidget);
    await import(tester);
    expect(find.textContaining('読み込めませんでした。'), findsOneWidget);
  });

  importTest('import is absent on Linux', (tester) async {
    await open(tester);
    for (final platform in [TargetPlatform.linux]) {
      debugDefaultTargetPlatformOverride = platform;
      await tester.pumpWidget(KotohaApp(key: ValueKey(platform)));
      await tester.pumpAndSettle();
      expect(field('import-source'), findsNothing);
    }
    expect(picker.calls, 0);
  });

  test('the import failure notice names every accepted extension', () {
    for (final strings in <AppLocalizations>[
      AppLocalizationsEn(),
      AppLocalizationsJa(),
    ]) {
      for (final extension in sourceImportExtensions) {
        expect(
          strings.importFailureNotice,
          matches(RegExp('\\.${RegExp.escape(extension)}(?![A-Za-z0-9_])')),
          reason: '${strings.localeName} omits .$extension',
        );
      }
    }
  });
}
