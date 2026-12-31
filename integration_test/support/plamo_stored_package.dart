import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kotoha/android_local_translation.dart';
import 'package:kotoha/l10n/app_localizations.dart';
import 'package:kotoha/local_translation.dart';
import 'package:kotoha/main.dart';
import 'package:kotoha/model_package_android.dart';
import 'package:kotoha/model_terms_import.dart';
import 'package:kotoha/workspace_draft_store.dart';

Future<ModelPackageIdentity> uniqueStoredUserLocalPlamoIdentity() async {
  var count = 0;
  ModelPackageIdentity? match;
  String? after;
  while (true) {
    final page = await AndroidPackageReader.listStored(
      afterManifestDigest: after,
    );
    for (final identity in page.items) {
      if (identity.modelId == 'plamo-3-translate-0.8b' &&
          identity.provenance == ModelPackageProvenance.userLocal &&
          identity.signatureSha256 == null) {
        count++;
        match = identity;
      }
    }
    if (!page.hasMore) break;
    after = page.items.last.manifestDigest;
  }
  if (count != 1 || match == null) {
    throw StateError('The stored user-local PLaMo package is not unique.');
  }
  return match;
}

/// Exercise the same offline review and permission controls after restart as
/// a user without the original folder. Opt into the pinned local policy.
Future<void> activateStoredPlamo(
  WidgetTester tester,
  ModelPackageIdentity package, {
  WorkspaceDraftStore? draftStore,
}) async {
  final runtimeSupported = await AndroidLocalTranslation.isSupported();
  if (!runtimeSupported) {
    throw StateError('The API-35 64-bit translation runtime is unavailable.');
  }
  final session = ModelSession();
  await tester.pumpWidget(
    MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      locale: const Locale('en'),
      home: TextWorkspacePage(
        onLocaleChanged: (_) {},
        trustedModelManifestKeysJson: '[]',
        modelSession: session,
        draftStore: draftStore,
        promptPolicy: appPromptPolicyForPlatform(
          isWeb: false,
          isAndroid: true,
          androidLocalTranslationSupported: runtimeSupported,
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  Future<void> tap(Finder finder) async {
    await tester.ensureVisible(finder);
    await tester.pumpAndSettle();
    await tester.tap(finder);
    await tester.pumpAndSettle();
  }

  await tap(find.byKey(const ValueKey('stored-model-packages')));
  final strings = AppLocalizations.of(
    tester.element(find.byType(TextWorkspacePage)),
  )!;
  await tap(find.text(strings.reviewStoredModel));
  // Stored metadata is fetched across the native channel before review.
  final accept = find.byKey(const ValueKey('accept-model-terms'));
  final deadline = tester.binding.clock.fromNowBy(const Duration(seconds: 30));
  while (accept.evaluate().isEmpty) {
    if (tester.binding.clock.now().isAfter(deadline) ||
        find.text(strings.modelPackageFailure).evaluate().isNotEmpty) {
      fail('Stored review failed.');
    }
    await tester.pump(const Duration(milliseconds: 100));
  }
  await tester.pumpAndSettle();
  expect(find.text(strings.modelUserLocalProvenance), findsOneWidget);
  expect(find.text(strings.modelAllTermsVerified(2)), findsOneWidget);
  expect(session.authorization, isNull);
  await tap(accept);
  expect(session.authorization?.identity, package);
  expect(session.registry.activeId, package.manifestDigest);
  expect(session.runtimeTranslationAllowed, isFalse);
  await tap(find.byKey(const ValueKey('allow-model-runtime-use')));
  await tap(find.byKey(const ValueKey('confirm-model-runtime-use')));
  expect(session.runtimeTranslationAllowed, isTrue);
}
