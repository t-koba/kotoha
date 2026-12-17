import 'dart:convert';

import 'package:file_selector_platform_interface/file_selector_platform_interface.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kotoha/main.dart';
import 'package:kotoha/workspace.dart';
import 'package:kotoha/workspace_export.dart';

class _Picker extends FileSelectorPlatform {
  Future<XFile?> Function() pick = () async => null;
  FileSaveLocation? saveLocation;

  @override
  Future<FileSaveLocation?> getSaveLocation({
    List<XTypeGroup>? acceptedTypeGroups,
    String? initialDirectory,
    String? suggestedName,
    SaveDialogOptions options = const SaveDialogOptions(),
  }) async => saveLocation;

  @override
  Future<XFile?> openFile({
    List<XTypeGroup>? acceptedTypeGroups,
    String? initialDirectory,
    String? confirmButtonText,
  }) => pick();
}

class _Writer {
  final writes = <(String, String, bool)>[];

  Future<void> write(String path, String text, bool replaceExisting) async {
    writes.add((path, text, replaceExisting));
  }
}

class _File extends XFile {
  _File(this.text)
    : _bytes = utf8.encode(text),
      super('/not-stored/workspace.txt');

  final String text;
  final Uint8List _bytes;

  @override
  Future<int> length() async => _bytes.length;

  @override
  Stream<Uint8List> openRead([int? start, int? end]) async* {
    yield _bytes;
  }
}

