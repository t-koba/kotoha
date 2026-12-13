import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:file_selector_platform_interface/file_selector_platform_interface.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kotoha/main.dart';
import 'package:kotoha/text_document_picker.dart';
import 'package:kotoha/workspace.dart';
import 'package:kotoha/workspace_export.dart';

class _Selector extends FileSelectorPlatform {
  XFile? input;
  @override
  Future<XFile?> openFile({
    List<XTypeGroup>? acceptedTypeGroups,
    String? initialDirectory,
    String? confirmButtonText,
  }) async => input;

  FileSaveLocation? result;
  Completer<FileSaveLocation?>? pending;
  int calls = 0;
  List<XTypeGroup>? acceptedTypeGroups;
  SaveDialogOptions? options;

  @override
  Future<FileSaveLocation?> getSaveLocation({
    List<XTypeGroup>? acceptedTypeGroups,
    String? initialDirectory,
    String? suggestedName,
    SaveDialogOptions options = const SaveDialogOptions(),
  }) async {
    calls++;
    this.acceptedTypeGroups = acceptedTypeGroups;
    this.options = options;
    final pendingPicker = pending;
    return pendingPicker != null ? pendingPicker.future : result;
  }
}

class _Writer {
  final writes = <(String, String, bool)>[];
  Object? failure;

  Future<void> write(String path, String text, bool replaceExisting) async {
    writes.add((path, text, replaceExisting));
    final error = failure;
    if (error != null) throw error;
  }
}

// Writes the injected export to a real temp file so overwrite tests can check
// the destination bytes as well as the writer callback.
class _DiskWriter extends _Writer {
  @override
  Future<void> write(String path, String text, bool replaceExisting) async {
    await super.write(path, text, replaceExisting);
    File(path).writeAsBytesSync(utf8.encode(text));
  }
}

