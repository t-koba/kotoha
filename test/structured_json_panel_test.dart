import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kotoha/json_translation_segments.dart';
import 'package:kotoha/l10n/app_localizations.dart';
import 'package:kotoha/structured_json_panel.dart';
import 'package:kotoha/workspace_export.dart' show replaceUnpairedSurrogates;

Finder _field(int index) =>
    find.byKey(ValueKey<String>('structured-json-field-$index'));

Finder _panel() => find.byKey(const ValueKey<String>('structured-json-panel'));

Finder _applyButton() =>
    find.byKey(const ValueKey<String>('structured-json-apply'));

Future<void> _tapApply(WidgetTester tester) async {
  await tester.tap(_applyButton());
  await tester.pumpAndSettle();
}

Future<void> _enterField(WidgetTester tester, int index, String value) async {
  await tester.enterText(_field(index), value);
}

String _fieldText(WidgetTester tester, int index) =>
    tester.widget<TextField>(_field(index)).controller!.text;

TextEditingController _controller(String text) {
  final controller = TextEditingController(text: text);
  addTearDown(controller.dispose);
  return controller;
}

TextEditingController _selectedController(
  String text,
  TextSelection selection,
) {
  final controller = TextEditingController();
  controller.value = TextEditingValue(text: text, selection: selection);
  addTearDown(controller.dispose);
  return controller;
}

Widget _panelFor(TextEditingController controller, {int sourceRevision = 0}) =>
    MaterialApp(
      locale: const Locale('en'),
      supportedLocales: AppLocalizations.supportedLocales,
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      home: Scaffold(
        body: SingleChildScrollView(
          child: StructuredJsonPanel(
            controller: controller,
            sourceRevision: sourceRevision,
          ),
        ),
      ),
    );

Future<void> _expand(WidgetTester tester) async {
  await tester.tap(_panel());
  await tester.pumpAndSettle();
}

Future<void> _pumpPanel(
  WidgetTester tester,
  TextEditingController controller, {
  int sourceRevision = 0,
}) async {
  await tester.pumpWidget(
    _panelFor(controller, sourceRevision: sourceRevision),
  );
}

Future<void> _pumpExpandedPanel(
  WidgetTester tester,
  TextEditingController controller, {
  int sourceRevision = 0,
}) async {
  await _pumpPanel(tester, controller, sourceRevision: sourceRevision);
  await _expand(tester);
}

