import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:kotoha/l10n/app_localizations.dart';
import 'package:kotoha/main.dart';
import 'package:kotoha/model_package_android.dart';
import 'package:kotoha/model_terms_import.dart';
import 'package:kotoha/src/translation_prompting.dart';

Future<int> _storedMatchCount(VerifiedTerms review) async {
  var count = 0;
  String? after;
  while (true) {
    final page = await AndroidPackageReader.listStored(
      afterManifestDigest: after,
    );
    count += page.items.where((package) {
      return package.manifestDigest == review.manifestDigest &&
          package.termsDigest == review.termsDigest &&
          package.modelId == review.modelId &&
          package.provenance == ModelPackageProvenance.userLocal &&
          package.signatureSha256 == null;
    }).length;
    if (!page.hasMore) return count;
    after = page.items.last.manifestDigest;
  }
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('user-local PLaMo translates through the app route', (
    WidgetTester tester,
  ) async {
    if (!Platform.isAndroid) fail('This evidence test requires Android.');

    final candidates = <String>[];
    String? after;
    while (true) {
      final page = await AndroidPackageReader.listStored(
        afterManifestDigest: after,
      );
      for (final package in page.items) {
        if (package.modelId == 'plamo-3-translate-0.8b' &&
            package.provenance == ModelPackageProvenance.userLocal &&
            package.signatureSha256 == null) {
          candidates.add(package.manifestDigest);
        }
      }
      if (!page.hasMore) break;
      after = page.items.last.manifestDigest;
    }
    if (candidates.length != 1) {
      fail('The stored user-local PLaMo package is not unique.');
    }
    final manifestDigest = candidates.single;
    final reader = AndroidPackageReader(storedManifestDigest: manifestDigest);
    const importer = ModelTermsImport();
    final review = await importer.verifyStoredUserLocalPlamo(reader);
    final storedMatchCount = await _storedMatchCount(review);
    if (storedMatchCount != 1) {
      fail('The verified user-local package is not stored exactly once.');
    }

    var routeSucceeded = false;
    try {
      final authorization = await importer.runUserLocalPlamo(reader, (
        files,
      ) async {
        // The native test immediately before this one stored the same
        // manifest through ModelPackageStore, which streamed and checked the
        // weight digest. The real runtime lease checks it again; the model
        // bytes never enter Dart in this route test.
        return files.length == review.declaredFiles.length &&
            storedMatchCount == 1;
      }, (_) async => true);
      if (authorization == null) fail('The test terms acceptance was refused.');

      final now = DateTime.now().toUtc();
      final session = ModelSession()
        ..authorization = authorization
        ..registry.install(authorization)
        ..registry.activate(authorization.manifestDigest);
      session.grantRuntimeTranslationUse(now);
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          locale: const Locale('en'),
          home: TextWorkspacePage(
            onLocaleChanged: (_) {},
            trustedModelManifestKeysJson: '',
            modelSession: session,
            promptingByModelId: {authorization.modelId: const PlamoPrompting()},
          ),
        ),
      );
      await tester.pumpAndSettle();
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
      final outputReady = Completer<String>();
      void observeOutput() {
        final value = outputController.text;
        if (!outputReady.isCompleted && value.trim().isNotEmpty) {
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
        await tester.tap(translateButton);
        await tester.pump();
        final output = await tester.runAsync(
          () => outputReady.future.timeout(const Duration(minutes: 10)),
        );
        if (output == null) fail('Workspace translation did not complete.');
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
      } finally {
        outputController.removeListener(observeOutput);
      }

      routeSucceeded = true;
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      var deleted = false;
      try {
        deleted = await AndroidPackageReader.deleteStored(
          review.manifestDigest,
        );
      } catch (_) {
        // Preserve the primary route failure; the CI emulator is disposable.
      }
      if (routeSucceeded && !deleted) {
        fail('The temporary local test package was not removed.');
      }
    }
  });
}