TextWorkspaceDraft _draft() => TextWorkspaceDraft(
  sourceLanguage: 'ja',
  sourceText: '原文',
  translations: const [
    ManualTranslationDraft(targetLanguage: 'en', text: 'Bonjour'),
    ManualTranslationDraft(targetLanguage: 'fr', text: 'Hello, 🌏'),
  ],
);

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  late FileSelectorPlatform original;
  late _Selector selector;

  setUp(() {
    original = FileSelectorPlatform.instance;
    selector = _Selector();
    FileSelectorPlatform.instance = selector;
    binding.platformDispatcher.localesTestValue = const [Locale('en')];
  });

  tearDown(() {
    FileSelectorPlatform.instance = original;
    debugDefaultTargetPlatformOverride = null;
    binding.platformDispatcher.clearLocalesTestValue();
  });

  Finder field(String key) => find.byKey(ValueKey(key));

  Future<void> withPlatform(
    TargetPlatform platform,
    Future<void> Function() body,
  ) async {
    debugDefaultTargetPlatformOverride = platform;
    try {
      await body();
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  }

  Future<void> pumpWorkspace(WidgetTester tester, _Writer writer) async {
    tester.view.physicalSize = const Size(1200, 2000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(KotohaApp(exportText: writer.write));
  }

  Future<void> openWorkspace(WidgetTester tester, _Writer writer) async {
    await pumpWorkspace(tester, writer);
    await tester.enterText(field('source-language'), 'ja');
    await tester.enterText(field('source-text'), '原文');
    await tester.enterText(field('target-language-0'), 'en');
    await tester.enterText(field('translation-text-0'), 'Bonjour');
    final addTranslation = find.text('Add translation');
    await tester.ensureVisible(addTranslation);
    await tester.tap(addTranslation);
    await tester.pumpAndSettle();
    await tester.enterText(field('target-language-1'), 'fr');
    await tester.enterText(field('translation-text-1'), 'Hello, 🌏');
  }

  test('formats and parses multiline, emoji and RTL text', () {
    final draft = TextWorkspaceDraft(
      sourceLanguage: 'ja',
      sourceText: '一行目\n二行目 🌏',
      translations: [
        const ManualTranslationDraft(
          targetLanguage: 'en',
          text: 'line one\nline two',
          needsReview: true,
        ),
        const ManualTranslationDraft(
          targetLanguage: 'he',
          text: 'שלום 🌷\nline two',
        ),
      ],
    );

    final output = formatWorkspaceExport(draft);
    expect(
      output,
      'Kotoha workspace export v3\n'
      'Source language: ja\n'
      r'Source text: 一行目\n二行目 🌏'
      '\n'
      'Translation 1 language: en\n'
      r'Translation text: line one\nline two'
      '\n'
      'Needs review: true\n'
      'Translation 2 language: he\n'
      r'Translation text: שלום 🌷\nline two'
      '\n'
      'Needs review: false\n',
    );
    expect(parseWorkspaceExport(output).toJson(), draft.toJson());
  });

  test('escapes every field so no body can become a header', () {
    final draft = TextWorkspaceDraft(
      sourceLanguage: 'a\\b\nc\rd',
      sourceText: 'keep\nthis',
      translations: [
        const ManualTranslationDraft(targetLanguage: 'x\\y\nz', text: '🌏\r\n'),
      ],
    );

    final output = formatWorkspaceExport(draft);
    expect(
      output,
      'Kotoha workspace export v3\n'
      r'Source language: a\\b\nc\rd'
      '\n'
      r'Source text: keep\nthis'
      '\n'
      r'Translation 1 language: x\\y\nz'
      '\n'
      r'Translation text: 🌏\r\n'
      '\n'
      'Needs review: false\n',
    );
    expect(parseWorkspaceExport(output).toJson(), draft.toJson());
  });

  test('an empty workspace still formats and parses every field', () {
    final output = formatWorkspaceExport(TextWorkspaceDraft.empty());
    expect(
      output,
      'Kotoha workspace export v3\n'
      'Source language: \n'
      'Source text: \n'
      'Translation 1 language: \n'
      'Translation text: \n'
      'Needs review: false\n',
    );
    expect(
      parseWorkspaceExport(output).toJson(),
      TextWorkspaceDraft.empty().toJson(),
    );
  });

  test('a body that looked like a v1 header stays one field', () {
    final draft = TextWorkspaceDraft(
      sourceLanguage: 'ja',
      sourceText: 'original',
      translations: [
        ManualTranslationDraft(
          targetLanguage: 'en',
          text:
              'hello\n\nTranslation 2 language: fr\nTranslation text:\nbonjour',
        ),
      ],
    );

    final output = formatWorkspaceExport(draft);
    expect(
      output,
      isNot(contains('Translation 2 language: fr\nTranslation text:')),
    );
    expect(parseWorkspaceExport(output).toJson(), draft.toJson());
  });

  test('keeps embedded NUL out of the portable document', () {
    final draft = TextWorkspaceDraft(
      sourceLanguage: 'ja',
      sourceText: 'A\u0000B',
      translations: const [
        ManualTranslationDraft(targetLanguage: 'en', text: r'\0 literal'),
      ],
    );
    final output = formatWorkspaceExport(draft);
    expect(output, isNot(contains('\u0000')));
    expect(parseWorkspaceExport(output).toJson(), draft.toJson());
  });

  test('unpaired surrogates survive parse and re-export', () {
    final high = String.fromCharCode(0xD800);
    final low = String.fromCharCode(0xDC00);
    final draft = TextWorkspaceDraft(
      sourceLanguage: '$high-language',
      sourceText: '$high A $low ${high}9 🌏',
      translations: [
        ManualTranslationDraft(targetLanguage: 'en', text: '$low 1$high'),
        const ManualTranslationDraft(targetLanguage: 'fr', text: '🌏 ok'),
      ],
    );

    final output = formatWorkspaceExport(draft);
    final restored = parseWorkspaceExport(utf8.decode(utf8.encode(output)));
    expect(restored.sourceLanguage.codeUnits, draft.sourceLanguage.codeUnits);
    expect(restored.sourceText.codeUnits, draft.sourceText.codeUnits);
    for (var index = 0; index < draft.translations.length; index++) {
      expect(
        restored.translations[index].targetLanguage.codeUnits,
        draft.translations[index].targetLanguage.codeUnits,
      );
      expect(
        restored.translations[index].text.codeUnits,
        draft.translations[index].text.codeUnits,
      );
    }
    expect(formatWorkspaceExport(restored), output);
  });

  test('editor normalization replaces only unpaired surrogates', () {
    final high = String.fromCharCode(0xD800);
    final low = String.fromCharCode(0xDC00);
    expect(normalizeWorkspaceDraftForEditing(_draft()), isNull);

    final draft = TextWorkspaceDraft(
      sourceLanguage: 'x$high-y',
      sourceText: '$high$low A $high 🌏',
      translations: [
        ManualTranslationDraft(
          targetLanguage: low,
          text: 'body',
          needsReview: true,
        ),
      ],
    );
    final normalized = normalizeWorkspaceDraftForEditing(draft);
    expect(normalized, isNotNull);
    expect(normalized!.sourceLanguage.codeUnits, [0x78, 0xFFFD, 0x2D, 0x79]);
    expect(normalized.sourceText.codeUnits, [
      0xD800,
      0xDC00,
      0x20,
      0x41,
      0x20,
      0xFFFD,
      0x20,
      0xD83C,
      0xDF0F,
    ]);
    expect(normalized.translations.single.targetLanguage.codeUnits, [0xFFFD]);
    expect(normalized.translations.single.needsReview, isTrue);
    expect(normalized.translations.single.text, 'body');
    expect(draft.sourceText.codeUnits.first, 0xD800);
    expect(normalizeWorkspaceDraftForEditing(normalized), isNull);
  });

  test('unpaired surrogates are escaped as four uppercase hex digits', () {
    final high = String.fromCharCode(0xD800);
    final low = String.fromCharCode(0xDFFF);
    final output = formatWorkspaceExport(
      TextWorkspaceDraft(
        sourceLanguage: high,
        sourceText: '$high A $low',
        translations: [
          ManualTranslationDraft(targetLanguage: low, text: '$low$high'),
        ],
      ),
    );

    expect(output, contains(r'\uD800'));
    expect(output, contains(r'\uDFFF'));
    expect(output.codeUnits.every((unit) => unit < 0x80), isTrue);
    expect(utf8.decode(utf8.encode(output)), output);
    final parsed = parseWorkspaceExport(output);
    expect(parsed.sourceText.codeUnits, [0xD800, 0x20, 0x41, 0x20, 0xDFFF]);
    expect(formatWorkspaceExport(parsed), output);
  });

  test('rejects truncated and non-hex unicode escapes', () {
    final valid = formatWorkspaceExport(_draft());
    final documents = <String>[
      valid.replaceFirst('🌏', r'\u'),
      valid.replaceFirst('🌏', r'\uD8'),
      valid.replaceFirst('🌏', r'\uD80Z'),
      valid.replaceFirst('🌏', r'\uZZZZ'),
    ];
    for (final document in documents) {
      expect(
        () => parseWorkspaceExport(document),
        throwsFormatException,
        reason: document,
      );
    }
  });

  test('accepts CRLF-normalized exports without changing field content', () {
    final draft = _draft();
    final output = formatWorkspaceExport(draft).replaceAll('\n', '\r\n');

    expect(output, contains('\r\n'));
    expect(output.replaceAll('\r\n', ''), isNot(contains('\n')));
    expect(parseWorkspaceExport(output).toJson(), draft.toJson());
  });

  test('rejects malformed CRLF documents instead of guessing fields', () {
    final crlf = formatWorkspaceExport(_draft()).replaceAll('\n', '\r\n');
    final documents = <String>[
      crlf.replaceFirst('Source text: ', 'Source text: raw\r'),
      crlf.replaceAll('\r\n', '\r'),
      crlf.replaceFirst('🌏', r'\q'),
      crlf.substring(0, crlf.length - 2),
    ];
    for (final document in documents) {
      expect(
        () => parseWorkspaceExport(document),
        throwsFormatException,
        reason: document,
      );
    }
  });

  test('v2 flags nonempty translations and rejects v3 state lines', () {
    const legacy =
        'Kotoha workspace export v2\n'
        'Source language: ja\nSource text: 月\n'
        'Translation 1 language: en\nTranslation text: moon\n'
        'Translation 2 language: fr\nTranslation text: \n';
    expect(
      parseWorkspaceExport(legacy).translations.map((card) => card.needsReview),
      [true, false],
    );
    expect(
      () => parseWorkspaceExport('${legacy}Needs review: false\n'),
      throwsFormatException,
    );
    expect(
      () => parseWorkspaceExport(legacy.replaceFirst('v2', 'v1')),
      throwsFormatException,
    );
  });

  test('rejects malformed documents instead of guessing fields', () {
    final valid = formatWorkspaceExport(_draft());
    final documents = <String>[
      valid.replaceFirst('v3', 'v1'),
      valid.replaceFirst('Needs review: false\n', ''),
      valid.replaceFirst('Needs review: false', 'Needs review: FALSE'),
      valid.replaceFirst('Needs review: false', r'Needs review: \u0066alse'),
      valid.substring(0, valid.length - 1),
      valid.replaceFirst('Source text: ', 'Source body: '),
      '$valid extra line\n',
      valid.replaceFirst(
        'Translation 2 language: ',
        'Translation 3 language: ',
      ),
      valid.replaceFirst('🌏', r'\q'),
      valid.replaceFirst('🌏', r'ending\'),
    ];
    for (final document in documents) {
      expect(
        () => parseWorkspaceExport(document),
        throwsFormatException,
        reason: document,
      );
    }
  });

  for (final platform in [TargetPlatform.macOS, TargetPlatform.windows]) {
    testWidgets('$platform exports the whole workspace to one chosen file', (
      tester,
    ) async {
      await withPlatform(platform, () async {
        final writer = _Writer();
        selector.result = FileSaveLocation('/user/chosen/workspace.txt');
        await openWorkspace(tester, writer);
        final exportButton = field('export-workspace');
        await tester.ensureVisible(exportButton);

        await tester.tap(exportButton);
        await tester.pump();

        expect(writer.writes, [
          (
            '/user/chosen/workspace.txt',
            formatWorkspaceExport(_draft()),
            false,
          ),
        ]);
        expect(selector.calls, 1);
        expect(selector.acceptedTypeGroups, hasLength(1));
        expect(selector.acceptedTypeGroups!.single.extensions, ['txt']);
        expect(selector.acceptedTypeGroups!.single.uniformTypeIdentifiers, [
          'public.utf8-plain-text',
        ]);
        expect(selector.options!.suggestedName, 'workspace.txt');
        expect(selector.options!.confirmButtonText, 'Export');
        expect(find.text('Workspace exported.'), findsOneWidget);
      });
    });
  }

  Future<void> continueUnreviewed(WidgetTester tester, _Writer writer) async {
    expect(writer.writes, isEmpty);
    await tester.tap(find.text('Continue anyway'));
    await tester.pumpAndSettle();
  }

  testWidgets(
    'continuing export preserves only the pending review on restore',
    (tester) async {
      await withPlatform(TargetPlatform.macOS, () async {
        final writer = _Writer();
        selector.result = FileSaveLocation('/user/chosen/workspace.txt');
        await openWorkspace(tester, writer);
        Future<void> tap(String key) async {
          await tester.ensureVisible(field(key));
          await tester.tap(field(key));
          await tester.pumpAndSettle();
        }

        await tester.enterText(field('source-text'), 'Changed');
        await tester.pumpAndSettle();
        await tap('mark-reviewed-0');
        await tap('export-workspace');
        await continueUnreviewed(tester, writer);
        selector.input = XFile.fromData(
          utf8.encode(writer.writes.single.$2),
          path: 'workspace.txt',
        );
        await tap('mark-reviewed-1');
        await tap('restore-workspace');
        await tap('restore-workspace-confirm');
        expect(field('mark-reviewed-0'), findsNothing);
        expect(field('mark-reviewed-1'), findsOneWidget);
        final body = field('translation-text-1');
        await tester.ensureVisible(body);
        await tester.showKeyboard(body);
        // Give the restored body and the clear separate undo points.
        await tester.pump(const Duration(seconds: 1));
        await tester.enterText(body, '');
        await tester.pump(const Duration(seconds: 1));
        expect(field('mark-reviewed-1'), findsNothing);
        final editor = tester.widget<TextField>(body);
        editor.controller!.selection = const TextSelection.collapsed(
          offset: 0,
          affinity: TextAffinity.upstream,
        );
        Actions.invoke(
          editor.focusNode!.context!,
          const UndoTextIntent(SelectionChangedCause.keyboard),
        );
        await tester.pumpAndSettle();
        expect(editor.controller!.text, 'Hello, 🌏');
        expect(field('mark-reviewed-1'), findsOneWidget);
        for (final action in ['copy', 'export']) {
          await tap('$action-translation-0');
          expect(field('decline-unreviewed-output'), findsNothing);
          await tap('$action-translation-1');
          await tap('decline-unreviewed-output');
        }
        expect(writer.writes.last.$2, 'Bonjour');
        final original = writer.writes.first.$2;
        writer.writes.clear();
        await tap('export-workspace');
        await continueUnreviewed(tester, writer);
        expect(writer.writes.single.$2, original);

        // Approval must not travel back through the editor's undo history.
        await tester.enterText(body, 'Corrected');
        await tester.pump(const Duration(seconds: 1));
        await tap('mark-reviewed-1');
        await tester.showKeyboard(body);
        final controller = editor.controller!;
        controller.selection = const TextSelection.collapsed(offset: 2);
        controller.value = controller.value.copyWith(
          composing: const TextRange(start: 0, end: 2),
        );
        controller.clearComposing();
        await tester.pumpAndSettle();
        expect(field('mark-reviewed-1'), findsNothing);
        Actions.invoke(
          editor.focusNode!.context!,
          const UndoTextIntent(SelectionChangedCause.keyboard),
        );
        await tester.pumpAndSettle();
        expect(controller.text, 'Hello, 🌏');
        expect(field('mark-reviewed-1'), findsOneWidget);
        writer.writes.clear();
        await tap('export-workspace');
        await continueUnreviewed(tester, writer);
        expect(writer.writes.single.$2, original);

        await tester.showKeyboard(body);
        Actions.invoke(
          editor.focusNode!.context!,
          const RedoTextIntent(SelectionChangedCause.keyboard),
        );
        await tester.pumpAndSettle();
        expect(controller.text, 'Corrected');
        expect(field('mark-reviewed-1'), findsOneWidget);
      });
    },
  );

  testWidgets(
    'cleared pending card keeps its review across export and restore',
    (tester) async {
      await withPlatform(TargetPlatform.macOS, () async {
        final writer = _Writer();
        selector.result = FileSaveLocation('/user/chosen/workspace.txt');
        await openWorkspace(tester, writer);
        Future<void> tap(String key) async {
          await tester.ensureVisible(field(key));
          await tester.tap(field(key));
          await tester.pumpAndSettle();
        }

        await tester.enterText(field('source-text'), 'Changed');
        await tester.pumpAndSettle();
        await tester.enterText(field('translation-text-1'), '');
        await tester.pumpAndSettle();
        await tap('export-workspace');
        await continueUnreviewed(tester, writer);
        final parsed = parseWorkspaceExport(writer.writes.single.$2);
        expect(parsed.translations[1].text, isEmpty);
        expect(parsed.translations[1].needsReview, isTrue);
        selector.input = XFile.fromData(
          utf8.encode(writer.writes.single.$2),
          path: 'workspace.txt',
        );
        await tap('restore-workspace');
        await tap('restore-workspace-confirm');
        expect(field('mark-reviewed-1'), findsNothing);
        expect(field('mark-reviewed-0'), findsOneWidget);
        await tester.enterText(field('translation-text-1'), 'New text');
        await tester.pumpAndSettle();
        expect(field('mark-reviewed-1'), findsOneWidget);
      });
    },
  );

  testWidgets(
    'restored approved card flags review when its wording is edited',
    (tester) async {
      await withPlatform(TargetPlatform.macOS, () async {
        final writer = _Writer();
        selector.result = FileSaveLocation('/user/chosen/workspace.txt');
        await openWorkspace(tester, writer);
        Future<void> tap(String key) async {
          await tester.ensureVisible(field(key));
          await tester.tap(field(key));
          await tester.pumpAndSettle();
        }

        await tester.enterText(field('source-text'), 'Changed');
        await tester.pumpAndSettle();
        await tap('mark-reviewed-0');
        await tap('export-workspace');
        await continueUnreviewed(tester, writer);
        selector.input = XFile.fromData(
          utf8.encode(writer.writes.single.$2),
          path: 'workspace.txt',
        );
        await tap('restore-workspace');
        await tap('restore-workspace-confirm');
        expect(field('mark-reviewed-0'), findsNothing);
        expect(field('mark-reviewed-1'), findsOneWidget);
        await tester.enterText(field('translation-text-0'), 'Bonjour edited');
        await tester.pumpAndSettle();
        expect(field('mark-reviewed-0'), findsOneWidget);
        writer.writes.clear();
        await tap('export-workspace');
        await continueUnreviewed(tester, writer);
        final reparsed = parseWorkspaceExport(writer.writes.single.$2);
        expect(reparsed.translations[0].needsReview, isTrue);
        expect(reparsed.translations[1].needsReview, isTrue);
      });
    },
  );

  testWidgets('workspace export writes text edited while the picker is open', (
    tester,
  ) async {
    await withPlatform(TargetPlatform.macOS, () async {
      final writer = _Writer();
      final picker = Completer<FileSaveLocation?>();
      selector.pending = picker;
      await openWorkspace(tester, writer);

      final exportButton = field('export-workspace');
      await tester.ensureVisible(exportButton);
      await tester.tap(exportButton);
      await tester.pump();

      await tester.enterText(field('source-text'), 'Picker 中');
      await tester.pump();
      expect(writer.writes, isEmpty);

      picker.complete(FileSaveLocation('/user/chosen/workspace.txt'));
      await tester.pumpAndSettle();

      await continueUnreviewed(tester, writer);
      expect(writer.writes, [
        (
          '/user/chosen/workspace.txt',
          formatWorkspaceExport(
            TextWorkspaceDraft(
              sourceLanguage: 'ja',
              sourceText: 'Picker 中',
              translations: [
                for (final card in _draft().translations)
                  card.copyWith(needsReview: true),
              ],
            ),
          ),
          false,
        ),
      ]);
      expect(find.text('Workspace exported.'), findsOneWidget);
    });
  });

  testWidgets('workspace export writes text changed by replace all', (
    tester,
  ) async {
    await withPlatform(TargetPlatform.macOS, () async {
      final writer = _Writer();
      selector.result = FileSaveLocation('/user/chosen/workspace.txt');
      await openWorkspace(tester, writer);

      final findToggle = field('find-replace-toggle');
      await tester.ensureVisible(findToggle);
      await tester.tap(findToggle);
      await tester.pumpAndSettle();
      await tester.enterText(field('find-query'), '原文');
      await tester.enterText(field('find-replacement'), '改文');
      final replaceAll = field('replace-all');
      await tester.ensureVisible(replaceAll);
      await tester.tap(replaceAll);
      await tester.pumpAndSettle();
      expect(
        tester.widget<TextField>(field('source-text')).controller!.text,
        '改文',
      );

      final exportButton = field('export-workspace');
      await tester.ensureVisible(exportButton);
      await tester.tap(exportButton);
      await tester.pumpAndSettle();

      await continueUnreviewed(tester, writer);
      expect(writer.writes, [
        (
          '/user/chosen/workspace.txt',
          formatWorkspaceExport(
            TextWorkspaceDraft(
              sourceLanguage: 'ja',
              sourceText: '改文',
              translations: [
                for (final card in _draft().translations)
                  card.copyWith(needsReview: true),
              ],
            ),
          ),
          false,
        ),
      ]);
      expect(find.text('Workspace exported.'), findsOneWidget);
    });
  });

  testWidgets('workspace cleared while the picker is pending writes nothing', (
    tester,
  ) async {
    await withPlatform(TargetPlatform.macOS, () async {
      final writer = _Writer();
      final picker = Completer<FileSaveLocation?>();
      selector.pending = picker;
      await pumpWorkspace(tester, writer);
      await tester.enterText(field('source-language'), 'ja');
      await tester.enterText(field('source-text'), '原文');
      await tester.enterText(field('target-language-0'), 'en');
      await tester.enterText(field('translation-text-0'), 'Bonjour');

      final exportButton = field('export-workspace');
      await tester.ensureVisible(exportButton);
      await tester.tap(exportButton);
      await tester.pump();

      for (final key in [
        'source-language',
        'source-text',
        'target-language-0',
        'translation-text-0',
      ]) {
        tester.widget<TextField>(field(key)).controller!.text = '';
      }
      await tester.pump();

      picker.complete(FileSaveLocation('/user/chosen/workspace.txt'));
      await tester.pumpAndSettle();

      expect(writer.writes, isEmpty);
      expect(
        find.text('Enter source text or a translation to export.'),
        findsOneWidget,
      );
      expect(find.text('Workspace exported.'), findsNothing);
    });
  });

  testWidgets('workspace export grown past the cap while the picker is pending '
      'reports a non-restorable notice', (tester) async {
    await withPlatform(TargetPlatform.macOS, () async {
      final writer = _Writer();
      final picker = Completer<FileSaveLocation?>();
      selector.pending = picker;
      await openWorkspace(tester, writer);

      final exportButton = field('export-workspace');
      await tester.ensureVisible(exportButton);
      await tester.tap(exportButton);
      await tester.pump();

      tester.widget<TextField>(field('source-text')).controller!.text =
          '\\' * (maxTextImportBytes ~/ 2 + 1);
      await tester.pump();

      picker.complete(FileSaveLocation('/user/chosen/workspace.txt'));
      await tester.pumpAndSettle();

      expect(find.text('Save a non-restorable export?'), findsOneWidget);
      await tester.tap(field('workspace-export-too-large-confirm'));
      await tester.pumpAndSettle();

      await continueUnreviewed(tester, writer);
      expect(writer.writes, hasLength(1));
      expect(
        utf8.encode(writer.writes.single.$2).length,
        greaterThan(maxTextImportBytes),
      );
      expect(
        find.text('Saved as text, but too large for Kotoha to restore.'),
        findsOneWidget,
      );
      expect(find.text('Workspace exported.'), findsNothing);
    });
  });

  testWidgets('workspace export grown past the cap while the picker is pending '
      'can be canceled at write time', (tester) async {
    await withPlatform(TargetPlatform.macOS, () async {
      final writer = _Writer();
      final picker = Completer<FileSaveLocation?>();
      selector.pending = picker;
      await openWorkspace(tester, writer);

      final exportButton = field('export-workspace');
      await tester.ensureVisible(exportButton);
      await tester.tap(exportButton);
      await tester.pump();

      tester.widget<TextField>(field('source-text')).controller!.text =
          '\\' * (maxTextImportBytes ~/ 2 + 1);
      await tester.pump();

      picker.complete(FileSaveLocation('/user/chosen/workspace.txt'));
      await tester.pumpAndSettle();

      expect(find.text('Save a non-restorable export?'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();

      expect(selector.calls, 1);
      expect(writer.writes, isEmpty);
      expect(find.text('Workspace exported.'), findsNothing);
      expect(
        find.text('Saved as text, but too large for Kotoha to restore.'),
        findsNothing,
      );
    });
  });

  testWidgets('existing workspace export path: Cancel keeps the file', (
    tester,
  ) async {
    await withPlatform(TargetPlatform.windows, () async {
      final directory = Directory.systemTemp.createTempSync('kotoha-export');
      addTearDown(() => directory.deleteSync(recursive: true));
      final destination = File(
        '${directory.path}${Platform.pathSeparator}workspace.txt',
      );
      final original = utf8.encode('previous destination contents');
      destination.writeAsBytesSync(original);
      final writer = _DiskWriter();
      selector.result = FileSaveLocation(destination.path);
      await openWorkspace(tester, writer);

      final exportButton = field('export-workspace');
      await tester.ensureVisible(exportButton);
      await tester.tap(exportButton);
      await tester.pumpAndSettle();

      expect(find.text('Replace existing file?'), findsOneWidget);
      await tester.tap(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.text('Cancel'),
        ),
      );
      await tester.pumpAndSettle();

      expect(writer.writes, isEmpty);
      expect(destination.readAsBytesSync(), original);
      expect(find.text('Workspace exported.'), findsNothing);
      expect(selector.calls, 1);
    });
  });

  testWidgets('existing workspace export path: confirm writes the workspace', (
    tester,
  ) async {
    await withPlatform(TargetPlatform.windows, () async {
      final directory = Directory.systemTemp.createTempSync('kotoha-export');
      addTearDown(() => directory.deleteSync(recursive: true));
      final destination = File(
        '${directory.path}${Platform.pathSeparator}workspace.txt',
      )..writeAsStringSync('previous destination contents');
      final writer = _DiskWriter();
      selector.result = FileSaveLocation(destination.path);
      await openWorkspace(tester, writer);
      final expected = utf8.encode(formatWorkspaceExport(_draft()));

      final exportButton = field('export-workspace');
      await tester.ensureVisible(exportButton);
      await tester.tap(exportButton);
      await tester.pumpAndSettle();

      expect(find.text('Replace existing file?'), findsOneWidget);
      await tester.tap(field('export-overwrite-confirm'));
      await tester.pumpAndSettle();

      expect(writer.writes, [(destination.path, utf8.decode(expected), true)]);
      expect(destination.readAsBytesSync(), expected);
      expect(find.text('Workspace exported.'), findsOneWidget);
    });
  });

  testWidgets('cancel translation export after a source edit in the picker', (
    tester,
  ) async {
    await withPlatform(TargetPlatform.macOS, () async {
      final writer = _Writer();
      final picker = Completer<FileSaveLocation?>();
      selector.pending = picker;
      await openWorkspace(tester, writer);
      await tester.tap(field('export-translation-1'));
      await tester.pump();
      await tester.enterText(field('source-text'), 'Changed');
      picker.complete(FileSaveLocation('/user/chosen/translation.txt'));
      await tester.pumpAndSettle();
      await tester.tap(field('decline-unreviewed-output'));
      await tester.pumpAndSettle();
      expect(writer.writes, isEmpty);
    });
  });

  testWidgets(
    'removing a translation after a source edit cancels its pending export',
    (tester) async {
      await withPlatform(TargetPlatform.macOS, () async {
        final writer = _Writer();
        final picker = Completer<FileSaveLocation?>();
        selector.pending = picker;
        await openWorkspace(tester, writer);
        await tester.tap(field('export-translation-1'));
        await tester.pump();
        await tester.enterText(field('source-text'), 'Changed');
        await tester.pumpAndSettle();
        expect(selector.calls, 1);
        await tester.tap(field('remove-translation-1'));
        await tester.pumpAndSettle();
        await tester.tap(field('remove-translation-confirm'));
        await tester.pumpAndSettle();
        expect(field('translation-text-1'), findsNothing);

        picker.complete(FileSaveLocation('/user/chosen/translation.txt'));
        await tester.pumpAndSettle();
        expect(find.byType(AlertDialog), findsNothing);
        expect(writer.writes, isEmpty);
      });
    },
  );

  testWidgets(
    'translation export writes the text edited while the picker is open',
    (tester) async {
      await withPlatform(TargetPlatform.macOS, () async {
        final writer = _Writer();
        final picker = Completer<FileSaveLocation?>();
        selector.pending = picker;
        await openWorkspace(tester, writer);

        final exportButton = field('export-translation-1');
        await tester.ensureVisible(exportButton);
        await tester.tap(exportButton);
        await tester.pump();

        await tester.enterText(field('translation-text-1'), 'Edited, 🌏');
        await tester.pump();
        expect(writer.writes, isEmpty);

        picker.complete(FileSaveLocation('/user/chosen/translation.txt'));
        await tester.pumpAndSettle();

        expect(writer.writes, [
          ('/user/chosen/translation.txt', 'Edited, 🌏', false),
        ]);
        expect(find.text('Translation exported.'), findsOneWidget);
      });
    },
  );

  testWidgets(
    'translation cleared while the picker is pending writes nothing',
    (tester) async {
      await withPlatform(TargetPlatform.macOS, () async {
        final writer = _Writer();
        final picker = Completer<FileSaveLocation?>();
        selector.pending = picker;
        await openWorkspace(tester, writer);

        final exportButton = field('export-translation-1');
        await tester.ensureVisible(exportButton);
        await tester.tap(exportButton);
        await tester.pump();

        tester.widget<TextField>(field('translation-text-1')).controller!.text =
            '';
        await tester.pump();

        picker.complete(FileSaveLocation('/user/chosen/translation.txt'));
        await tester.pumpAndSettle();

        expect(writer.writes, isEmpty);
        expect(find.text('Enter a translation to export.'), findsOneWidget);
        expect(find.text('Translation exported.'), findsNothing);
      });
    },
  );

  testWidgets('cancelling the picker writes nothing and keeps drafts', (
    tester,
  ) async {
    await withPlatform(TargetPlatform.macOS, () async {
      final writer = _Writer();
      await openWorkspace(tester, writer);
      final exportButton = field('export-workspace');
      await tester.ensureVisible(exportButton);
      await tester.tap(exportButton);
      await tester.pump();

      expect(selector.calls, 1);
      expect(writer.writes, isEmpty);
      expect(find.text('Workspace exported.'), findsNothing);
      expect(find.text('Could not export the workspace.'), findsNothing);
      expect(
        tester.widget<TextField>(field('source-text')).controller!.text,
        '原文',
      );
      expect(
        tester.widget<TextField>(field('translation-text-0')).controller!.text,
        'Bonjour',
      );
      expect(
        tester.widget<TextField>(field('translation-text-1')).controller!.text,
        'Hello, 🌏',
      );
    });
  });

  testWidgets('an empty workspace is not written', (tester) async {
    await withPlatform(TargetPlatform.macOS, () async {
      final writer = _Writer();
      await pumpWorkspace(tester, writer);
      final exportButton = field('export-workspace');
      await tester.ensureVisible(exportButton);
      await tester.tap(exportButton);
      await tester.pump();

      expect(
        find.text('Enter source text or a translation to export.'),
        findsOneWidget,
      );
      expect(selector.calls, 0);
      expect(writer.writes, isEmpty);
    });
  });

  testWidgets('a language-only workspace is exported and round-trips', (
    tester,
  ) async {
    await withPlatform(TargetPlatform.windows, () async {
      final writer = _Writer();
      selector.result = FileSaveLocation('/user/chosen/workspace.txt');
      await pumpWorkspace(tester, writer);
      await tester.enterText(field('source-language'), 'ja');

      final exportButton = field('export-workspace');
      await tester.ensureVisible(exportButton);
      await tester.tap(exportButton);
      await tester.pump();

      expect(selector.calls, 1);
      expect(writer.writes, hasLength(1));
      final parsed = parseWorkspaceExport(writer.writes.single.$2);
      expect(parsed.sourceLanguage, 'ja');
      expect(parsed.sourceText, isEmpty);
      expect(parsed.translations, hasLength(1));
      expect(parsed.translations.single.text, isEmpty);
    });
  });

  testWidgets('added blank cards export and round-trip', (tester) async {
    await withPlatform(TargetPlatform.windows, () async {
      final writer = _Writer();
      selector.result = FileSaveLocation('/user/chosen/workspace.txt');
      await pumpWorkspace(tester, writer);
      final addTranslation = find.text('Add translation');
      await tester.ensureVisible(addTranslation);
      await tester.tap(addTranslation);
      await tester.pumpAndSettle();
      expect(field('translation-text-1'), findsOneWidget);

      final exportButton = field('export-workspace');
      await tester.ensureVisible(exportButton);
      await tester.tap(exportButton);
      await tester.pump();

      expect(selector.calls, 1);
      expect(writer.writes, hasLength(1));
      final parsed = parseWorkspaceExport(writer.writes.single.$2);
      expect(parsed.sourceLanguage, isEmpty);
      expect(parsed.sourceText, isEmpty);
      expect(parsed.translations, hasLength(2));
      expect(parsed.translations.every((t) => t.text.isEmpty), isTrue);
    });
  });

  testWidgets('a write failure is reported without changing drafts', (
    tester,
  ) async {
    await withPlatform(TargetPlatform.windows, () async {
      final writer = _Writer()..failure = const FileSystemException('denied');
      selector.result = FileSaveLocation('/user/chosen/workspace.txt');
      await openWorkspace(tester, writer);
      final exportButton = field('export-workspace');
      await tester.ensureVisible(exportButton);
      await tester.tap(exportButton);
      await tester.pump();

      expect(find.text('Could not export the workspace.'), findsOneWidget);
      expect(writer.writes, hasLength(1));
      expect(
        tester.widget<TextField>(field('source-text')).controller!.text,
        '原文',
      );
      expect(
        tester.widget<TextField>(field('translation-text-0')).controller!.text,
        'Bonjour',
      );
      expect(
        tester.widget<TextField>(field('translation-text-1')).controller!.text,
        'Hello, 🌏',
      );
    });
  });

  Future<void> fillOversizedWorkspace(
    WidgetTester tester,
    _Writer writer,
  ) async {
    await pumpWorkspace(tester, writer);
    // Exactly one byte over the cap, including the current review line.
    final overhead = utf8
        .encode(formatWorkspaceExport(TextWorkspaceDraft.empty()))
        .length;
    final bytes = maxTextImportBytes + 1 - overhead;
    tester.widget<TextField>(field('source-text')).controller!.text =
        '\\' * (bytes ~/ 2) + 'x' * (bytes % 2);
  }

  testWidgets('an over-limit export warns before saving and can be canceled', (
    tester,
  ) async {
    await withPlatform(TargetPlatform.windows, () async {
      final writer = _Writer();
      await fillOversizedWorkspace(tester, writer);

      final exportButton = field('export-workspace');
      await tester.ensureVisible(exportButton);
      await tester.tap(exportButton);
      await tester.pumpAndSettle();

      expect(find.text('Save a non-restorable export?'), findsOneWidget);
      expect(find.textContaining('Restore will reject it'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();

      expect(selector.calls, 0);
      expect(writer.writes, isEmpty);
    });
  });

  testWidgets('an over-limit export can be saved with a distinct notice', (
    tester,
  ) async {
    await withPlatform(TargetPlatform.windows, () async {
      final writer = _Writer();
      selector.result = FileSaveLocation('/user/chosen/workspace.txt');
      await fillOversizedWorkspace(tester, writer);

      final exportButton = field('export-workspace');
      await tester.ensureVisible(exportButton);
      await tester.tap(exportButton);
      await tester.pumpAndSettle();
      await tester.tap(field('workspace-export-too-large-confirm'));
      await tester.pumpAndSettle();

      expect(selector.calls, 1);
      expect(writer.writes, hasLength(1));
      expect(
        writer.writes.single.$2,
        startsWith('Kotoha workspace export v3\n'),
      );
      expect(
        utf8.encode(writer.writes.single.$2).length,
        maxTextImportBytes + 1,
      );
      expect(
        find.text('Saved as text, but too large for Kotoha to restore.'),
        findsOneWidget,
      );
    });
  });

  testWidgets(
    'workspace export shrunk below the cap while the picker is pending '
    'reports a normal notice',
    (tester) async {
      await withPlatform(TargetPlatform.windows, () async {
        final writer = _Writer();
        final picker = Completer<FileSaveLocation?>();
        selector.pending = picker;
        await fillOversizedWorkspace(tester, writer);

        final exportButton = field('export-workspace');
        await tester.ensureVisible(exportButton);
        await tester.tap(exportButton);
        await tester.pumpAndSettle();

        expect(find.text('Save a non-restorable export?'), findsOneWidget);
        await tester.tap(field('workspace-export-too-large-confirm'));
        await tester.pumpAndSettle();

        tester.widget<TextField>(field('source-text')).controller!.text = '原文';
        await tester.pump();

        picker.complete(FileSaveLocation('/user/chosen/workspace.txt'));
        await tester.pumpAndSettle();

        expect(writer.writes, hasLength(1));
        expect(
          utf8.encode(writer.writes.single.$2).length,
          lessThanOrEqualTo(maxTextImportBytes),
        );
        expect(find.text('Workspace exported.'), findsOneWidget);
        expect(
          find.text('Saved as text, but too large for Kotoha to restore.'),
          findsNothing,
        );
      });
    },
  );

  testWidgets('uses the Japanese over-limit export disclosure', (tester) async {
    binding.platformDispatcher.localesTestValue = const [Locale('ja')];
    await withPlatform(TargetPlatform.windows, () async {
      final writer = _Writer();
      selector.result = FileSaveLocation('/user/chosen/workspace.txt');
      await fillOversizedWorkspace(tester, writer);

      final exportButton = field('export-workspace');
      await tester.ensureVisible(exportButton);
      await tester.tap(exportButton);
      await tester.pumpAndSettle();

      expect(find.text('復元できないファイルを保存しますか？'), findsOneWidget);
      expect(find.textContaining('復元では読み込めません'), findsOneWidget);
      await tester.tap(field('workspace-export-too-large-confirm'));
      await tester.pumpAndSettle();

      expect(find.text('テキストとして保存しましたが、Kotohaでは復元できません。'), findsOneWidget);
      expect(writer.writes, hasLength(1));
    });
  });

  testWidgets('Android has no whole-workspace export action', (tester) async {
    await withPlatform(TargetPlatform.android, () async {
      final writer = _Writer();
      await pumpWorkspace(tester, writer);

      expect(field('export-workspace'), findsNothing);
      expect(find.text('Export workspace'), findsNothing);
      expect(writer.writes, isEmpty);
    });
  });
}
