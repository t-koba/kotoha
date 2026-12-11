import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kotoha/main.dart';

/// OS autofill is disabled for every Kotoha user-content field.
///
/// Flutter's `TextField` defaults to `autofillHints: []`, which builds an
/// *enabled* [AutofillConfiguration]; only an explicit `null` disables it.
/// This test inspects the effective
/// `EditableTextState.textInputConfiguration.autofillConfiguration.enabled`
/// for every named field and scans all active TextFields after opening the
/// workspace panels (not just the declarative property).
void main() {
  testWidgets('user-content fields disable OS autofill', (tester) async {
    tester.binding.platformDispatcher.localesTestValue = [const Locale('en')];
    addTearDown(tester.binding.platformDispatcher.clearLocalesTestValue);
    tester.view.physicalSize = const Size(1200, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(const KotohaApp());
    await tester.pumpAndSettle();

    void expectAutofillDisabled(ValueKey<String> key) {
      final field = find.byKey(key);
      expect(field, findsOneWidget, reason: 'field ${key.value}');
      // Declarative opt-out: explicit null, not the `[]` default.
      expect(
        tester.widget<TextField>(field).autofillHints,
        isNull,
        reason: '${key.value} must set autofillHints: null',
      );
      final editable = find.descendant(
        of: field,
        matching: find.byType(EditableText),
      );
      expect(editable, findsOneWidget, reason: 'editable ${key.value}');
      // Effective configuration sent to the platform.
      expect(
        tester
            .state<EditableTextState>(editable)
            .textInputConfiguration
            .autofillConfiguration
            .enabled,
        isFalse,
        reason: '${key.value} must disable OS autofill',
      );
    }

    Future<void> revealAndCheck(ValueKey<String> key) async {
      await tester.ensureVisible(find.byKey(key));
      await tester.pumpAndSettle();
      expectAutofillDisabled(key);
    }

    // Document content, language, and outline-search fields.
    expectAutofillDisabled(const ValueKey<String>('source-language'));
    expectAutofillDisabled(const ValueKey<String>('source-text'));
    expectAutofillDisabled(const ValueKey<String>('target-language-0'));
    expectAutofillDisabled(const ValueKey<String>('translation-text-0'));
    await revealAndCheck(const ValueKey<String>('document-outline-search'));

    // IME personalization is independent of autofill: typing still works.
    await tester.enterText(
      find.byKey(const ValueKey<String>('document-outline-search')),
      'heading',
    );
    await tester.pump();
    expect(
      tester
          .widget<TextField>(
            find.byKey(const ValueKey<String>('document-outline-search')),
          )
          .controller!
          .text,
      'heading',
    );

    // Find/replace panel fields.
    await tester.ensureVisible(
      find.byKey(const ValueKey<String>('find-replace-toggle')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey<String>('find-replace-toggle')));
    await tester.pumpAndSettle();
    expectAutofillDisabled(const ValueKey<String>('find-query'));
    expectAutofillDisabled(const ValueKey<String>('find-replacement'));

    // Structured-JSON value fields need valid JSON source and an expanded
    // panel.
    await tester.enterText(
      find.byKey(const ValueKey<String>('source-text')),
      '{"a":"x"}',
    );
    await tester.pumpAndSettle();
    await tester.ensureVisible(
      find.byKey(const ValueKey<String>('structured-json-panel')),
    );
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const ValueKey<String>('structured-json-panel')),
    );
    await tester.pumpAndSettle();
    expectAutofillDisabled(const ValueKey<String>('structured-json-field-0'));

    // Cover every field currently mounted by the exercised workspace. This
    // catches new visible fields even if their key is not listed above.
    for (final element in find.byType(TextField).evaluate()) {
      final field = element.widget as TextField;
      final fieldFinder = find.byWidget(field);
      final editable = find.descendant(
        of: fieldFinder,
        matching: find.byType(EditableText),
      );
      expect(editable, findsOneWidget, reason: '${field.key} editable');
      expect(
        tester
            .state<EditableTextState>(editable)
            .textInputConfiguration
            .autofillConfiguration
            .enabled,
        isFalse,
        reason: '${field.key} must disable OS autofill',
      );
    }
  });
}
