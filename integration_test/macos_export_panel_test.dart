import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:kotoha/main.dart' show KotohaApp;

// XCUI operates the native panel. Keep Flutter setup and result checks here
// so they don't require VoiceOver to expose the lazy workspace to XCTest.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets('native Cancel preserves the translation without writing', (
    tester,
  ) async {
    final marker = File(Platform.environment['KOTOHA_CANCEL_RESULT']!);
    await marker.writeAsString('started');
    var wrote = false;
    await tester.pumpWidget(
      KotohaApp(
        exportText: (_, _, _) async {
          wrote = true;
        },
      ),
    );
    await tester.pumpAndSettle();
    const draft = 'macOS panel probe';
    final field = find.byKey(const ValueKey('translation-text-0'));
    await tester.ensureVisible(field);
    await tester.enterText(field, draft);
    await tester.pumpAndSettle();
    final button = find.byKey(const ValueKey('export-translation-0'));
    final export =
        tester.widget<IconButton>(button).onPressed as Future<void> Function();
    expect(tester.widget<TextField>(field).controller!.text, draft);
    await marker.writeAsString('exporting');
    await export();
    await tester.pumpAndSettle();
    expect(wrote, isFalse);
    expect(find.byType(SnackBar), findsNothing);
    expect(tester.widget<TextField>(field).controller!.text, draft);
    await marker.writeAsString('cancelled');
  });
}
