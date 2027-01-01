import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kotoha/l10n/app_localizations.dart';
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

/// Exercise stored-package review and runtime consent through normal app
/// startup, including the asynchronous Android capability probe.
Future<void> activateStoredPlamo(
  WidgetTester tester,
  ModelPackageIdentity package, {
  WorkspaceDraftStore? draftStore,
}) async {
  await tester.pumpWidget(KotohaApp(draftStore: draftStore));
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
  final reviewDeadline = tester.binding.clock.fromNowBy(
    const Duration(seconds: 30),
  );
  while (accept.evaluate().isEmpty) {
    if (tester.binding.clock.now().isAfter(reviewDeadline) ||
        find.text(strings.modelPackageFailure).evaluate().isNotEmpty) {
      fail('Stored review failed.');
    }
    await tester.pump(const Duration(milliseconds: 100));
  }
  await tester.pumpAndSettle();
  expect(find.text(strings.modelUserLocalProvenance), findsOneWidget);
  expect(find.text(strings.modelAllTermsVerified(2)), findsOneWidget);
  await tap(accept);

  // This action is exposed only after KotohaApp has handed its successful
  // Android runtime probe to the workspace and the stored package is active.
  final allowRuntimeUse = find.byKey(const ValueKey('allow-model-runtime-use'));
  final capabilityDeadline = tester.binding.clock.fromNowBy(
    const Duration(seconds: 30),
  );
  while (allowRuntimeUse.evaluate().isEmpty ||
      tester.widget<OutlinedButton>(allowRuntimeUse).onPressed == null) {
    if (tester.binding.clock.now().isAfter(capabilityDeadline)) {
      fail('App startup did not enable the supported local PLaMo route.');
    }
    await tester.pump(const Duration(milliseconds: 100));
  }
  expect(
    find.text(strings.modelSessionActive(package.modelId)),
    findsOneWidget,
  );
  expect(find.byKey(const ValueKey('model-binding-active')), findsOneWidget);
  await tap(allowRuntimeUse);
  await tap(find.byKey(const ValueKey('confirm-model-runtime-use')));
  expect(
    find.byKey(const ValueKey('model-runtime-use-active')),
    findsOneWidget,
  );
}
