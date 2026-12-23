import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kotoha/csv_translation_segments.dart';
import 'package:kotoha/l10n/app_localizations.dart';
import 'package:kotoha/structured_csv_panel.dart';

Finder _field(int index) =>
    find.byKey(ValueKey<String>('structured-csv-field-$index'));

Finder _panel() => find.byKey(const ValueKey<String>('structured-csv-panel'));

Finder _applyButton() =>
    find.byKey(const ValueKey<String>('structured-csv-apply'));

Future<void> _tapApply(WidgetTester tester) async {
  await tester.tap(_applyButton());
  await tester.pumpAndSettle();
}

Future<void> _enterField(WidgetTester tester, int index, String value) async {
  await tester.enterText(_field(index), value);
}

TextEditingController _controller(String text) {
  final controller = TextEditingController(text: text);
  addTearDown(controller.dispose);
  return controller;
}

Widget _panelFor(TextEditingController controller) => MaterialApp(
  locale: const Locale('en'),
  supportedLocales: AppLocalizations.supportedLocales,
  localizationsDelegates: AppLocalizations.localizationsDelegates,
  home: Scaffold(
    body: SingleChildScrollView(
      child: StructuredCsvPanel(controller: controller),
    ),
  ),
);

Future<void> _useTallSurface(WidgetTester tester) async {
  await tester.binding.setSurfaceSize(const Size(800, 1600));
  addTearDown(() => tester.binding.setSurfaceSize(null));
}

Future<void> _pumpExpandedPanel(
  WidgetTester tester,
  TextEditingController controller,
) async {
  await _useTallSurface(tester);
  await tester.pumpWidget(_panelFor(controller));
  await tester.tap(_panel());
  await tester.pumpAndSettle();
}

