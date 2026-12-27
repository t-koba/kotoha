import 'package:flutter/foundation.dart'
    show debugDefaultTargetPlatformOverride;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kotoha/main.dart';
import 'package:kotoha/workspace.dart';
import 'package:kotoha/workspace_export.dart';

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();

  setUp(
    () => binding.platformDispatcher.localesTestValue = const [Locale('en')],
  );
  tearDown(() {
    debugDefaultTargetPlatformOverride = null;
    binding.platformDispatcher.clearLocalesTestValue();
  });

  TextWorkspaceDraft expectedDraft() => TextWorkspaceDraft(
    sourceLanguage: 'ja',
    sourceText: '原文',
    translations: const [
      ManualTranslationDraft(targetLanguage: 'en', text: 'Bonjour'),
      ManualTranslationDraft(targetLanguage: 'fr', text: 'Hello, 🌏'),
    ],
  );

  void mockClipboard(
    WidgetTester tester,
    List<MethodCall> calls, {
    Object? failure,
  }) {
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          calls.add(call);
          if (failure != null) throw failure;
        }
        if (call.method == 'Clipboard.hasStrings') return {'value': false};
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );
  }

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

  Future<void> pumpWorkspace(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1200, 2000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(const KotohaApp());
  }

  // scrollUntilVisible stops once the lazy list has built the widget, which
  // can leave it just past the viewport edge; ensureVisible brings it fully
  // on screen so the tap actually lands.
  Future<void> tapVisible(WidgetTester tester, Finder finder) async {
    await tester.scrollUntilVisible(
      finder,
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.ensureVisible(finder);
    await tester.pumpAndSettle();
    await tester.tap(finder);
    await tester.pump();
  }

  Future<void> fillWorkspace(WidgetTester tester) async {
    await tester.enterText(find.byKey(const ValueKey('source-language')), 'ja');
    await tester.enterText(find.byKey(const ValueKey('source-text')), '原文');
    await tester.enterText(
      find.byKey(const ValueKey('target-language-0')),
      'en',
    );
    await tester.enterText(
      find.byKey(const ValueKey('translation-text-0')),
      'Bonjour',
    );
    final add = find.text('Add translation');
    // The Android backup controls lengthen the panel; the lazy list may not
    // have built the add button yet.
    await tapVisible(tester, add);
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('target-language-1')),
      'fr',
    );
    await tester.enterText(
      find.byKey(const ValueKey('translation-text-1')),
      'Hello, 🌏',
    );
  }

  Future<void> tapCopy(WidgetTester tester) =>
      tapVisible(tester, find.byKey(const ValueKey('copy-workspace')));

  testWidgets(
    'source changes flag populated translations until explicitly reviewed',
    (tester) async {
      Finder field(String key) => find.byKey(ValueKey(key));
      Future<void> tap(String key) async {
        await tester.tap(field(key));
        await tester.pumpAndSettle();
      }

      Future<void> remove(int index) async {
        await tap('remove-translation-$index');
        await tap('remove-translation-confirm');
      }

      const undo = 'undo-translation-removal';
      await pumpWorkspace(tester);
      tester.view.physicalSize = const Size(1200, 3200);
      await fillWorkspace(tester);
      final source = tester.widget<TextField>(field('source-text')).controller!;
      source.value = source.value.copyWith(
        selection: const TextSelection.collapsed(offset: 1),
        composing: const TextRange(start: 0, end: 2),
      );
      await tester.pump();
      expect(find.text('Mark reviewed'), findsNothing);
      await tester.enterText(field('source-language'), 'en');
      await tester.enterText(field('translation-text-0'), 'Edited');
      await tester.pumpAndSettle();
      expect(find.text('Translation 1 needs review'), findsOneWidget);
      expect(find.text('Mark reviewed'), findsNWidgets(2));
      await tester.tap(field('mark-reviewed-0'));
      await tester.pumpAndSettle();
      expect(field('mark-reviewed-0'), findsNothing);
      expect(field('mark-reviewed-1'), findsOneWidget);
      await tester.enterText(field('translation-text-1'), '');
      await tester.pump();
      expect(find.text('Mark reviewed'), findsNothing);
      await tester.enterText(field('translation-text-0'), '');
      await remove(0);
      await tester.enterText(field('source-text'), 'Changed while empty');
      await tap(undo);
      await tester.enterText(field('translation-text-0'), 'Edited');
      await tester.pump();
      expect(field('mark-reviewed-0'), findsOneWidget);
      await remove(1);
      await tap(undo);
      await tester.enterText(field('translation-text-1'), 'New');
      await tester.pump();
      expect(field('mark-reviewed-1'), findsOneWidget);

      await tester.tap(find.text('Add translation'));
      await tester.pumpAndSettle();
      await tester.enterText(field('target-language-2'), 'de');
      await remove(2);
      await tester.enterText(field('source-text'), 'Changed while removed');
      await tap(undo);
      await tester.enterText(field('translation-text-2'), 'First entry');
      await tester.pump();
      expect(field('mark-reviewed-2'), findsNothing);
    },
  );

  testWidgets(
    'shows limited F01 findings only for pending assessed directions',
    (tester) async {
      Finder field(String key) => find.byKey(ValueKey(key));
      await pumpWorkspace(tester);

      await tester.enterText(field('source-language'), 'en');
      await tester.enterText(field('source-text'), 'A source sentence.');
      await tester.enterText(field('target-language-0'), 'ja');
      await tester.enterText(field('translation-text-0'), '訳文');
      expect(field('f01-review-hint-0'), findsNothing);

      await tester.enterText(
        field('source-text'),
        'An edited source sentence.',
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('proper-name pattern'), findsOneWidget);
      expect(
        find.textContaining('does not establish an error'),
        findsOneWidget,
      );
      await tester.tap(field('mark-reviewed-0'));
      await tester.pumpAndSettle();
      expect(field('f01-review-hint-0'), findsNothing);

      await tester.enterText(field('source-language'), 'ja');
      await tester.enterText(field('target-language-0'), 'en');
      await tester.pumpAndSettle();
      expect(
        find.textContaining('comparison and prohibition patterns'),
        findsOneWidget,
      );

      await tester.enterText(field('source-language'), 'en');
      await tester.enterText(field('target-language-0'), 'gu');
      await tester.pumpAndSettle();
      expect(field('f01-review-hint-0'), findsNothing);
    },
  );

  testWidgets('changing only the target language invalidates review approval', (
    tester,
  ) async {
    Finder field(String key) => find.byKey(ValueKey(key));
    final calls = <MethodCall>[];
    mockClipboard(tester, calls);
    await pumpWorkspace(tester);
    tester.view.physicalSize = const Size(1200, 3200);
    await fillWorkspace(tester);
    await tester.enterText(field('source-text'), 'Changed');
    await tester.pumpAndSettle();
    expect(find.text('Mark reviewed'), findsNWidgets(2));
    await tester.tap(field('mark-reviewed-0'));
    await tester.pumpAndSettle();
    await tester.tap(field('mark-reviewed-1'));
    await tester.pumpAndSettle();
    expect(find.text('Mark reviewed'), findsNothing);
    expect(find.text('Translation 1 needs review'), findsNothing);
    expect(find.text('Translation 2 needs review'), findsNothing);

    // Approved workspace copies without confirmation and flags nothing.
    await tapCopy(tester);
    await tester.pumpAndSettle();
    expect(calls, hasLength(1));
    var exported = parseWorkspaceExport(
      calls.single.arguments!['text'] as String,
    );
    expect(exported.translations[0].needsReview, isFalse);
    expect(exported.translations[1].needsReview, isFalse);
    expect(exported.translations[1].targetLanguage, 'fr');
    calls.clear();

    // Changing only the language relabels fr -> ja and must invalidate
    // that card's approval while leaving the other card approved.
    await tester.enterText(field('target-language-1'), 'ja');
    await tester.pumpAndSettle();
    expect(find.text('Translation 2 needs review'), findsOneWidget);
    expect(field('mark-reviewed-1'), findsOneWidget);
    expect(field('mark-reviewed-0'), findsNothing);
    await tapCopy(tester);
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('decline-unreviewed-output')),
      findsOneWidget,
    );
    await tapVisible(tester, find.text('Continue anyway'));
    await tester.pumpAndSettle();
    expect(calls, hasLength(1));
    exported = parseWorkspaceExport(calls.single.arguments!['text'] as String);
    expect(exported.translations[0].needsReview, isFalse);
    expect(exported.translations[1].needsReview, isTrue);
    expect(exported.translations[1].targetLanguage, 'ja');
    calls.clear();

    // Restoring the previous label does not restore approval.
    await tester.enterText(field('target-language-1'), 'fr');
    await tester.pumpAndSettle();
    expect(find.text('Translation 2 needs review'), findsOneWidget);
    expect(field('mark-reviewed-1'), findsOneWidget);
    expect(field('mark-reviewed-0'), findsNothing);
  });

  testWidgets('clipboard confirmation applies to this output only', (
    tester,
  ) async {
    final calls = <MethodCall>[];
    mockClipboard(tester, calls);
    await pumpWorkspace(tester);
    await fillWorkspace(tester);
    await tester.enterText(
      find.byKey(const ValueKey('source-text')),
      'Changed',
    );
    await tester.pumpAndSettle();
    await tapCopy(tester);
    await tester.pumpAndSettle();
    await tapVisible(
      tester,
      find.byKey(const ValueKey('decline-unreviewed-output')),
    );
    await tester.pumpAndSettle();
    await tapVisible(tester, find.byKey(const ValueKey('copy-translation-0')));
    await tester.pumpAndSettle();
    expect(calls, isEmpty);
    await tapVisible(tester, find.text('Continue anyway'));
    await tester.pumpAndSettle();
    expect(calls.single.arguments, {'text': 'Bonjour'});
    expect(find.text('Mark reviewed'), findsNWidgets(2));
  });

  for (final platform in [TargetPlatform.macOS, TargetPlatform.android]) {
    testWidgets('$platform copies the whole workspace verbatim', (
      tester,
    ) async {
      await withPlatform(platform, () async {
        final calls = <MethodCall>[];
        mockClipboard(tester, calls);
        await pumpWorkspace(tester);
        await fillWorkspace(tester);

        expect(
          find.text(
            'Copy writes the source, all translations and the glossary to the '
            'OS clipboard, where the OS or clipboard features may access, '
            'retain, or share them; the workspace in the app stays temporary.',
          ),
          findsOneWidget,
        );
        await tapCopy(tester);

        expect(calls, hasLength(1));
        expect(calls.single.method, 'Clipboard.setData');
        expect(calls.single.arguments, {
          'text': formatWorkspaceExport(expectedDraft()),
        });
        expect(find.text('Workspace copied.'), findsOneWidget);
      });
    });
  }

  testWidgets('copy survives a NUL-terminated clipboard consumer', (
    tester,
  ) async {
    final calls = <MethodCall>[];
    mockClipboard(tester, calls);
    await pumpWorkspace(tester);
    await tester.enterText(find.byKey(const ValueKey('source-language')), 'ja');
    await tester.enterText(
      find.byKey(const ValueKey('source-text')),
      'A\u0000B',
    );
    await tester.enterText(
      find.byKey(const ValueKey('target-language-0')),
      'en',
    );
    await tester.enterText(
      find.byKey(const ValueKey('translation-text-0')),
      'bonjour',
    );
    await tapCopy(tester);

    expect(calls, hasLength(1));
    final payload = calls.single.arguments!['text'] as String;
    // Win32 CF_UNICODETEXT consumers stop at the first NUL.
    final delivered = payload.split('\u0000').first;
    expect(parseWorkspaceExport(delivered).sourceText, 'A\u0000B');
    expect(parseWorkspaceExport(delivered).translations.single.text, 'bonjour');
  });

  testWidgets('Windows refuses to copy a translation containing NUL', (
    tester,
  ) async {
    await withPlatform(TargetPlatform.windows, () async {
      final calls = <MethodCall>[];
      mockClipboard(tester, calls);
      await pumpWorkspace(tester);
      await tester.enterText(
        find.byKey(const ValueKey('translation-text-0')),
        'A\u0000B',
      );
      final copy = find.byKey(const ValueKey('copy-translation-0'));
      await tester.ensureVisible(copy);
      await tester.tap(copy);
      await tester.pump();

      expect(calls, isEmpty);
      expect(
        find.text(
          'The Windows clipboard cannot paste a NUL character. Export the translation instead.',
        ),
        findsOneWidget,
      );
      expect(find.text('Translation copied.'), findsNothing);
      expect(
        tester
            .widget<TextField>(find.byKey(const ValueKey('translation-text-0')))
            .controller!
            .text,
        'A\u0000B',
      );
    });
  });

  testWidgets('Windows copies an ordinary translation verbatim', (
    tester,
  ) async {
    await withPlatform(TargetPlatform.windows, () async {
      final calls = <MethodCall>[];
      mockClipboard(tester, calls);
      await pumpWorkspace(tester);
      await tester.enterText(
        find.byKey(const ValueKey('translation-text-0')),
        'Hello, 🌏',
      );
      final copy = find.byKey(const ValueKey('copy-translation-0'));
      await tester.ensureVisible(copy);
      await tester.tap(copy);
      await tester.pump();

      expect(calls, hasLength(1));
      expect(calls.single.method, 'Clipboard.setData');
      expect(calls.single.arguments, {'text': 'Hello, 🌏'});
      expect(find.text('Translation copied.'), findsOneWidget);
    });
  });

  testWidgets('an empty workspace is not copied', (tester) async {
    final calls = <MethodCall>[];
    mockClipboard(tester, calls);
    await pumpWorkspace(tester);

    await tapCopy(tester);

    expect(calls, isEmpty);
    expect(
      find.text('Enter source text or a translation to copy.'),
      findsOneWidget,
    );
    expect(find.text('Workspace copied.'), findsNothing);
  });

  testWidgets('a clipboard rejection is reported without changing drafts', (
    tester,
  ) async {
    final calls = <MethodCall>[];
    mockClipboard(
      tester,
      calls,
      failure: PlatformException(code: 'clipboard-unavailable'),
    );
    await pumpWorkspace(tester);
    await fillWorkspace(tester);

    await tapCopy(tester);

    expect(calls, hasLength(1));
    expect(find.text('Could not copy to the clipboard.'), findsOneWidget);
    expect(find.text('Workspace copied.'), findsNothing);
    expect(
      tester
          .widget<TextField>(find.byKey(const ValueKey('source-text')))
          .controller!
          .text,
      '原文',
    );
    expect(
      tester
          .widget<TextField>(find.byKey(const ValueKey('translation-text-1')))
          .controller!
          .text,
      'Hello, 🌏',
    );
  });
}