Future<void> _scrollPageTo(WidgetTester tester, Finder target) async {
  await tester.dragUntilVisible(
    target,
    find.byType(Scrollable).first,
    const Offset(0, -240),
  );
  await tester.pumpAndSettle();
}

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  late FileSelectorPlatform original;
  late _Picker picker;

  setUp(() {
    original = FileSelectorPlatform.instance;
    picker = _Picker();
    FileSelectorPlatform.instance = picker;
    binding.platformDispatcher.localesTestValue = const [Locale('en')];
  });

  tearDown(() {
    FileSelectorPlatform.instance = original;
    debugDefaultTargetPlatformOverride = null;
    binding.platformDispatcher.clearLocalesTestValue();
  });

  testWidgets('a large restore constructs only visible editors', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    final baselineEditors = debugMaterializedTranslationFieldCount;
    final writer = _Writer();
    picker.saveLocation = FileSaveLocation('/not-stored/large-workspace.txt');
    try {
      await tester.binding.setSurfaceSize(const Size(1200, 2200));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final draft = TextWorkspaceDraft(
        sourceLanguage: 'ja',
        sourceText: 'source',
        translations: [
          for (var i = 0; i < 200; i++)
            ManualTranslationDraft(
              targetLanguage: i == 199 ? 'de' : 'en',
              text: 'row $i',
            ),
        ],
      );
      picker.pick = () async => _File(formatWorkspaceExport(draft));
      await tester.pumpWidget(KotohaApp(exportText: writer.write));
      final restoreButton = find.byKey(const ValueKey('restore-workspace'));
      await tester.ensureVisible(restoreButton);
      await tester.tap(restoreButton);
      await tester.pumpAndSettle();

      await tester.binding.setSurfaceSize(const Size(1000, 800));
      await tester.pumpAndSettle();
      expect(
        debugMaterializedTranslationFieldCount - baselineEditors,
        lessThan(80),
        reason: 'restore must not materialize all 200 editors',
      );
      await tester.enterText(
        find.byKey(const ValueKey('translation-text-0')),
        'edited off-screen row',
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('target-language-0')), findsOneWidget);
      expect(find.byKey(const ValueKey('target-language-199')), findsNothing);

      await tester.drag(find.byType(ListView).first, const Offset(0, -100000));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('target-language-199')), findsOneWidget);
      expect(
        tester
            .widget<TextField>(
              find.byKey(const ValueKey('translation-text-199')),
            )
            .controller!
            .text,
        'row 199',
      );

      await tester.drag(find.byType(ListView).first, const Offset(0, 100000));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<TextField>(find.byKey(const ValueKey('translation-text-0')))
            .controller!
            .text,
        'edited off-screen row',
      );
      await tester.binding.setSurfaceSize(const Size(1000, 2200));
      await tester.pumpAndSettle();
      final exportButton = find.byKey(const ValueKey('export-workspace'));
      await tester.ensureVisible(exportButton);
      await tester.tap(exportButton);
      await tester.pump();
      if (find.text('Continue anyway').evaluate().isNotEmpty) {
        await tester.tap(find.text('Continue anyway'));
        await tester.pumpAndSettle();
      }
      final expected = TextWorkspaceDraft(
        sourceLanguage: 'ja',
        sourceText: 'source',
        translations: [
          for (var i = 0; i < 200; i++)
            ManualTranslationDraft(
              targetLanguage: i == 199 ? 'de' : 'en',
              text: i == 0 ? 'edited off-screen row' : 'row $i',
              needsReview: i == 0,
            ),
        ],
      );
      expect(writer.writes, [
        (
          '/not-stored/large-workspace.txt',
          formatWorkspaceExport(expected),
          false,
        ),
      ]);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets('Find stays lazy and edits a far target after large restore', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    final baselineEditors = debugMaterializedTranslationFieldCount;
    final baselineCardBuilds = debugTranslationCardBuildCount;
    const translationCount = 1000;
    final writer = _Writer();
    picker.saveLocation = FileSaveLocation(
      '/not-stored/find-large-workspace.txt',
    );
    try {
      await tester.binding.setSurfaceSize(const Size(1200, 2200));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final draft = TextWorkspaceDraft(
        sourceLanguage: 'ja',
        sourceText: 'source',
        translations: [
          for (var i = 0; i < translationCount; i++)
            ManualTranslationDraft(
              targetLanguage: i == translationCount - 1 ? 'de' : 'en',
              text: i == translationCount - 1 ? 'far needle' : 'row $i',
            ),
        ],
      );
      picker.pick = () async => _File(formatWorkspaceExport(draft));
      await tester.pumpWidget(KotohaApp(exportText: writer.write));
      final restoreButton = find.byKey(const ValueKey('restore-workspace'));
      await tester.ensureVisible(restoreButton);
      await tester.tap(restoreButton);
      await tester.pumpAndSettle();

      await tester.binding.setSurfaceSize(const Size(1000, 800));
      await tester.pumpAndSettle();
      expect(
        debugTranslationCardBuildCount - baselineCardBuilds,
        lessThan(80),
        reason: 'restoring 1,000 rows should build only the viewport cache',
      );
      final beforeFind =
          debugMaterializedTranslationFieldCount - baselineEditors;
      expect(beforeFind, lessThan(80));

      final findToggle = find.byKey(const ValueKey('find-replace-toggle'));
      await _scrollPageTo(tester, findToggle);
      final rowBuildsBeforeFind = debugTranslationCardBuildCount;
      await tester.tap(findToggle);
      await tester.pumpAndSettle();
      expect(
        debugTranslationCardBuildCount - rowBuildsBeforeFind,
        lessThan(80),
        reason: 'opening Find must not construct every translation card again',
      );
      expect(find.byKey(const ValueKey('find-replace-panel')), findsOneWidget);
      expect(
        debugMaterializedTranslationFieldCount - baselineEditors,
        beforeFind,
        reason:
            'opening Find must not create controllers for every restored row',
      );

      final targetSelector = find.byKey(const ValueKey('find-target'));
      await _scrollPageTo(tester, targetSelector);
      await tester.tap(targetSelector);
      await tester.pumpAndSettle();
      final farTarget = find.byKey(
        const ValueKey('find-target-translation-1000'),
      );
      await tester.scrollUntilVisible(
        farTarget,
        3000,
        scrollable: find.byType(Scrollable).last,
        maxScrolls: 20,
      );
      await tester.tap(find.text('Translation 1000'));
      await tester.pumpAndSettle();
      expect(find.text('Translation 1000'), findsOneWidget);
      expect(
        debugMaterializedTranslationFieldCount - baselineEditors,
        lessThanOrEqualTo(beforeFind + 1),
        reason: 'only the chosen off-screen editor may be materialized by Find',
      );

      final query = find.byKey(const ValueKey('find-query'));
      await _scrollPageTo(tester, query);
      final targetOptionsBeforeQuery = tester.widget<KeyedSubtree>(
        targetSelector,
      );
      await tester.enterText(query, 'needle');
      await tester.pumpAndSettle();
      expect(
        identical(
          tester.widget<KeyedSubtree>(targetSelector),
          targetOptionsBeforeQuery,
        ),
        isTrue,
        reason: 'query edits must not rebuild the 1,000-option target selector',
      );
      final replacement = find.byKey(const ValueKey('find-replacement'));
      await _scrollPageTo(tester, replacement);
      await tester.enterText(replacement, 'edited');
      final replaceAll = find.byKey(const ValueKey('replace-all'));
      await _scrollPageTo(tester, replaceAll);
      await tester.tap(replaceAll);
      await tester.pumpAndSettle();

      await tester.binding.setSurfaceSize(const Size(1000, 2200));
      await tester.pumpAndSettle();
      final exportButton = find.byKey(const ValueKey('export-workspace'));
      await tester.drag(find.byType(Scrollable).first, const Offset(0, 100000));
      await tester.pumpAndSettle();
      await tester.ensureVisible(exportButton);
      await tester.tap(exportButton);
      await tester.pump();
      if (find.text('Continue anyway').evaluate().isNotEmpty) {
        await tester.tap(find.text('Continue anyway'));
        await tester.pumpAndSettle();
      }
      final expected = TextWorkspaceDraft(
        sourceLanguage: 'ja',
        sourceText: 'source',
        translations: [
          for (var i = 0; i < translationCount; i++)
            ManualTranslationDraft(
              targetLanguage: i == translationCount - 1 ? 'de' : 'en',
              text: i == translationCount - 1 ? 'far edited' : 'row $i',
              needsReview: i == translationCount - 1,
            ),
        ],
      );
      expect(writer.writes, [
        (
          '/not-stored/find-large-workspace.txt',
          formatWorkspaceExport(expected),
          false,
        ),
      ]);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });
}