void main() {
  const title = 'Table cells (CSV/TSV)';
  const invalidMessage =
      'The source is not a well-formed table. Fix quotes and column counts '
      'before editing cells.';
  const appliedMessage = 'Translations applied to the source text.';

  testWidgets('panel starts collapsed and exposes structured-csv-panel', (
    tester,
  ) async {
    final controller = _controller('name,note\nA,hello\n');
    await tester.pumpWidget(_panelFor(controller));

    final panel = _panel();
    expect(panel, findsOneWidget);
    expect(tester.widget<ExpansionTile>(panel).initiallyExpanded, isFalse);
    expect(find.text(title), findsOneWidget);
    expect(_field(0), findsNothing);
  });

  testWidgets('applying a cell translation preserves table structure', (
    tester,
  ) async {
    const source = 'name,note\r\nA,"hello, world"\r\nB,plain\r\n';
    final controller = _controller(source);
    await _pumpExpandedPanel(tester, controller);

    expect(find.text('6 cells found.'), findsOneWidget);
    expect(find.text('Row 2 · note'), findsOneWidget);
    expect(find.text('hello, world'), findsOneWidget);

    await _enterField(tester, 3, 'bonjour, le monde');
    await _tapApply(tester);

    expect(
      controller.text,
      'name,note\r\nA,"bonjour, le monde"\r\nB,plain\r\n',
    );
    expect(find.text(appliedMessage), findsOneWidget);
  });

  testWidgets('tab-separated cells stay tab-separated', (tester) async {
    final controller = _controller('left\tright\none\ttwo\n');
    await _pumpExpandedPanel(tester, controller);

    await _enterField(tester, 3, 'changed');
    await _tapApply(tester);

    expect(controller.text, 'left\tright\none\tchanged\n');
  });

  testWidgets('empty translations leave cells unchanged', (tester) async {
    const source = 'a,b\nc,d\n';
    final controller = _controller(source);
    await _pumpExpandedPanel(tester, controller);

    await _enterField(tester, 0, '');
    await _enterField(tester, 3, 'D');
    await _tapApply(tester);

    expect(controller.text, 'a,b\nc,D\n');
  });

  testWidgets('ragged records show the invalid message and no fields', (
    tester,
  ) async {
    final controller = _controller('a,b\nc\n');
    await _pumpExpandedPanel(tester, controller);

    expect(find.text(invalidMessage), findsOneWidget);
    expect(_field(0), findsNothing);
    expect(_applyButton(), findsNothing);
  });

  testWidgets('unterminated quote shows the invalid message', (tester) async {
    final controller = _controller('a,b\n"open,');
    await _pumpExpandedPanel(tester, controller);

    expect(find.text(invalidMessage), findsOneWidget);
    expect(_field(0), findsNothing);
  });

  testWidgets('too many cells shows the bounded message without fields', (
    tester,
  ) async {
    final rows = List.generate(201, (row) => 'r$row,value$row').join('\n');
    final controller = _controller(rows);
    await _pumpExpandedPanel(tester, controller);

    expect(
      find.text(
        'This table has too many cells to edit here. Shorten the source '
        'before editing cells.',
      ),
      findsOneWidget,
    );
    expect(_field(0), findsNothing);
  });

  testWidgets('editing the source keeps pending fields for unchanged cells', (
    tester,
  ) async {
    final controller = _controller('a,b\nc,d\n');
    await _pumpExpandedPanel(tester, controller);

    await _enterField(tester, 1, 'pending');
    // CRLF line endings leave every cell value unchanged, so the field keeps
    // its pending text.
    controller.text = 'a,b\r\nc,d\r\n';
    await tester.pumpAndSettle();

    expect(tester.widget<TextField>(_field(1)).controller!.text, 'pending');
  });

  testWidgets('a replaced source document discards pending fields', (
    tester,
  ) async {
    await _useTallSurface(tester);
    final controller = _controller('a,b\nc,d\n');
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('en'),
        supportedLocales: AppLocalizations.supportedLocales,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        home: Scaffold(
          body: SingleChildScrollView(
            child: StructuredCsvPanel(
              controller: controller,
              sourceRevision: 0,
            ),
          ),
        ),
      ),
    );
    await tester.tap(_panel());
    await tester.pumpAndSettle();

    await _enterField(tester, 1, 'pending');
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('en'),
        supportedLocales: AppLocalizations.supportedLocales,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        home: Scaffold(
          body: SingleChildScrollView(
            child: StructuredCsvPanel(
              controller: controller,
              sourceRevision: 1,
            ),
          ),
        ),
      ),
    );
    await tester.tap(_panel());
    await tester.pumpAndSettle();

    expect(tester.widget<TextField>(_field(1)).controller!.text, isEmpty);
  });

  testWidgets('quoted cells can contain delimiters and newlines', (
    tester,
  ) async {
    final controller = _controller('a,b\n"multi\nline",x\n');
    await _pumpExpandedPanel(tester, controller);

    expect(find.text('multi\nline'), findsOneWidget);
    await _enterField(tester, 2, 'one line');
    await _tapApply(tester);

    expect(controller.text, 'a,b\none line,x\n');
  });

  testWidgets('field text survives IME composition keys', (tester) async {
    final controller = _controller('a,b\nc,d\n');
    await _pumpExpandedPanel(tester, controller);

    await tester.enterText(_field(0), 'x');
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();

    expect(tester.widget<TextField>(_field(0)).controller!.text, 'x');
  });

  testWidgets('labels render safely for cells with control characters', (
    tester,
  ) async {
    final controller = _controller('h\v,\x01\nv1,v2\n');
    await _pumpExpandedPanel(tester, controller);

    expect(_field(0), findsOneWidget);
    expect(find.textContaining('Row 1'), findsWidgets);
  });

  testWidgets('parse of an empty source shows the invalid message', (
    tester,
  ) async {
    final controller = _controller('');
    await _pumpExpandedPanel(tester, controller);

    expect(find.text(invalidMessage), findsOneWidget);
    expect(_field(0), findsNothing);
  });

  testWidgets('content follows its own text direction', (tester) async {
    const source = 'name,note\nمرحبا,hello\n';
    final controller = _controller(source);
    await _pumpExpandedPanel(tester, controller);

    // The source value reads right to left, its label stays left to right.
    expect(
      tester.widget<Text>(find.text('مرحبا')).textDirection,
      TextDirection.rtl,
    );
    expect(
      tester.widget<Text>(find.text('Row 1 · name')).textDirection,
      TextDirection.ltr,
    );

    // An empty field is neutral; it follows what is typed into it.
    expect(
      tester.widget<TextField>(_field(2)).textDirection,
      TextDirection.ltr,
    );
    await _enterField(tester, 2, 'شكرا');
    await tester.pump();
    expect(
      tester.widget<TextField>(_field(2)).textDirection,
      TextDirection.rtl,
    );
    await _enterField(tester, 2, 'thanks');
    await tester.pump();
    expect(
      tester.widget<TextField>(_field(2)).textDirection,
      TextDirection.ltr,
    );
  });

  testWidgets('values line up with the source segment ids', (tester) async {
    const source = 'a,b\nc,d\n';
    final segments = parseCsvStringSegments(source);
    final controller = _controller(source);
    await _pumpExpandedPanel(tester, controller);

    for (final cell in segments.values) {
      expect(_field(cell.id), findsOneWidget);
      expect(
        find.text(
          'Row ${cell.row} · ${cell.header ?? 'Column ${cell.column}'}',
        ),
        findsWidgets,
      );
    }
  });
}
