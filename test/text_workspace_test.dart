import 'package:flutter/foundation.dart'
    show debugDefaultTargetPlatformOverride;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kotoha/main.dart';
import 'package:kotoha/subtitle_document.dart';

/// Taps the add-translation action and settles.
Future<void> _addTranslation(WidgetTester tester) async {
  final add = find.text('訳先を追加');
  await tester.dragUntilVisible(
    add,
    find.byType(Scrollable).first,
    const Offset(0, -400),
  );
  await tester.pumpAndSettle();
  await tester.tap(add);
  await tester.pumpAndSettle();
}

/// Sizes the test viewport and restores it after the test.
void _setViewport(WidgetTester tester, Size size) {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

Future<void> _verifyLazyKeyboardTraversal(
  WidgetTester tester, {
  required double textScale,
  required Size viewSize,
  required int translationCount,
  bool verifyPageDown = false,
}) async {
  tester.binding.platformDispatcher.localesTestValue = [const Locale('en')];
  tester.binding.platformDispatcher.textScaleFactorTestValue = textScale;
  addTearDown(tester.binding.platformDispatcher.clearLocalesTestValue);
  addTearDown(tester.binding.platformDispatcher.clearTextScaleFactorTestValue);
  tester.view.physicalSize = viewSize;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);

  try {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    await tester.pumpWidget(const KotohaApp());
    final scrollable = find.byType(Scrollable).first;
    if (verifyPageDown) {
      var focusedButton = false;
      for (var tab = 0; tab < 12 && !focusedButton; tab++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pump();
        focusedButton =
            tester.binding.focusManager.primaryFocus?.context
                ?.findAncestorWidgetOfExactType<OutlinedButton>() !=
            null;
      }
      expect(focusedButton, isTrue);
      final position = tester.state<ScrollableState>(scrollable).position;
      await tester.sendKeyEvent(LogicalKeyboardKey.pageDown);
      await tester.pumpAndSettle();
      expect(position.pixels, greaterThan(0));
      position.jumpTo(0);
      await tester.pumpAndSettle();
    }
    for (var index = 1; index < translationCount; index++) {
      final addTranslation = find.text('Add translation');
      await tester.dragUntilVisible(
        addTranslation,
        scrollable,
        const Offset(0, -800),
      );
      await tester.pumpAndSettle();
      await tester.tap(addTranslation);
      await tester.pumpAndSettle();
    }
    tester.state<ScrollableState>(scrollable).position.jumpTo(0);
    await tester.pumpAndSettle();

    final expected = <String>{
      for (var index = 0; index < translationCount; index++) ...[
        'target-language-$index',
        'translation-text-$index',
      ],
    };
    final reached = <String>{};
    var maximumMountedFields = 0;
    for (var tab = 0; tab < 240 && !reached.containsAll(expected); tab++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      final mountedFields = find.byType(TextField).evaluate().length;
      if (mountedFields > maximumMountedFields) {
        maximumMountedFields = mountedFields;
      }
      for (final key in expected) {
        final field = find.byKey(ValueKey(key));
        if (field.evaluate().isEmpty) {
          continue;
        }
        final editable = find.descendant(
          of: field,
          matching: find.byType(EditableText),
        );
        if (editable.evaluate().isNotEmpty &&
            identical(
              tester.binding.focusManager.primaryFocus,
              tester.widget<EditableText>(editable).focusNode,
            )) {
          reached.add(key);
        }
      }
    }

    expect(reached, containsAll(expected));
    // Source language and source text plus the outline search are always
    // mounted; only the translation cards should grow with translationCount.
    if (translationCount > 1) {
      expect(maximumMountedFields, lessThan(expected.length + 3));
    } else {
      expect(maximumMountedFields, lessThanOrEqualTo(5));
    }
    expect(tester.takeException(), isNull);
  } finally {
    debugDefaultTargetPlatformOverride = null;
  }
}

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  setUp(
    () => binding.platformDispatcher.localesTestValue = [const Locale('ja')],
  );
  tearDown(binding.platformDispatcher.clearLocalesTestValue);

  testWidgets('keeps the source separate while adding manual translations', (
    tester,
  ) async {
    await tester.pumpWidget(const KotohaApp());

    expect(find.textContaining('自動翻訳は行いません'), findsOneWidget);
    expect(find.textContaining('このアプリには保存されません'), findsOneWidget);

    await tester.enterText(find.byKey(const ValueKey('source-text')), 'こんにちは');
    await tester.dragUntilVisible(
      find.text('訳先を追加'),
      find.byType(Scrollable).first,
      const Offset(0, -400),
    );
    await tester.pumpAndSettle();
    await _addTranslation(tester);
    await tester.enterText(
      find.byKey(const ValueKey('translation-text-1')),
      'Hello',
    );

    expect(
      tester
          .widget<TextField>(find.byKey(const ValueKey('source-text')))
          .controller!
          .text,
      'こんにちは',
    );
    expect(
      tester
          .widget<TextField>(find.byKey(const ValueKey('translation-text-1')))
          .controller!
          .text,
      'Hello',
    );
    expect(find.byKey(const ValueKey('translation-text-0')), findsOneWidget);
  });

  testWidgets('hides draft content while inactive and restores it on resume', (
    tester,
  ) async {
    await tester.pumpWidget(const KotohaApp());
    await tester.enterText(find.byKey(const ValueKey('source-text')), 'こんにちは');
    final translationField = find.byKey(const ValueKey('translation-text-0'));
    await tester.dragUntilVisible(
      translationField,
      find.byType(Scrollable).first,
      const Offset(0, -400),
    );
    await tester.enterText(translationField, 'Hello');
    final focusedNode = tester.binding.focusManager.primaryFocus;
    expect(focusedNode, isNotNull);

    for (final state in const <AppLifecycleState>[
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.paused,
      AppLifecycleState.hidden,
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ]) {
      tester.binding.handleAppLifecycleStateChanged(state);
      await tester.pump();
      if (state == AppLifecycleState.resumed) {
        expect(
          find.text('下書きはメモリ内にのみ保持され、Kotohaが非アクティブの間は非表示です。'),
          findsNothing,
        );
        expect(
          tester
              .widget<ExcludeSemantics>(
                find.byKey(const ValueKey('workspace-semantics-shield')),
              )
              .excluding,
          isFalse,
        );
        expect(
          tester
              .widget<AbsorbPointer>(
                find.byKey(const ValueKey('workspace-input-shield')),
              )
              .absorbing,
          isFalse,
        );
      } else {
        expect(
          find.text('下書きはメモリ内にのみ保持され、Kotohaが非アクティブの間は非表示です。'),
          findsOneWidget,
        );
        expect(
          tester
              .widget<ExcludeSemantics>(
                find.byKey(const ValueKey('workspace-semantics-shield')),
              )
              .excluding,
          isTrue,
        );
        expect(
          tester
              .widget<AbsorbPointer>(
                find.byKey(const ValueKey('workspace-input-shield')),
              )
              .absorbing,
          isTrue,
        );
      }
    }

    expect(
      tester
          .widget<TextField>(find.byKey(const ValueKey('source-text')))
          .controller!
          .text,
      'こんにちは',
    );
    expect(
      tester.widget<TextField>(translationField).controller!.text,
      'Hello',
    );
    expect(tester.binding.focusManager.primaryFocus, same(focusedNode));
  });

  testWidgets('blocks hardware and IME edits while inactive', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    try {
      await tester.pumpWidget(const KotohaApp());
      for (final key in ['source-text', 'translation-text-0']) {
        final field = find.byKey(ValueKey(key));
        await tester.ensureVisible(field);
        await tester.pumpAndSettle();
        await tester.enterText(field, 'secret');
        final controller = tester.widget<TextField>(field).controller!;
        controller.selection = const TextSelection(
          baseOffset: 1,
          extentOffset: 4,
        );
        final draft = controller.value;
        final focusedNode = tester.binding.focusManager.primaryFocus;
        expect(focusedNode, isNotNull);

        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.inactive,
        );
        // Exercise both the transition before readOnly rebuilds and the cover.
        for (final covered in [false, true]) {
          if (covered) await tester.pump();
          await tester.sendKeyEvent(LogicalKeyboardKey.backspace);
          expect(controller.value, draft, reason: '$key inactive Backspace');
          await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
          expect(
            controller.value,
            draft,
            reason: '$key inactive caret movement',
          );
          tester.testTextInput.updateEditingValue(
            const TextEditingValue(
              text: 'replacement',
              selection: TextSelection.collapsed(offset: 2),
              composing: TextRange(start: 0, end: 3),
            ),
          );
          expect(controller.value, draft, reason: '$key inactive IME');
          tester.testTextInput.updateEditingValue(
            draft.copyWith(selection: const TextSelection.collapsed(offset: 0)),
          );
          expect(
            controller.value,
            draft,
            reason: '$key inactive IME selection',
          );
        }
        await tester.pump();
        expect(controller.value, draft);
        expect(tester.binding.focusManager.primaryFocus, same(focusedNode));

        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
        await tester.pump();
        expect(controller.value, draft);
        await tester.sendKeyEvent(LogicalKeyboardKey.backspace);
        await tester.pump();
        expect(
          controller.text,
          'set',
          reason: '$key resumed selection editing',
        );
        tester.testTextInput.enterText('resumed');
        await tester.pump();
        expect(controller.text, 'resumed');
        await tester.sendKeyEvent(LogicalKeyboardKey.backspace);
        await tester.pump();
        expect(controller.text, 'resume');
        expect(tester.binding.focusManager.primaryFocus, same(focusedNode));
      }

      final addTranslation = find.text('訳先を追加');
      await tester.dragUntilVisible(
        addTranslation,
        find.byType(Scrollable).first,
        const Offset(0, -400),
      );
      await tester.tap(addTranslation);
      await tester.pumpAndSettle();
      final buttonFocus = tester.binding.focusManager.primaryFocus;
      expect(buttonFocus, isNotNull);
      expect(find.byKey(const ValueKey('translation-text-1')), findsOneWidget);

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('translation-text-2')), findsNothing);
      expect(tester.binding.focusManager.primaryFocus, same(buttonFocus));
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('translation-text-2')), findsNothing);
      expect(tester.binding.focusManager.primaryFocus, same(buttonFocus));

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets('keeps the lifecycle key shield out of tab traversal', (
    tester,
  ) async {
    try {
      debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
      await tester.pumpWidget(const KotohaApp());
      final shield = tester.widget<Focus>(
        find.byKey(const ValueKey('workspace-keyboard-shield')),
      );

      expect(shield.skipTraversal, isTrue);
      expect(tester.takeException(), isNull);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  for (final (name, textScale, viewSize, translationCount, pageDown) in [
    ('2x scale', 2.0, const Size(320, 640), 5, false),
    ('4x scale', 4.0, const Size(420, 760), 5, false),
    ('a short high-scale viewport', 4.0, const Size(420, 200), 1, true),
  ]) {
    testWidgets('keeps lazy translation fields keyboard-reachable at $name', (
      tester,
    ) async {
      await _verifyLazyKeyboardTraversal(
        tester,
        textScale: textScale,
        viewSize: viewSize,
        translationCount: translationCount,
        verifyPageDown: pageDown,
      );
    });
  }

  testWidgets('pages the lazy workspace from the toolbar using only keys', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    tester.binding.platformDispatcher.localesTestValue = [const Locale('en')];
    _setViewport(tester, const Size(420, 760));
    try {
      await tester.pumpWidget(const KotohaApp());

      final position = tester
          .state<ScrollableState>(find.byType(Scrollable).first)
          .position;
      bool hasFocus(Finder finder) {
        final elements = finder.evaluate();
        final context = tester.binding.focusManager.primaryFocus?.context;
        if (elements.isEmpty || context == null) return false;
        var found = context == elements.single;
        context.visitAncestorElements((element) {
          if (element == elements.single) found = true;
          return !found;
        });
        return found;
      }

      bool focused(String key) => hasFocus(find.byKey(ValueKey(key)));

      Future<void> press(LogicalKeyboardKey key) async {
        await tester.sendKeyEvent(key);
        await tester.pumpAndSettle();
      }

      // Toolbar focus is outside the Scrollable: it must still be possible to
      // page the workspace without a pointer or stealing text-editing keys.
      await press(LogicalKeyboardKey.tab);
      expect(focused('ui-language'), isTrue);
      final toolbarFocus = tester.binding.focusManager.primaryFocus;
      await press(LogicalKeyboardKey.pageDown);
      expect(position.pixels, greaterThan(0));
      expect(tester.binding.focusManager.primaryFocus, same(toolbarFocus));
      await press(LogicalKeyboardKey.pageUp);
      expect(position.pixels, 0);

      for (var tab = 0; tab < 10 && !focused('source-text'); tab++) {
        await press(LogicalKeyboardKey.tab);
      }
      expect(focused('source-text'), isTrue);
      tester.testTextInput.enterText('first\nsecond');
      await tester.pumpAndSettle();
      final editingOffset = position.pixels;
      await press(LogicalKeyboardKey.arrowDown);
      await press(LogicalKeyboardKey.space);
      expect(focused('source-text'), isTrue);
      expect(position.pixels, editingOffset);
      expect(
        tester
            .widget<TextField>(find.byKey(const ValueKey('source-text')))
            .controller!
            .text,
        'first\nsecond',
      );

      // Reach Add translation by Tab, and activate it without pointer scrolling.
      final addTranslation = find.widgetWithText(
        OutlinedButton,
        'Add translation',
      );
      for (var tab = 0; tab < 30 && !hasFocus(addTranslation); tab++) {
        await press(LogicalKeyboardKey.tab);
      }
      expect(hasFocus(addTranslation), isTrue);
      final addFocus = tester.binding.focusManager.primaryFocus;
      for (var index = 1; index < 12; index++) {
        await press(
          index.isEven ? LogicalKeyboardKey.space : LogicalKeyboardKey.enter,
        );
      }

      // Return to the toolbar. Page back to the top so later cards leave the
      // bounded cache; then visit every field/action by paging and tabbing.
      for (var tab = 0; tab < 100 && !focused('ui-language'); tab++) {
        await press(LogicalKeyboardKey.tab);
      }
      expect(focused('ui-language'), isTrue);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await press(LogicalKeyboardKey.tab);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      expect(tester.binding.focusManager.primaryFocus, same(addFocus));
      for (var page = 0; page < 10 && position.extentAfter > 0; page++) {
        await press(LogicalKeyboardKey.pageDown);
      }
      expect(hasFocus(addTranslation), isTrue);
      expect(
        tester
            .getRect(addTranslation)
            .overlaps(tester.getRect(find.byType(Scrollable).first)),
        isTrue,
      );
      await press(LogicalKeyboardKey.tab);
      expect(focused('ui-language'), isTrue);
      for (var page = 0; page < 40 && position.pixels > 0; page++) {
        await press(LogicalKeyboardKey.pageUp);
      }
      expect(position.pixels, 0);
      expect(find.byKey(const ValueKey('translation-text-11')), findsNothing);
      final expected = <String>{
        'ui-language',
        'show-licenses',
        'source-language',
        'import-source',
        'source-text',
        for (var index = 0; index < 12; index++) ...[
          'target-language-$index',
          'copy-translation-$index',
          'export-translation-$index',
          'remove-translation-$index',
          'translation-text-$index',
        ],
      };
      final reached = <String>{};
      for (var tab = 0; tab < 100 && !reached.containsAll(expected); tab++) {
        for (final key in expected) {
          if (focused(key)) {
            expect(
              tester
                  .getRect(find.byKey(ValueKey(key)))
                  .overlaps(Offset.zero & tester.view.physicalSize),
              isTrue,
              reason: '$key must be visible when reached',
            );
            reached.add(key);
          }
        }
        await press(LogicalKeyboardKey.tab);
        if (focused('ui-language')) await press(LogicalKeyboardKey.pageDown);
      }
      expect(reached, containsAll(expected));
      expect(tester.takeException(), isNull);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets('does not allow deleting the final translation field', (
    tester,
  ) async {
    await tester.pumpWidget(const KotohaApp());
    await tester.dragUntilVisible(
      find.text('訳先を追加'),
      find.byType(Scrollable).first,
      const Offset(0, -400),
    );
    await tester.pumpAndSettle();
    await _addTranslation(tester);
    await tester.tap(find.byKey(const ValueKey('remove-translation-1')));
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('translation-text-0')), findsOneWidget);
    expect(find.byKey(const ValueKey('translation-text-1')), findsNothing);
  });

  testWidgets(
    'repeated activation of one rendered Remove callback is harmless',
    (tester) async {
      _setViewport(tester, const Size(1000, 2400));
      await tester.pumpWidget(const KotohaApp());

      await _addTranslation(tester);
      await _addTranslation(tester);
      expect(find.byKey(const ValueKey('translation-text-2')), findsOneWidget);

      // Invoke the same rendered callback twice with no rebuild in between.
      // The first removal shrinks the list; a stale index would make the
      // second invocation throw RangeError before any controller is read.
      final button = tester.widget<IconButton>(
        find.byKey(const ValueKey('remove-translation-2')),
      );
      final onPressed = button.onPressed!;
      onPressed();
      onPressed();
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(find.byKey(const ValueKey('translation-text-2')), findsNothing);
      expect(find.byKey(const ValueKey('translation-text-1')), findsOneWidget);
    },
  );

  testWidgets('copying through a callback made stale by removal is harmless', (
    tester,
  ) async {
    _setViewport(tester, const Size(1000, 2400));
    await tester.pumpWidget(const KotohaApp());

    await _addTranslation(tester);
    await _addTranslation(tester);
    expect(find.byKey(const ValueKey('translation-text-2')), findsOneWidget);

    // Remove card 2, then invoke the copy callback captured from the card
    // before that removal. With an index-based callback this indexes a list
    // that has shrunk and throws RangeError; it must be a no-op instead.
    final copy2 = tester
        .widget<IconButton>(find.byKey(const ValueKey('copy-translation-2')))
        .onPressed!;
    final remove2 = tester
        .widget<IconButton>(find.byKey(const ValueKey('remove-translation-2')))
        .onPressed!;
    remove2();
    copy2();
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.byKey(const ValueKey('translation-text-2')), findsNothing);
    expect(find.byKey(const ValueKey('translation-text-1')), findsOneWidget);
  });

  testWidgets(
    'undo removal restores position and tracks review across source edits',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(1000, 2600));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(const KotohaApp());
      Finder field(String key) => find.byKey(ValueKey(key));
      String text(String key) =>
          tester.widget<TextField>(field(key)).controller!.text;
      Future<void> tap(Finder button) async {
        await Scrollable.ensureVisible(tester.element(button), alignment: 0.5);
        await tester.pumpAndSettle();
        await tester.tap(button);
        await tester.pumpAndSettle();
      }

      Future<void> removeMiddle() async {
        await tap(field('remove-translation-1'));
        await tap(field('remove-translation-confirm'));
      }

      final undo = field('undo-translation-removal');
      final review = field('mark-reviewed-1');
      await _addTranslation(tester);
      await _addTranslation(tester);
      await tester.enterText(field('translation-text-0'), 'first');
      await tester.enterText(field('target-language-1'), 'en');
      await tester.enterText(field('translation-text-1'), 'middle');
      await tester.enterText(field('translation-text-2'), 'last');
      await removeMiddle();
      expect(text('translation-text-0'), 'first');
      expect(text('translation-text-1'), 'last');
      expect(field('translation-text-2'), findsNothing);
      final stale = tester.widget<TextButton>(undo).onPressed!;
      await tap(undo);
      expect(text('target-language-1'), 'en');
      expect(text('translation-text-1'), 'middle');
      expect(text('translation-text-2'), 'last');
      expect(review, findsNothing);

      await removeMiddle();
      stale();
      await tester.enterText(field('source-text'), 'changed');
      await tester.pumpAndSettle();
      await tap(undo);
      expect(review, findsOneWidget);
      await removeMiddle();
      await tap(undo);
      expect(review, findsOneWidget);

      await removeMiddle();
      await tap(find.byTooltip('元に戻す操作を閉じる'));
      expect(undo, findsNothing);
      await tester.enterText(field('translation-text-0'), '');
      await _addTranslation(tester);
      await removeMiddle();
      await tap(field('remove-translation-0'));
      expect(undo, findsNothing);
      expect(text('translation-text-0'), '');
    },
  );

  testWidgets(
    'removing a middle translation preserves focus and undo on the shifted field',
    (tester) async {
      _setViewport(tester, const Size(1000, 2400));
      await tester.pumpWidget(const KotohaApp());

      await _addTranslation(tester);
      await _addTranslation(tester);
      for (final entry in const <(String, String)>[
        ('translation-text-0', 'first'),
        ('translation-text-1', 'middle'),
        ('translation-text-2', 'last'),
      ]) {
        await tester.enterText(find.byKey(ValueKey(entry.$1)), entry.$2);
      }

      // Pointer removal of the middle field must not drop focus back to the
      // enclosing scope: the following field shifts into this slot and keeps
      // focus, with its exact text preserved.
      // The model-management panel now pushes the lower card actions below
      // this viewport. Scroll the real Remove and confirmation controls into
      // view before activating them; keep the pointer-removal assertions.
      final remove = find.byKey(const ValueKey('remove-translation-1'));
      await tester.ensureVisible(remove);
      await tester.pumpAndSettle();
      await tester.tap(remove);
      await tester.pumpAndSettle();
      final confirm = find.byKey(const ValueKey('remove-translation-confirm'));
      await tester.ensureVisible(confirm);
      await tester.tap(confirm);
      await tester.pumpAndSettle();
      final survivor = find.byKey(const ValueKey('translation-text-1'));
      final editable = find.descendant(
        of: survivor,
        matching: find.byType(EditableText),
      );
      final field = tester.widget<EditableText>(editable);
      expect(field.focusNode.hasFocus, isTrue);
      expect(field.controller.text, 'last');
      expect(find.byKey(const ValueKey('translation-text-2')), findsNothing);

      // Record the shifted text and each edit as separate undo points.
      await tester.pump(const Duration(seconds: 1));
      for (final text in ['first edit', 'second edit']) {
        await tester.enterText(survivor, text);
        await tester.pump(const Duration(seconds: 1));
      }
      await tester.tap(find.byTooltip('元に戻す操作を閉じる'));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('undo-translation-removal')),
        findsNothing,
      );
      for (final expected in ['first edit', 'last']) {
        Actions.invoke(
          tester.widget<EditableText>(editable).focusNode.context!,
          const UndoTextIntent(SelectionChangedCause.keyboard),
        );
        await tester.pump();
        expect(tester.widget<EditableText>(editable).controller.text, expected);
      }
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'removing the last translation by keyboard focuses the Add button',
    (tester) async {
      _setViewport(tester, const Size(1000, 2400));
      await tester.pumpWidget(const KotohaApp());

      await _addTranslation(tester);
      final first = find.byKey(const ValueKey('translation-text-0'));
      final firstFocus = tester
          .widget<EditableText>(
            find.descendant(of: first, matching: find.byType(EditableText)),
          )
          .focusNode;
      firstFocus.requestFocus();
      await tester.pumpAndSettle();
      expect(tester.binding.focusManager.primaryFocus, same(firstFocus));

      bool removeLastFocused() {
        final context = tester.binding.focusManager.primaryFocus?.context;
        return context?.findAncestorWidgetOfExactType<IconButton>()?.key ==
            const ValueKey('remove-translation-1');
      }

      for (var tab = 0; tab < 10 && !removeLastFocused(); tab++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pumpAndSettle();
      }
      expect(removeLastFocused(), isTrue);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();

      expect(find.byType(AlertDialog), findsNothing);
      expect(first, findsOneWidget);
      expect(tester.widget<TextField>(first).controller!.text, isEmpty);
      expect(find.byKey(const ValueKey('translation-text-1')), findsNothing);

      final addButton = find.widgetWithText(OutlinedButton, '訳先を追加');
      expect(addButton, findsOneWidget);
      expect(
        tester.widget<OutlinedButton>(addButton).focusNode,
        same(tester.binding.focusManager.primaryFocus),
      );

      // The handed-off focus must be actionable without any further tabbing.
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      final added = find.byKey(const ValueKey('translation-text-1'));
      expect(added, findsOneWidget);
      expect(tester.widget<TextField>(added).controller!.text, isEmpty);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'canceling removal of a nonempty translation keeps it and its focus',
    (tester) async {
      _setViewport(tester, const Size(1000, 2400));
      await tester.pumpWidget(const KotohaApp());

      await _addTranslation(tester);
      final language = find.byKey(const ValueKey('target-language-1'));
      final translation = find.byKey(const ValueKey('translation-text-1'));
      const languageTag = 'ja-JP';
      const text = '日本語と English\nالعربية';
      await tester.enterText(language, languageTag);
      await tester.enterText(translation, text);
      await tester.tap(find.byKey(const ValueKey('remove-translation-1')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('remove-translation-cancel')));
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey('remove-translation-1')),
        findsOneWidget,
      );
      expect(tester.widget<TextField>(language).controller!.text, languageTag);
      final translationField = tester.widget<TextField>(translation);
      expect(translationField.controller!.text, text);
      expect(translationField.focusNode!.hasFocus, isTrue);
      expect(find.byType(AlertDialog), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('copies exact multilingual manual text', (tester) async {
    final calls = <MethodCall>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') calls.add(call);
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
    await tester.pumpWidget(const KotohaApp());
    final clipboardNotice = find.text(
      'コピーした訳文はOSのクリップボードに渡され、OSやクリップボード機能によって参照・保持・共有される場合があります。',
    );
    await tester.dragUntilVisible(
      clipboardNotice,
      find.byType(Scrollable).first,
      const Offset(0, -400),
    );
    await tester.pumpAndSettle();
    expect(clipboardNotice, findsOneWidget);
    final workspaceClipboardNotice = find.textContaining('コピーすると原文とすべての訳文');
    await tester.dragUntilVisible(
      workspaceClipboardNotice,
      find.byType(Scrollable).first,
      const Offset(0, -400),
    );
    await tester.pumpAndSettle();
    expect(workspaceClipboardNotice, findsOneWidget);
    expect(
      tester.widget<Text>(workspaceClipboardNotice).data,
      allOf(contains('OSのクリップボード'), contains('アプリ内の作業内容は一時的なままです。')),
    );

    final copyButton = find.byKey(const ValueKey('copy-translation-0'));
    await tester.dragUntilVisible(
      copyButton,
      find.byType(Scrollable).first,
      const Offset(0, -400),
    );
    await tester.pumpAndSettle();
    const translation = 'Bonjour 👋\nこんにちは';
    final translationField = find.byKey(const ValueKey('translation-text-0'));
    await tester.dragUntilVisible(
      translationField,
      find.byType(Scrollable).first,
      const Offset(0, -400),
    );
    await tester.enterText(translationField, translation);
    await tester.pump();
    expect(
      tester
          .widget<TextField>(find.byKey(const ValueKey('translation-text-0')))
          .controller!
          .text,
      translation,
    );
    expect(tester.widget<IconButton>(copyButton).onPressed, isNotNull);
    await tester.tap(copyButton);
    await tester.pump();

    final clipboardCall = calls.singleWhere(
      (call) => call.method == 'Clipboard.setData',
    );
    expect(clipboardCall.arguments, {'text': translation});
    expect(find.text('訳文をコピーしました'), findsOneWidget);
  });
  testWidgets('explains why an empty translation cannot be copied', (
    tester,
  ) async {
    var copyWrites = 0;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') copyWrites++;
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
    await tester.pumpWidget(const KotohaApp());
    final copyButton = find.byKey(const ValueKey('copy-translation-0'));
    await tester.dragUntilVisible(
      copyButton,
      find.byType(Scrollable).first,
      const Offset(0, -400),
    );
    await tester.pumpAndSettle();
    await tester.tap(copyButton);
    await tester.pump();

    expect(copyWrites, 0);
    expect(find.text('コピーする訳文を入力してください'), findsOneWidget);
  });
  testWidgets('reports when the operating system rejects clipboard access', (
    tester,
  ) async {
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          throw PlatformException(code: 'clipboard-unavailable');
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
    await tester.pumpWidget(const KotohaApp());
    final translationField = find.byKey(const ValueKey('translation-text-0'));
    await tester.dragUntilVisible(
      translationField,
      find.byType(Scrollable).first,
      const Offset(0, -400),
    );
    await tester.enterText(translationField, 'Hello');
    final copyButton = find.byKey(const ValueKey('copy-translation-0'));
    await tester.dragUntilVisible(
      copyButton,
      find.byType(Scrollable).first,
      const Offset(0, -400),
    );
    await tester.pumpAndSettle();
    await tester.tap(copyButton);
    await tester.pump();

    expect(find.text('クリップボードにコピーできませんでした'), findsOneWidget);
    expect(find.text('訳文をコピーしました'), findsNothing);
  });

  testWidgets('supports multiple targets at narrow width and large text', (
    tester,
  ) async {
    binding.platformDispatcher.localesTestValue = [const Locale('en')];
    binding.platformDispatcher.textScaleFactorTestValue = 2.0;
    addTearDown(binding.platformDispatcher.clearTextScaleFactorTestValue);
    _setViewport(tester, const Size(320, 640));

    await tester.pumpWidget(const KotohaApp());
    final scrollable = find.byType(Scrollable).first;
    final addTranslation = find.text('Add translation');
    await tester.dragUntilVisible(
      addTranslation,
      scrollable,
      const Offset(0, -400),
    );
    await tester.ensureVisible(addTranslation);
    await tester.pumpAndSettle();
    await tester.tap(addTranslation);
    await tester.pumpAndSettle();
    await tester.dragUntilVisible(
      find.byKey(const ValueKey('target-language-1')),
      scrollable,
      const Offset(0, -400),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('copy-translation-1')), findsOneWidget);
    expect(find.byKey(const ValueKey('remove-translation-1')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('hints when a translation drops source structure', (
    tester,
  ) async {
    await tester.pumpWidget(const KotohaApp());

    await tester.enterText(
      find.byKey(const ValueKey('source-text')),
      '合計 {amount} 円 (2 件) `kotoha --version`',
    );
    await tester.dragUntilVisible(
      find.text('訳先を追加'),
      find.byType(Scrollable).first,
      const Offset(0, -400),
    );
    await tester.pumpAndSettle();
    await _addTranslation(tester);

    await tester.enterText(
      find.byKey(const ValueKey('translation-text-1')),
      '合計 円',
    );
    await tester.pump();
    expect(find.byKey(const ValueKey('structure-review-1')), findsOneWidget);
    expect(find.textContaining('プレースホルダー {amount}'), findsOneWidget);
    expect(find.textContaining('数字 2'), findsOneWidget);
    expect(find.textContaining('コード `kotoha --version`'), findsOneWidget);

    await tester.enterText(
      find.byKey(const ValueKey('translation-text-1')),
      '合計 {amount} 円 (2 件) `kotoha --version`',
    );
    await tester.pump();
    expect(find.byKey(const ValueKey('structure-review-1')), findsNothing);
  });

  testWidgets('hints when a translation drops document block structure', (
    tester,
  ) async {
    await tester.pumpWidget(const KotohaApp());
    const source = '## Guide\n\n- Item\n\n```txt\ncode\n```\n\nkey\tvalue';
    await tester.enterText(find.byKey(const ValueKey('source-text')), source);
    await tester.enterText(
      find.byKey(const ValueKey('translation-text-0')),
      'Guide\n\nItem\n\ncode\n\nkey value',
    );
    await tester.pump();

    expect(find.byKey(const ValueKey('structure-review-0')), findsOneWidget);
    expect(
      find.text('確認: 原文にある 見出しレベル 2, リスト項目, コードブロック, タブ区切り が訳文にありません。'),
      findsOneWidget,
    );

    await tester.enterText(
      find.byKey(const ValueKey('translation-text-0')),
      source,
    );
    await tester.pump();
    expect(find.byKey(const ValueKey('structure-review-0')), findsNothing);
  });

  testWidgets('adds, edits and deletes glossary terms', (tester) async {
    await tester.pumpWidget(const KotohaApp());
    await tester.enterText(find.byKey(const ValueKey('source-language')), 'ja');

    await tester.dragUntilVisible(
      find.byKey(const ValueKey('glossary-add')).hitTestable(),
      find.byType(Scrollable).first,
      const Offset(0, -200),
    );
    await tester.pumpAndSettle();
    expect(find.text('用語集'), findsOneWidget);
    expect(find.text('用語はまだありません。用語を追加すると表記をそろえられます。'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('glossary-add')));
    await tester.pumpAndSettle();
    expect(
      tester.testTextInput.setClientArgs!['enableIMEPersonalizedLearning'],
      isFalse,
    );
    final term = find.byKey(const ValueKey('glossary-term-input'));
    final semantics = tester.ensureSemantics();
    await tester.enterText(term, 'Kotoha');
    await tester.pump();
    final spokenTerm = find.semantics.byPredicate(
      (node) => node.value == 'Kotoha',
    );
    expect(spokenTerm.evaluate(), isNotEmpty);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.testTextInput.updateEditingValue(
      const TextEditingValue(text: 'late'),
    );
    await tester.pump();
    expect(term.hitTestable(), findsNothing);
    expect(spokenTerm.evaluate(), isEmpty);
    semantics.dispose();
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(term.hitTestable(), findsOneWidget);
    expect(tester.widget<TextField>(term).controller!.text, 'Kotoha');
    await tester.enterText(
      find.byKey(const ValueKey('glossary-rendering-input')),
      'ことは',
    );
    // A new term starts from the workspace language; clearing it makes the
    // term apply to any direction.
    expect(
      tester
          .widget<TextField>(
            find.byKey(const ValueKey('glossary-source-language-input')),
          )
          .controller!
          .text,
      'ja',
    );
    await tester.enterText(
      find.byKey(const ValueKey('glossary-source-language-input')),
      '',
    );
    await tester.tap(find.byKey(const ValueKey('glossary-dialog-save')));
    await tester.pumpAndSettle();
    expect(find.text('Kotoha → ことは'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('glossary-term-0')));
    await tester.pumpAndSettle();
    // Editing keeps the any-direction choice: no workspace language is
    // pre-filled into an existing term.
    expect(
      tester
          .widget<TextField>(
            find.byKey(const ValueKey('glossary-source-language-input')),
          )
          .controller!
          .text,
      '',
    );
    await tester.enterText(
      find.byKey(const ValueKey('glossary-rendering-input')),
      'コトハ',
    );
    await tester.tap(find.byKey(const ValueKey('glossary-dialog-save')));
    await tester.pumpAndSettle();
    expect(find.text('Kotoha → コトハ'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('glossary-delete-0')));
    await tester.pumpAndSettle();
    expect(find.text('Kotoha → コトハ'), findsNothing);
    expect(find.text('用語はまだありません。用語を追加すると表記をそろえられます。'), findsOneWidget);
  });

  testWidgets('hints when a translation omits a glossary rendering', (
    tester,
  ) async {
    await tester.pumpWidget(const KotohaApp());

    await tester.dragUntilVisible(
      find.byKey(const ValueKey('glossary-add')).hitTestable(),
      find.byType(Scrollable).first,
      const Offset(0, -200),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('glossary-add')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('glossary-term-input')),
      'Kotoha',
    );
    await tester.enterText(
      find.byKey(const ValueKey('glossary-rendering-input')),
      'ことは',
    );
    await tester.tap(find.byKey(const ValueKey('glossary-dialog-save')));
    await tester.pumpAndSettle();

    await tester.enterText(
      find.byKey(const ValueKey('source-text')),
      'Kotoha は端末内で動く',
    );
    await tester.dragUntilVisible(
      find.byKey(const ValueKey('translation-text-0')),
      find.byType(Scrollable).first,
      const Offset(0, -400),
    );
    await tester.enterText(
      find.byKey(const ValueKey('translation-text-0')),
      'Kotoha runs on device',
    );
    await tester.pump();
    expect(find.byKey(const ValueKey('glossary-review-0')), findsOneWidget);
    expect(find.text('用語集: 訳文に Kotoha → ことは がありません。'), findsOneWidget);

    await tester.enterText(
      find.byKey(const ValueKey('translation-text-0')),
      'ことはは端末内で動く',
    );
    await tester.pump();
    expect(find.byKey(const ValueKey('glossary-review-0')), findsNothing);
  });

  testWidgets('a caret move does not recompute review hints', (tester) async {
    await tester.pumpWidget(const KotohaApp());
    await tester.enterText(
      find.byKey(const ValueKey('source-text')),
      'Chapter 1\n\n1. First item',
    );
    await tester.dragUntilVisible(
      find.byKey(const ValueKey('translation-text-0')),
      find.byType(Scrollable).first,
      const Offset(0, -400),
    );
    await tester.enterText(
      find.byKey(const ValueKey('translation-text-0')),
      'Chapter one, first item',
    );
    await tester.pump();
    // The numbered item is missing from the translation, so the scan has work.
    expect(find.byKey(const ValueKey('structure-review-0')), findsOneWidget);

    final computes = debugReviewHintComputeCount;
    final controller = tester
        .widget<TextField>(find.byKey(const ValueKey('translation-text-0')))
        .controller!;
    controller.selection = const TextSelection.collapsed(offset: 3);
    await tester.pump();
    expect(debugReviewHintComputeCount, computes);
  });

  testWidgets('pastes and copies glossary terms as a table', (tester) async {
    final clipboardCalls = <MethodCall>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') clipboardCalls.add(call);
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

    await tester.pumpWidget(const KotohaApp());
    await tester.dragUntilVisible(
      find.byKey(const ValueKey('glossary-paste')).hitTestable(),
      find.byType(Scrollable).first,
      const Offset(0, -200),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('glossary-paste')));
    await tester.pumpAndSettle();
    expect(
      tester.testTextInput.setClientArgs!['enableIMEPersonalizedLearning'],
      isFalse,
    );
    final extras = List.generate(32, (i) => 'term$i\tvalue$i');
    await tester.enterText(
      find.byKey(const ValueKey('glossary-paste-input')),
      'Kotoha\tことは\tja\ten\n'
      '端末\tdevice\n'
      '${extras.join('\n')}\n'
      'bad\tline\ttoo\tmany\tcolumns',
    );
    await tester.pump();
    expect(find.text('追加できる用語: 34'), findsOneWidget);
    expect(find.text('読み取れない行: 1'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('glossary-paste-add')));
    await tester.pumpAndSettle();
    expect(find.text('Kotoha → ことは'), findsOneWidget);
    expect(find.text('端末 → device'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('glossary-copy')));
    await tester.pumpAndSettle();
    expect(clipboardCalls, hasLength(1));
    expect(
      (clipboardCalls.single.arguments as Map)['text'],
      'term\trendering\tsource_language\ttarget_language\n'
      'Kotoha\tことは\tja\ten\n'
      '端末\tdevice\t\t\n'
      '${extras.map((row) => '$row\t\t').join('\n')}',
    );
    expect(find.text('用語集をコピーしました。'), findsOneWidget);

    final list = find.byKey(const ValueKey('glossary-terms'));
    await tester.ensureVisible(list);
    await tester.pumpAndSettle();
    final last = find.text('term31 → value31');
    await tester.dragUntilVisible(
      last.hitTestable(),
      list,
      const Offset(0, -200),
    );
    await tester.pumpAndSettle();
    await tester.tap(last);
    await tester.pumpAndSettle();
    expect(find.text('value31'), findsOneWidget);
  });

  testWidgets('edits a translation one source segment at a time', (
    tester,
  ) async {
    tester.binding.platformDispatcher.localesTestValue = [const Locale('en')];
    addTearDown(tester.binding.platformDispatcher.clearLocalesTestValue);
    tester.view.physicalSize = const Size(1000, 2000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(const KotohaApp());

    await tester.enterText(
      find.byKey(const ValueKey('source-text')),
      '# Title\n\nFirst paragraph.\n\nSecond paragraph.',
    );
    await tester.pump();

    final segmentButton = find.byKey(const ValueKey('segment-translation-0'));
    await tester.ensureVisible(segmentButton);
    await tester.pumpAndSettle();
    await tester.tap(segmentButton);
    await tester.pumpAndSettle();
    expect(find.text('Translate segment by segment'), findsOneWidget);

    await tester.enterText(
      find.byKey(const ValueKey('segment-translation-field-0')),
      'Title',
    );
    await tester.enterText(
      find.byKey(const ValueKey('segment-translation-field-1')),
      'First paragraph.',
    );
    await tester.enterText(
      find.byKey(const ValueKey('segment-translation-field-2')),
      'Second paragraph.',
    );
    await tester.tap(find.byKey(const ValueKey('segment-translation-apply')));
    await tester.pumpAndSettle();

    final translation = tester
        .widget<TextField>(find.byKey(const ValueKey('translation-text-0')))
        .controller!;
    expect(translation.text, 'Title\n\nFirst paragraph.\n\nSecond paragraph.');

    // Segment fields follow the editor's IME privacy policy, and an empty
    // segment keeps its position instead of shifting later text.
    await tester.ensureVisible(segmentButton);
    await tester.pumpAndSettle();
    await tester.tap(segmentButton);
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<TextField>(
            find.byKey(const ValueKey('segment-translation-field-0')),
          )
          .enableIMEPersonalizedLearning,
      isFalse,
    );
    await tester.enterText(
      find.byKey(const ValueKey('segment-translation-field-1')),
      '',
    );
    await tester.tap(find.byKey(const ValueKey('segment-translation-apply')));
    await tester.pumpAndSettle();
    expect(translation.text, 'Title\n\n\n\nSecond paragraph.');

    await tester.ensureVisible(segmentButton);
    await tester.pumpAndSettle();
    await tester.tap(segmentButton);
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<TextField>(
            find.byKey(const ValueKey('segment-translation-field-1')),
          )
          .controller!
          .text,
      '',
    );
    expect(
      tester
          .widget<TextField>(
            find.byKey(const ValueKey('segment-translation-field-2')),
          )
          .controller!
          .text,
      'Second paragraph.',
    );
    await tester.tap(find.byKey(const ValueKey('segment-translation-cancel')));
    await tester.pumpAndSettle();

    // A translation that cannot be split into the source segments is kept
    // whole in the first segment instead of being lost or reassigned.
    await tester.enterText(
      find.byKey(const ValueKey('translation-text-0')),
      'unmatched',
    );
    await tester.pump();
    await tester.ensureVisible(segmentButton);
    await tester.pumpAndSettle();
    await tester.tap(segmentButton);
    await tester.pumpAndSettle();
    expect(
      find.text(
        'The current translation could not be split into the source '
        'segments. It is kept in the first segment.',
      ),
      findsOneWidget,
    );
    final firstSegment = tester
        .widget<TextField>(
          find.byKey(const ValueKey('segment-translation-field-0')),
        )
        .controller!;
    expect(firstSegment.text, 'unmatched');
    firstSegment.text = 'my edit';
    translation.text = 'new result';
    await tester.tap(find.byKey(const ValueKey('segment-translation-apply')));
    await tester.pumpAndSettle();
    expect(
      find.textContaining('Copy your edits before closing'),
      findsOneWidget,
    );
    expect(firstSegment.text, 'my edit');
    await tester.tap(find.byKey(const ValueKey('segment-translation-cancel')));
    await tester.pumpAndSettle();
    expect(translation.text, 'new result');
  });

  testWidgets('translates subtitle cues and keeps their timing', (
    tester,
  ) async {
    tester.binding.platformDispatcher.localesTestValue = [const Locale('en')];
    addTearDown(tester.binding.platformDispatcher.clearLocalesTestValue);
    tester.view.physicalSize = const Size(1000, 2000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(const KotohaApp());

    await tester.enterText(
      find.byKey(const ValueKey('source-text')),
      '1\n00:00:01,000 --> 00:00:02,000\nHello\n\n'
      '2\n00:00:03,000 --> 00:00:04,000\nWorld',
    );
    await tester.pump();

    final segmentButton = find.byKey(const ValueKey('segment-translation-0'));
    await tester.ensureVisible(segmentButton);
    await tester.pumpAndSettle();
    await tester.tap(segmentButton);
    await tester.pumpAndSettle();
    // Each field is labelled with its cue's source timing and text.
    expect(find.textContaining('00:00:01.000 → 00:00:02.000'), findsOneWidget);
    expect(find.textContaining('00:00:03.000 → 00:00:04.000'), findsOneWidget);

    await tester.enterText(
      find.byKey(const ValueKey('segment-translation-field-0')),
      'こんにちは',
    );
    await tester.enterText(
      find.byKey(const ValueKey('segment-translation-field-1')),
      '世界',
    );
    await tester.tap(find.byKey(const ValueKey('segment-translation-apply')));
    await tester.pumpAndSettle();

    final translation = tester
        .widget<TextField>(find.byKey(const ValueKey('translation-text-0')))
        .controller!;
    // Applying writes a subtitle in the source format with source timings.
    expect(
      translation.text,
      '1\n00:00:01,000 --> 00:00:02,000\nこんにちは\n\n'
      '2\n00:00:03,000 --> 00:00:04,000\n世界\n',
    );

    // The translated subtitle prefills the next edit by cue.
    await tester.ensureVisible(segmentButton);
    await tester.pumpAndSettle();
    await tester.tap(segmentButton);
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<TextField>(
            find.byKey(const ValueKey('segment-translation-field-1')),
          )
          .controller!
          .text,
      '世界',
    );
    await tester.tap(find.byKey(const ValueKey('segment-translation-cancel')));
    await tester.pumpAndSettle();
    expect(translation.text, contains('こんにちは'));
  });

  testWidgets('edits SRT cue timings and preserves cue text', (tester) async {
    tester.binding.platformDispatcher.localesTestValue = [const Locale('en')];
    addTearDown(tester.binding.platformDispatcher.clearLocalesTestValue);
    _setViewport(tester, const Size(1000, 2000));
    await tester.pumpWidget(const KotohaApp());

    const source =
        '1\n00:00:01,000 --> 00:00:02,000\nHello\n\n'
        '2\n00:00:03,000 --> 00:00:04,000\nWorld';
    final sourceField = find.byKey(const ValueKey('source-text'));
    await tester.enterText(sourceField, source);
    await tester.pumpAndSettle();
    final editButton = find.byKey(const ValueKey('subtitle-timing-edit'));
    await tester.ensureVisible(editButton);
    await tester.tap(editButton);
    await tester.pumpAndSettle();

    final start = find.byKey(const ValueKey('subtitle-timing-start'));
    final end = find.byKey(const ValueKey('subtitle-timing-end'));
    expect(find.byKey(const ValueKey('subtitle-timing-width')), findsNothing);
    expect(find.byKey(const ValueKey('subtitle-timing-speaker')), findsNothing);
    await tester.enterText(start, '00:00:01,500');
    await tester.enterText(end, '00:00:01,250');
    await tester.tap(find.byKey(const ValueKey('subtitle-timing-apply')));
    await tester.pumpAndSettle();
    expect(
      find.text(
        'Enter valid timestamps in this file’s format and set the end time after the start time.',
      ),
      findsOneWidget,
    );

    await tester.enterText(end, '00:00:01,500');
    await tester.tap(find.byKey(const ValueKey('subtitle-timing-apply')));
    await tester.pumpAndSettle();
    expect(
      find.text(
        'Enter valid timestamps in this file’s format and set the end time after the start time.',
      ),
      findsOneWidget,
    );

    await tester.enterText(end, '00:00:02,500');
    await tester.tap(find.byKey(const ValueKey('subtitle-timing-next')));
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(start).controller!.text, '00:00:03,000');
    await tester.enterText(start, '00:00:03,250');
    await tester.tap(find.byKey(const ValueKey('subtitle-timing-apply')));
    await tester.pumpAndSettle();

    final edited = tester.widget<TextField>(sourceField).controller!.text;
    final roundTrip = parseSubtitleDocument(edited)!;
    expect(roundTrip.format, SubtitleFormat.srt);
    expect(roundTrip.cues.map((cue) => cue.text), ['Hello', 'World']);
    expect(roundTrip.cues.map((cue) => cue.start), [
      const Duration(milliseconds: 1500),
      const Duration(milliseconds: 3250),
    ]);
    expect(roundTrip.cues.map((cue) => cue.end), [
      const Duration(milliseconds: 2500),
      const Duration(seconds: 4),
    ]);
  });

  testWidgets('cancels and edits WebVTT timings without losing metadata', (
    tester,
  ) async {
    tester.binding.platformDispatcher.localesTestValue = [const Locale('en')];
    addTearDown(tester.binding.platformDispatcher.clearLocalesTestValue);
    _setViewport(tester, const Size(1000, 2000));
    await tester.pumpWidget(const KotohaApp());

    const source =
        'WEBVTT - Kotoha fixture\n'
        'Kind: captions\n'
        'Language: ja\n'
        '\n'
        'intro\n'
        '00:01.000 --> 00:02.500 align:start position:10%\n'
        'Hello';
    final sourceField = find.byKey(const ValueKey('source-text'));
    await tester.enterText(sourceField, source);
    await tester.pumpAndSettle();
    final editButton = find.byKey(const ValueKey('subtitle-timing-edit'));
    await tester.ensureVisible(editButton);
    await tester.tap(editButton);
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('subtitle-timing-start')),
      '00:00:01.250',
    );
    await tester.tap(find.byKey(const ValueKey('subtitle-timing-cancel')));
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(sourceField).controller!.text, source);

    await tester.ensureVisible(editButton);
    await tester.tap(editButton);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('subtitle-timing-apply')));
    await tester.pumpAndSettle();
    // Applying an untouched draft must not normalize the source document.
    expect(tester.widget<TextField>(sourceField).controller!.text, source);

    await tester.ensureVisible(editButton);
    await tester.tap(editButton);
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('subtitle-timing-start')),
      '00:00:01.250',
    );
    await tester.enterText(
      find.byKey(const ValueKey('subtitle-timing-end')),
      '00:00:02.750',
    );
    await tester.tap(find.byKey(const ValueKey('subtitle-timing-apply')));
    await tester.pumpAndSettle();

    final edited = tester.widget<TextField>(sourceField).controller!.text;
    final roundTrip = parseSubtitleDocument(edited)!;
    expect(roundTrip.format, SubtitleFormat.webVtt);
    expect(roundTrip.headerSuffix, ' - Kotoha fixture');
    expect(roundTrip.header, ['Kind: captions', 'Language: ja']);
    expect(roundTrip.cues, hasLength(1));
    final cue = roundTrip.cues.single;
    expect(cue.identifier, 'intro');
    expect(cue.settings, 'align:start position:10%');
    expect(cue.text, 'Hello');
    expect(cue.start, const Duration(milliseconds: 1250));
    expect(cue.end, const Duration(milliseconds: 2750));
  });

  testWidgets('edits a WebVTT speaker label in the cue editor', (tester) async {
    tester.binding.platformDispatcher.localesTestValue = [const Locale('en')];
    addTearDown(tester.binding.platformDispatcher.clearLocalesTestValue);
    _setViewport(tester, const Size(1000, 2000));
    await tester.pumpWidget(const KotohaApp());

    const source = 'WEBVTT\n\n00:01.000 --> 00:02.000\n<v Alice>Hello</v>';
    final sourceField = find.byKey(const ValueKey('source-text'));
    await tester.enterText(sourceField, source);
    await tester.pumpAndSettle();
    final editButton = find.byKey(const ValueKey('subtitle-timing-edit'));
    await tester.ensureVisible(editButton);
    await tester.tap(editButton);
    await tester.pumpAndSettle();

    final speaker = find.byKey(const ValueKey('subtitle-timing-speaker'));
    expect(tester.widget<TextField>(speaker).controller!.text, 'Alice');
    await tester.enterText(speaker, 'Bob');
    await tester.tap(find.byKey(const ValueKey('subtitle-timing-apply')));
    await tester.pumpAndSettle();

    final edited = tester.widget<TextField>(sourceField).controller!.text;
    expect(parseSubtitleDocument(edited)?.cues.single.text, '<v Bob>Hello</v>');
  });

  testWidgets('edits WebVTT width and preserves cue settings', (tester) async {
    tester.binding.platformDispatcher.localesTestValue = [const Locale('en')];
    addTearDown(tester.binding.platformDispatcher.clearLocalesTestValue);
    _setViewport(tester, const Size(1000, 2000));
    await tester.pumpWidget(const KotohaApp());

    const source =
        'WEBVTT - width fixture\n'
        '\n'
        '00:01.000 --> 00:02.000 align:start position:10% size:40%\n'
        'Caption';
    final sourceField = find.byKey(const ValueKey('source-text'));
    await tester.enterText(sourceField, source);
    await tester.pumpAndSettle();
    final editButton = find.byKey(const ValueKey('subtitle-timing-edit'));
    await tester.ensureVisible(editButton);
    await tester.tap(editButton);
    await tester.pumpAndSettle();

    final width = find.byKey(const ValueKey('subtitle-timing-width'));
    expect(tester.widget<TextField>(width).controller!.text, '40');
    await tester.enterText(width, '100.01');
    await tester.tap(find.byKey(const ValueKey('subtitle-timing-apply')));
    await tester.pumpAndSettle();
    expect(
      find.text(
        'Enter 0–100 (decimals are allowed); malformed or duplicate width settings cannot be changed.',
      ),
      findsOneWidget,
    );

    await tester.enterText(width, '12.5');
    await tester.tap(find.byKey(const ValueKey('subtitle-timing-apply')));
    await tester.pumpAndSettle();
    var document = parseSubtitleDocument(
      tester.widget<TextField>(sourceField).controller!.text,
    )!;
    expect(
      document.cues.single.settings,
      'align:start position:10% size:12.5%',
    );

    await tester.ensureVisible(editButton);
    await tester.tap(editButton);
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('subtitle-timing-width')),
      '',
    );
    await tester.tap(find.byKey(const ValueKey('subtitle-timing-apply')));
    await tester.pumpAndSettle();
    document = parseSubtitleDocument(
      tester.widget<TextField>(sourceField).controller!.text,
    )!;
    expect(document.cues.single.settings, 'align:start position:10%');
  });

  testWidgets('keeps malformed WebVTT width settings when untouched', (
    tester,
  ) async {
    tester.binding.platformDispatcher.localesTestValue = [const Locale('en')];
    addTearDown(tester.binding.platformDispatcher.clearLocalesTestValue);
    _setViewport(tester, const Size(1000, 2000));
    await tester.pumpWidget(const KotohaApp());

    const source =
        'WEBVTT\n\n'
        '00:01.000 --> 00:02.000 size:wide align:start\n'
        'Caption';
    final sourceField = find.byKey(const ValueKey('source-text'));
    await tester.enterText(sourceField, source);
    await tester.pumpAndSettle();
    final editButton = find.byKey(const ValueKey('subtitle-timing-edit'));
    await tester.ensureVisible(editButton);
    await tester.tap(editButton);
    await tester.pumpAndSettle();

    final width = find.byKey(const ValueKey('subtitle-timing-width'));
    expect(tester.widget<TextField>(width).controller!.text, isEmpty);
    await tester.enterText(
      find.byKey(const ValueKey('subtitle-timing-start')),
      '00:00:01.250',
    );
    await tester.tap(find.byKey(const ValueKey('subtitle-timing-apply')));
    await tester.pumpAndSettle();

    final document = parseSubtitleDocument(
      tester.widget<TextField>(sourceField).controller!.text,
    )!;
    expect(document.cues.single.settings, 'size:wide align:start');
    expect(document.cues.single.start, const Duration(milliseconds: 1250));
  });

  testWidgets('splits and merges SRT cues in the workspace editor', (
    tester,
  ) async {
    tester.binding.platformDispatcher.localesTestValue = [const Locale('en')];
    addTearDown(tester.binding.platformDispatcher.clearLocalesTestValue);
    _setViewport(tester, const Size(1000, 2000));
    await tester.pumpWidget(const KotohaApp());

    const source =
        '1\n00:00:01,000 --> 00:00:05,000\nFirst line\nSecond line\n\n'
        '2\n00:00:06,000 --> 00:00:08,000\nNext cue';
    final sourceField = find.byKey(const ValueKey('source-text'));
    await tester.enterText(sourceField, source);
    await tester.pumpAndSettle();
    final editButton = find.byKey(const ValueKey('subtitle-timing-edit'));
    await tester.ensureVisible(editButton);
    await tester.tap(editButton);
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('subtitle-timing-split')));
    await tester.pumpAndSettle();
    expect(find.text('Cue 2 of 3'), findsOneWidget);
    final start = find.byKey(const ValueKey('subtitle-timing-start'));
    final end = find.byKey(const ValueKey('subtitle-timing-end'));
    expect(tester.widget<TextField>(start).controller!.text, '00:00:03,000');
    expect(tester.widget<TextField>(end).controller!.text, '00:00:05,000');

    await tester.tap(find.byKey(const ValueKey('subtitle-timing-merge')));
    await tester.pumpAndSettle();
    expect(find.text('Cue 2 of 2'), findsOneWidget);
    expect(tester.widget<TextField>(start).controller!.text, '00:00:03,000');
    expect(tester.widget<TextField>(end).controller!.text, '00:00:08,000');
    await tester.tap(find.byKey(const ValueKey('subtitle-timing-apply')));
    await tester.pumpAndSettle();

    final edited = tester.widget<TextField>(sourceField).controller!.text;
    final document = parseSubtitleDocument(edited)!;
    expect(document.cues, hasLength(2));
    expect(document.cues.first.text, 'First line');
    expect(document.cues.last.text, 'Second line\nNext cue');
    expect(document.cues.last.start, const Duration(seconds: 3));
    expect(document.cues.last.end, const Duration(seconds: 8));
  });

  testWidgets('splits WebVTT cues without dropping the header or settings', (
    tester,
  ) async {
    tester.binding.platformDispatcher.localesTestValue = [const Locale('en')];
    addTearDown(tester.binding.platformDispatcher.clearLocalesTestValue);
    _setViewport(tester, const Size(1000, 2000));
    await tester.pumpWidget(const KotohaApp());

    const source =
        'WEBVTT - title\nKind: captions\n\n'
        '00:01.000 --> 00:05.000 align:start\nOne\nTwo';
    final sourceField = find.byKey(const ValueKey('source-text'));
    await tester.enterText(sourceField, source);
    await tester.pumpAndSettle();
    final editButton = find.byKey(const ValueKey('subtitle-timing-edit'));
    await tester.ensureVisible(editButton);
    await tester.tap(editButton);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('subtitle-timing-split')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('subtitle-timing-apply')));
    await tester.pumpAndSettle();

    final document = parseSubtitleDocument(
      tester.widget<TextField>(sourceField).controller!.text,
    )!;
    expect(document.headerSuffix, ' - title');
    expect(document.header, ['Kind: captions']);
    expect(document.cues, hasLength(2));
    expect(document.cues.map((cue) => cue.text), ['One', 'Two']);
    expect(document.cues.map((cue) => cue.settings), [
      'align:start',
      'align:start',
    ]);
  });

  testWidgets('keeps timing controls reachable with the mobile keyboard', (
    tester,
  ) async {
    tester.binding.platformDispatcher.localesTestValue = [const Locale('en')];
    tester.binding.platformDispatcher.textScaleFactorTestValue = 1.5;
    addTearDown(tester.binding.platformDispatcher.clearLocalesTestValue);
    addTearDown(
      tester.binding.platformDispatcher.clearTextScaleFactorTestValue,
    );
    _setViewport(tester, const Size(1000, 2000));
    await tester.pumpWidget(const KotohaApp());

    const source =
        '1\n00:00:01,000 --> 00:00:02,000\n'
        'A subtitle that wraps across the smaller editor viewport.';
    final sourceField = find.byKey(const ValueKey('source-text'));
    await tester.enterText(sourceField, source);
    await tester.pumpAndSettle();
    final editButton = find.byKey(const ValueKey('subtitle-timing-edit'));
    await tester.ensureVisible(editButton);
    await tester.tap(editButton);
    await tester.pumpAndSettle();

    tester.view.physicalSize = const Size(360, 640);
    tester.view.viewInsets = const FakeViewPadding(bottom: 320);
    addTearDown(() => tester.view.viewInsets = FakeViewPadding.zero);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);

    final start = find.byKey(const ValueKey('subtitle-timing-start'));
    final end = find.byKey(const ValueKey('subtitle-timing-end'));
    final apply = find.byKey(const ValueKey('subtitle-timing-apply'));
    final cancel = find.byKey(const ValueKey('subtitle-timing-cancel'));
    await tester.ensureVisible(end);
    await tester.pumpAndSettle();
    expect(tester.getRect(end).bottom, lessThanOrEqualTo(320));
    expect(tester.getRect(cancel).bottom, lessThanOrEqualTo(320));
    expect(tester.getRect(apply).bottom, lessThanOrEqualTo(320));
    expect(tester.takeException(), isNull);

    await tester.ensureVisible(start);
    await tester.enterText(start, '00:00:01,250');
    await tester.pumpAndSettle();
    expect(tester.getRect(apply).bottom, lessThanOrEqualTo(320));
    expect(tester.takeException(), isNull);
    await tester.tap(apply);
    await tester.pumpAndSettle();

    final edited = tester.widget<TextField>(sourceField).controller!.text;
    expect(edited, contains('00:00:01,250 --> 00:00:02,000'));
    expect(tester.takeException(), isNull);
  });

  testWidgets('does not apply timings to a changed source', (tester) async {
    tester.binding.platformDispatcher.localesTestValue = [const Locale('en')];
    addTearDown(tester.binding.platformDispatcher.clearLocalesTestValue);
    _setViewport(tester, const Size(1000, 2000));
    await tester.pumpWidget(const KotohaApp());

    const source = '1\n00:00:01,000 --> 00:00:02,000\nHello';
    const replacement = '1\n00:00:03,000 --> 00:00:04,000\nReplacement';
    final sourceField = find.byKey(const ValueKey('source-text'));
    await tester.enterText(sourceField, source);
    await tester.pumpAndSettle();
    final editButton = find.byKey(const ValueKey('subtitle-timing-edit'));
    await tester.ensureVisible(editButton);
    await tester.tap(editButton);
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('subtitle-timing-start')),
      '00:00:01,500',
    );

    tester.widget<TextField>(sourceField).controller!.text = replacement;
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('subtitle-timing-apply')));
    // Settle the dialog-close and notice entrance, not the SnackBar timeout.
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    expect(find.byType(AlertDialog), findsNothing);
    expect(find.byType(SnackBar), findsOneWidget);
    expect(tester.widget<TextField>(sourceField).controller!.text, replacement);
    expect(
      find.text('The source changed. Cue edits were not applied.'),
      findsOneWidget,
    );
  });
}
