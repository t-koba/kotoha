import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:kotoha/model_package_android.dart';
import 'package:path_provider/path_provider.dart';

import 'support/plamo_stored_package.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('user-local PLaMo translates through the app route', (
    WidgetTester tester,
  ) async {
    if (!Platform.isAndroid) fail('This evidence test requires Android.');

    final storedIdentity = await uniqueStoredUserLocalPlamoIdentity();
    final manifestDigest = storedIdentity.manifestDigest;
    var routeSucceeded = false;
    try {
      await activateStoredPlamo(tester, storedIdentity);
      await tester.enterText(
        find.byKey(const ValueKey<String>('source-language')),
        'en',
      );
      await tester.enterText(
        find.byKey(const ValueKey<String>('source-text')),
        'Hello, world.',
      );
      await tester.enterText(
        find.byKey(const ValueKey<String>('target-language-0')),
        'ja',
      );
      await tester.pumpAndSettle();

      final outputFinder = find.byKey(
        const ValueKey<String>('translation-text-0'),
      );
      await tester.ensureVisible(outputFinder);
      final outputController = tester
          .widget<TextField>(outputFinder)
          .controller!;
      final latency = Stopwatch();
      final outputReady = Completer<String>();
      void observeOutput() {
        final value = outputController.text;
        if (!outputReady.isCompleted && value.trim().isNotEmpty) {
          latency.stop();
          outputReady.complete(value);
        }
      }

      outputController.addListener(observeOutput);
      try {
        final translateButton = find.byKey(
          const ValueKey<String>('translate-on-device-0'),
        );
        await tester.ensureVisible(translateButton);
        final button = tester.widget<IconButton>(translateButton);
        if (button.onPressed == null) {
          fail('The authorized workspace translate action is unavailable.');
        }
        final peakBefore = ProcessInfo.maxRss;
        latency.start();
        await tester.tap(translateButton);
        await tester.pump();
        final output = await tester.runAsync(
          () => outputReady.future.timeout(const Duration(minutes: 10)),
        );
        if (output == null) fail('Workspace translation did not complete.');
        final peakAfter = ProcessInfo.maxRss;
        final hasJapaneseOutput =
            output.trim().isNotEmpty &&
            RegExp(r'[\u3040-\u30ff\u3400-\u9fff]').hasMatch(output);
        if (!hasJapaneseOutput) {
          fail('The workspace returned no Japanese text.');
        }
        await tester.pump();
        await tester.ensureVisible(outputFinder);
        await tester.enterText(outputFinder, 'edited translation');
        await tester.pump();
        if (outputController.text != 'edited translation') {
          fail('The workspace translation result was not editable.');
        }
        // Process lifetime high-water marks, including Flutter and test code.
        if (peakBefore <= 0 || peakAfter < peakBefore) {
          fail('Android process peak RSS unavailable or inconsistent.');
        }
        final support = await getApplicationSupportDirectory();
        await File('${support.path}/plamo-workspace-metrics').writeAsString(
          '$peakBefore,$peakAfter,${latency.elapsedMilliseconds}',
        );
      } finally {
        outputController.removeListener(observeOutput);
      }

      routeSucceeded = true;
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      var deleted = false;
      try {
        deleted = await AndroidPackageReader.deleteStored(manifestDigest);
      } catch (_) {
        // Preserve the primary route failure; the CI emulator is disposable.
      }
      if (routeSucceeded && !deleted) {
        fail('The temporary local test package was not removed.');
      }
    }
  });
}