void main() {
  const title = 'Structured JSON values';
  const invalidMessage =
      'The source is not valid JSON. Fix the source text before editing values.';
  const tooLargeMessage =
      'This source is too large for the JSON editor. Shorten it before editing values.';
  const tooManyMessage =
      'This JSON has too many string values to edit here. Shorten the source before editing values.';
  const appliedMessage = 'Translations applied to the source text.';

  testWidgets('panel starts collapsed and exposes structured-json-panel', (
    tester,
  ) async {
    final controller = _controller('{"a":"x"}');
    await _pumpPanel(tester, controller);

    final panel = _panel();
    expect(panel, findsOneWidget);
    expect(tester.widget<ExpansionTile>(panel).initiallyExpanded, isFalse);
    expect(find.text(title), findsOneWidget);
    expect(_field(0), findsNothing);
  });

  testWidgets('collapsed header is reachable by Tab and opens with Enter', (
    tester,
  ) async {
    final controller = _controller('{"a":"x"}');
    final previousFocus = FocusNode(debugLabel: 'before-json-panel');
    addTearDown(previousFocus.dispose);
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('en'),
        supportedLocales: AppLocalizations.supportedLocales,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        home: Scaffold(
          body: Column(
            children: [
              Focus(focusNode: previousFocus, child: const Text('before')),
              StructuredJsonPanel(controller: controller),
            ],
          ),
        ),
      ),
    );

    final headerNode = Focus.of(tester.element(find.text(title)));
    previousFocus.requestFocus();
    await tester.pump();
    expect(previousFocus.hasFocus, isTrue);

    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    expect(headerNode.hasFocus, isTrue);

    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(_field(0), findsOneWidget);
  });

  testWidgets('applying a translation rewrites source and preserves the rest', (
    tester,
  ) async {
    const source =
        '{\n  "greeting": "Hello",\n  "nested": { "keep": "a\\/b" },\n  "count": 2\n}\n';
    final controller = _controller(source);
    await _pumpExpandedPanel(tester, controller);

    expect(find.text('2 string values found.'), findsOneWidget);
    expect(find.text(r'$.greeting'), findsOneWidget);
    expect(find.text(r'$.nested.keep'), findsOneWidget);
    expect(_field(0), findsOneWidget);

    await _enterField(tester, 0, 'Bonjour');
    await _tapApply(tester);

    expect(controller.text, source.replaceFirst('Hello', 'Bonjour'));
    expect(controller.text, contains(r'"keep": "a\/b"'));
    expect(jsonDecode(controller.text), <String, dynamic>{
      'greeting': 'Bonjour',
      'nested': <String, dynamic>{'keep': 'a/b'},
      'count': 2,
    });
    expect(find.text(appliedMessage), findsOneWidget);
  });

  testWidgets('apply without translations leaves source and status unchanged', (
    tester,
  ) async {
    const source = '{"one":"first","two":"second"}';
    final controller = _controller(source);
    await _pumpExpandedPanel(tester, controller);

    await _tapApply(tester);

    expect(controller.text, source);
    expect(find.text(appliedMessage), findsNothing);
  });

  testWidgets('empty translations leave original values unchanged', (
    tester,
  ) async {
    final controller = _controller('{"one":"first","two":"second"}');
    await _pumpExpandedPanel(tester, controller);

    await _enterField(tester, 0, '');
    await _enterField(tester, 1, 'second changed');
    await _tapApply(tester);

    expect(jsonDecode(controller.text), <String, dynamic>{
      'one': 'first',
      'two': 'second changed',
    });
    expect(find.text(appliedMessage), findsOneWidget);
  });

  testWidgets('nonempty whitespace replacement is applied while an empty '
      'sibling is unchanged', (tester) async {
    final controller = _controller('{"one":"first","two":"second"}');
    await _pumpExpandedPanel(tester, controller);

    // U+3000 IDEOGRAPHIC SPACE is a nonempty, intentional value; trim() would
    // erase it and silently skip the replacement.
    await _enterField(tester, 0, '\u3000');
    // Field 1 stays genuinely empty, so "two" must keep its original value.
    await _tapApply(tester);

    expect(jsonDecode(controller.text), <String, dynamic>{
      'one': '\u3000',
      'two': 'second',
    });
    expect(find.text(appliedMessage), findsOneWidget);
  });

  testWidgets('invalid JSON shows localized message and no fields', (
    tester,
  ) async {
    final controller = _controller('{"a": }');
    await _pumpExpandedPanel(tester, controller);

    expect(find.text(invalidMessage), findsOneWidget);
    expect(_field(0), findsNothing);
    expect(_applyButton(), findsNothing);
  });

  testWidgets('oversized source shows bounded message without parsing', (
    tester,
  ) async {
    final padding = 'x' * (128 * 1024 + 1);
    final controller = _controller('{"a":"$padding"}');
    await _pumpExpandedPanel(tester, controller);

    expect(find.text(tooLargeMessage), findsOneWidget);
    expect(find.text(invalidMessage), findsNothing);
    expect(find.text('1 string values found.'), findsNothing);
    expect(_field(0), findsNothing);
  });

  testWidgets(
    'formatting edits while collapsed keep drafts and use the new raw ranges',
    (tester) async {
      final controller = _controller('{"parent":{"a":"one","keep":"a/b"}}');
      await _pumpExpandedPanel(tester, controller, sourceRevision: 3);

      await _enterField(tester, 0, 'un');
      await tester.tap(find.text(title));
      await tester.pumpAndSettle();
      expect(_field(0), findsNothing);

      const reformatted =
          '{\r\n  "p\\u0061rent": { "a": "\\u006Fne", "keep": "a\\/b" }\r\n}\r\n';
      controller.text = reformatted;
      await tester.pumpAndSettle();
      // A collapsed tile retains a body builder, not an eager tree of labels.
      expect(
        tester.widget<ExpansionTile>(_panel()).children.single,
        isA<Builder>(),
      );
      expect(find.text(r'$.parent.a', skipOffstage: false), findsNothing);
      await _expand(tester);

      expect(find.text(r'$.parent.a'), findsOneWidget);
      expect(_fieldText(tester, 0), 'un');
      await _tapApply(tester);

      expect(controller.text, reformatted.replaceFirst(r'\u006Fne', 'un'));
      expect(find.text(appliedMessage), findsOneWidget);
    },
  );

  testWidgets(
    'a different value with the same row count clears pending edits',
    (tester) async {
      const source = '{"a":"one"}';
      final controller = _controller(source);
      await _pumpExpandedPanel(tester, controller);

      await _enterField(tester, 0, 'un');
      controller.text = '{"a":"two"}';
      await tester.pumpAndSettle();

      expect(_fieldText(tester, 0), isEmpty);
      await _tapApply(tester);

      expect(controller.text, '{"a":"two"}');
      expect(find.text(appliedMessage), findsNothing);
    },
  );

  testWidgets('reordered paths with the same values clear pending edits', (
    tester,
  ) async {
    const source = '{"a":{"leaf":"same"},"b":{"leaf":"same"}}';
    const reordered = '{"b":{"leaf":"same"},"a":{"leaf":"same"}}';
    final controller = _controller(source);
    await _pumpExpandedPanel(tester, controller);

    await _enterField(tester, 0, 'changed');
    controller.text = reordered;
    await tester.pumpAndSettle();

    for (final id in <String>['0', '1']) {
      expect(_fieldText(tester, int.parse(id)), isEmpty);
    }
    await _tapApply(tester);

    expect(controller.text, reordered);
    expect(find.text(appliedMessage), findsNothing);
  });

  testWidgets('swapping the controller discards cached field identities', (
    tester,
  ) async {
    const secondSource = '{\n  "a": "one"\n}';
    final first = _controller('{"a":"one"}');
    await _pumpExpandedPanel(tester, first);

    await _enterField(tester, 0, 'un');
    final second = _controller(secondSource);
    await _pumpPanel(tester, second);
    await tester.pumpAndSettle();

    expect(_fieldText(tester, 0), isEmpty);
    await _tapApply(tester);
    expect(second.text, secondSource);
  });

  testWidgets(
    'a new source revision clears pending edits with identical source bytes',
    (tester) async {
      const source = '{"id":1,"name":"one"}';
      final controller = _controller(source);
      await _pumpExpandedPanel(tester, controller);

      await _enterField(tester, 0, 'un');
      expect(_fieldText(tester, 0), 'un');

      // Same controller object and same bytes, but a different document.
      await _pumpPanel(tester, controller, sourceRevision: 1);
      await tester.pumpAndSettle();

      expect(_fieldText(tester, 0), isEmpty);
      await _tapApply(tester);
      expect(controller.text, source);
      expect(find.text(appliedMessage), findsNothing);
    },
  );

  testWidgets('a new source revision clears the applied status', (
    tester,
  ) async {
    final controller = _controller('{"a":"one"}');
    await _pumpExpandedPanel(tester, controller);

    await _enterField(tester, 0, 'un');
    await _tapApply(tester);
    expect(find.text(appliedMessage), findsOneWidget);

    await _pumpPanel(tester, controller, sourceRevision: 2);
    await tester.pumpAndSettle();

    expect(find.text(appliedMessage), findsNothing);
    expect(controller.text, '{"a":"un"}');
  });

  testWidgets('changing the source refreshes parsed rows', (tester) async {
    final controller = _controller('{"a":"one","b":"two"}');
    await _pumpExpandedPanel(tester, controller);
    expect(find.text(r'$.a'), findsOneWidget);
    expect(_field(1), findsOneWidget);

    controller.text = '{"c":"three"}';
    await tester.pumpAndSettle();

    expect(find.text(r'$.a'), findsNothing);
    expect(find.text(r'$.c'), findsOneWidget);
    expect(_field(1), findsNothing);
    expect(_fieldText(tester, 0), isEmpty);
  });

  testWidgets('too many values shows the limit without building rows', (
    tester,
  ) async {
    final controller = _controller(
      jsonEncode(<String, String>{
        for (var index = 0; index < 201; index++) 'key$index': 'value$index',
      }),
    );
    await _pumpExpandedPanel(tester, controller);

    expect(find.text(tooManyMessage), findsOneWidget);
    expect(_field(0), findsNothing);
    expect(_applyButton(), findsNothing);
  });

  testWidgets('deeply nested oversized JSON shows the limit without rows', (
    tester,
  ) async {
    final buffer = StringBuffer('{"root":');
    for (var index = 0; index < 250; index++) {
      buffer.write('{"k$index":"v$index","next":');
    }
    buffer.write('{"leaf":"done"}');
    for (var index = 0; index < 250; index++) {
      buffer.write('}');
    }
    buffer.write('}');
    final controller = _controller(buffer.toString());
    await _pumpExpandedPanel(tester, controller);

    expect(find.text(tooManyMessage), findsOneWidget);
    expect(_field(0), findsNothing);
    expect(_applyButton(), findsNothing);
    expect(controller.text, buffer.toString());
  });

  testWidgets('apply clamps the source selection to the rewritten length', (
    tester,
  ) async {
    const source = '{"a":"Hello"}';
    final controller = _selectedController(
      source,
      TextSelection.collapsed(offset: source.length),
    );
    await _pumpExpandedPanel(tester, controller);

    await _enterField(tester, 0, 'Hi');
    await _tapApply(tester);

    expect(controller.text, '{"a":"Hi"}');
    expect(controller.selection.isCollapsed, isTrue);
    expect(controller.selection.baseOffset, controller.text.length);
  });

  const twoValueSource = '{"a":"Hello","b":"World"}';

  testWidgets('apply shifts a caret after a longer rewritten value', (
    tester,
  ) async {
    final controller = _selectedController(
      twoValueSource,
      TextSelection.collapsed(offset: twoValueSource.indexOf(',')),
    );
    await _pumpExpandedPanel(tester, controller);

    await _enterField(tester, 0, 'Good morning');
    await _tapApply(tester);

    expect(controller.text, '{"a":"Good morning","b":"World"}');
    expect(controller.selection.isCollapsed, isTrue);
    expect(controller.selection.baseOffset, 19);
  });

  testWidgets('apply shifts a caret after a shorter rewritten value', (
    tester,
  ) async {
    final controller = _selectedController(
      twoValueSource,
      TextSelection.collapsed(offset: twoValueSource.indexOf(',')),
    );
    await _pumpExpandedPanel(tester, controller);

    await _enterField(tester, 0, 'Hi');
    await _tapApply(tester);

    expect(controller.text, '{"a":"Hi","b":"World"}');
    expect(controller.selection.isCollapsed, isTrue);
    expect(controller.selection.baseOffset, 9);
  });

  testWidgets('apply clamps a caret inside a rewritten value', (tester) async {
    // The caret is inside "Hello"; a plain delta shift would leave it
    // outside the shorter replacement "Hi".
    final controller = _selectedController(
      twoValueSource,
      TextSelection.collapsed(offset: twoValueSource.indexOf('ll') + 1),
    );
    await _pumpExpandedPanel(tester, controller);

    await _enterField(tester, 0, 'Hi');
    await _tapApply(tester);

    expect(controller.text, '{"a":"Hi","b":"World"}');
    expect(controller.selection.isCollapsed, isTrue);
    expect(controller.selection.baseOffset, 8);
  });

  testWidgets('apply maps base and extent independently and keeps direction', (
    tester,
  ) async {
    final controller = _selectedController(
      twoValueSource,
      TextSelection(
        baseOffset: twoValueSource.indexOf(','),
        extentOffset: twoValueSource.indexOf('ll') + 1,
        affinity: TextAffinity.upstream,
        isDirectional: true,
      ),
    );
    await _pumpExpandedPanel(tester, controller);

    await _enterField(tester, 0, 'Good morning');
    await _tapApply(tester);

    expect(controller.selection.baseOffset, 19);
    expect(controller.selection.extentOffset, 9);
    expect(controller.selection.isDirectional, isTrue);
    expect(controller.selection.affinity, TextAffinity.upstream);
  });

  testWidgets('apply shifts a caret at the end of a lengthened value', (
    tester,
  ) async {
    final controller = _selectedController(
      twoValueSource,
      TextSelection.collapsed(offset: twoValueSource.indexOf('",')),
    );
    await _pumpExpandedPanel(tester, controller);

    await _enterField(tester, 0, 'Good morning');
    await _tapApply(tester);

    expect(controller.text, '{"a":"Good morning","b":"World"}');
    expect(controller.selection.isCollapsed, isTrue);
    expect(controller.selection.baseOffset, 18);
  });

  testWidgets('apply shifts a caret at the end of a shortened value', (
    tester,
  ) async {
    final controller = _selectedController(
      twoValueSource,
      TextSelection.collapsed(offset: twoValueSource.indexOf('",')),
    );
    await _pumpExpandedPanel(tester, controller);

    await _enterField(tester, 0, 'Hi');
    await _tapApply(tester);

    expect(controller.text, '{"a":"Hi","b":"World"}');
    expect(controller.selection.isCollapsed, isTrue);
    expect(controller.selection.baseOffset, 8);
  });

  testWidgets('apply accumulates shifts across two rewritten values', (
    tester,
  ) async {
    final controller = _selectedController(
      twoValueSource,
      TextSelection.collapsed(offset: twoValueSource.indexOf('}')),
    );
    await _pumpExpandedPanel(tester, controller);

    await _enterField(tester, 0, 'Good morning');
    await _enterField(tester, 1, 'Hi');
    await _tapApply(tester);

    expect(controller.text, '{"a":"Good morning","b":"Hi"}');
    expect(controller.selection.isCollapsed, isTrue);
    expect(controller.selection.baseOffset, 28);
  });

  testWidgets('apply maps a caret inside the second value with a prior shift', (
    tester,
  ) async {
    final controller = _selectedController(
      twoValueSource,
      TextSelection.collapsed(offset: twoValueSource.indexOf('World') + 1),
    );
    await _pumpExpandedPanel(tester, controller);

    await _enterField(tester, 0, 'Good morning');
    await _enterField(tester, 1, 'Hi');
    await _tapApply(tester);

    expect(controller.text, '{"a":"Good morning","b":"Hi"}');
    expect(controller.selection.isCollapsed, isTrue);
    expect(controller.selection.baseOffset, 26);
  });
  testWidgets('lone escaped surrogates render safely without changing source', (
    tester,
  ) async {
    const source = r'{"lone":"\uD800","ok":"\uD83D\uDE00"}';
    final controller = _controller(source);
    await _pumpExpandedPanel(tester, controller);

    expect(find.text('\uFFFD'), findsOneWidget);
    expect(find.text('\u{1F600}'), findsOneWidget);
    expect(controller.text, source);

    await _enterField(tester, 1, 'done');
    await _tapApply(tester);

    expect(controller.text, r'{"lone":"\uD800","ok":"done"}');
  });

  testWidgets('lone escaped surrogate in a key path renders safely', (
    tester,
  ) async {
    const source = r'{"\uD800":"value"}';
    final controller = _controller(source);
    await _pumpExpandedPanel(tester, controller);

    final path = parseJsonStringSegments(source).values.single.path;
    expect(find.text(replaceUnpairedSurrogates(path)), findsOneWidget);
    expect(controller.text, source);

    await _enterField(tester, 0, 'translated');
    await _tapApply(tester);

    expect(controller.text, r'{"\uD800":"translated"}');
  });
}
