import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kotoha/l10n/app_localizations.dart';
import 'package:kotoha/structured_xml_panel.dart';

Finder _field(int index) =>
    find.byKey(ValueKey<String>('structured-xml-field-$index'));

Finder _panel() => find.byKey(const ValueKey<String>('structured-xml-panel'));

Finder _applyButton() =>
    find.byKey(const ValueKey<String>('structured-xml-apply'));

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

Widget _panelFor(TextEditingController controller, {int sourceRevision = 0}) =>
    MaterialApp(
      locale: const Locale('en'),
      supportedLocales: AppLocalizations.supportedLocales,
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      home: Scaffold(
        body: SingleChildScrollView(
          child: StructuredXmlPanel(
            controller: controller,
            sourceRevision: sourceRevision,
          ),
        ),
      ),
    );

Future<void> _pumpExpandedPanel(
  WidgetTester tester,
  TextEditingController controller,
) async {
  await tester.binding.setSurfaceSize(const Size(800, 1600));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.pumpWidget(_panelFor(controller));
  await tester.tap(_panel());
  await tester.pumpAndSettle();
}

void main() {
  const title = 'XML values';
  const invalidMessage =
      'The source is not well-formed XML. Fix the markup before editing '
      'values.';

  testWidgets('panel starts collapsed and exposes structured-xml-panel', (
    tester,
  ) async {
    final controller = _controller('<r><v>hello</v></r>');
    await tester.pumpWidget(_panelFor(controller));

    final panel = _panel();
    expect(panel, findsOneWidget);
    expect(tester.widget<ExpansionTile>(panel).initiallyExpanded, isFalse);
    expect(find.text(title), findsOneWidget);
    expect(_field(0), findsNothing);
  });

  testWidgets('lists decoded values with their element paths', (tester) async {
    final controller = _controller(
      '<catalog><item id="a1"><name>A&amp;B</name></item></catalog>',
    );
    await _pumpExpandedPanel(tester, controller);

    expect(find.text('2 values found.'), findsOneWidget);
    expect(find.text('catalog/item@id'), findsOneWidget);
    expect(find.text('catalog/item/name'), findsOneWidget);
    expect(find.text('A&B'), findsOneWidget);
  });

  testWidgets('applying a text translation escapes markup in place', (
    tester,
  ) async {
    final controller = _controller('<r><v>hello</v><v>other</v></r>');
    await _pumpExpandedPanel(tester, controller);

    await _enterField(tester, 0, 'A & B <tag>');
    await _tapApply(tester);

    expect(controller.text, '<r><v>A &amp; B &lt;tag&gt;</v><v>other</v></r>');
  });

  testWidgets('attribute translations escape only their own quote', (
    tester,
  ) async {
    final controller = _controller('<r a="one" b=\'two\'/>');
    await _pumpExpandedPanel(tester, controller);

    await _enterField(tester, 0, '&<"\'');
    await _enterField(tester, 1, '&<"\'');
    await _tapApply(tester);

    expect(
      controller.text,
      '<r a="&amp;&lt;&quot;\'" b=\'&amp;&lt;"&apos;\'/>',
    );
  });

  testWidgets('an unwritable translation reports a notice and keeps source', (
    tester,
  ) async {
    final controller = _controller('<r><v>hello</v></r>');
    await _pumpExpandedPanel(tester, controller);

    await _enterField(tester, 0, 'bad\u000B');
    await _tapApply(tester);

    expect(controller.text, '<r><v>hello</v></r>');
    expect(
      find.text(
        'This text cannot be written back to the document. Remove characters '
        'the format cannot represent and try again.',
      ),
      findsOneWidget,
    );
  });

  testWidgets('malformed XML shows the invalid message and no fields', (
    tester,
  ) async {
    final controller = _controller('<r><v></r>');
    await _pumpExpandedPanel(tester, controller);

    expect(find.text(invalidMessage), findsOneWidget);
    expect(_field(0), findsNothing);
    expect(_applyButton(), findsNothing);
  });

  testWidgets('too many values shows the bounded message without fields', (
    tester,
  ) async {
    final entries = List.generate(201, (index) => '<v>value$index</v>').join();
    final controller = _controller('<r>$entries</r>');
    await _pumpExpandedPanel(tester, controller);

    expect(
      find.text(
        'This XML has too many values to edit here. Shorten the source '
        'before editing values.',
      ),
      findsOneWidget,
    );
    expect(_field(0), findsNothing);
  });

  testWidgets('formatting edits keep pending fields', (tester) async {
    final controller = _controller('<r><v>a</v></r>');
    await _pumpExpandedPanel(tester, controller);

    await _enterField(tester, 0, 'pending');
    // Reindenting changes no value, so the field keeps its pending text.
    controller.text = '<r>\n  <v>a</v>\n</r>';
    await tester.pumpAndSettle();

    expect(tester.widget<TextField>(_field(0)).controller!.text, 'pending');
  });

  testWidgets('a replaced source document discards pending fields', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(800, 1600));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final controller = _controller('<r><v>a</v></r>');
    await tester.pumpWidget(_panelFor(controller));
    await tester.tap(_panel());
    await tester.pumpAndSettle();

    await _enterField(tester, 0, 'pending');
    await tester.pumpWidget(_panelFor(controller, sourceRevision: 1));
    await tester.tap(_panel());
    await tester.pumpAndSettle();

    expect(tester.widget<TextField>(_field(0)).controller!.text, isEmpty);
  });
}
