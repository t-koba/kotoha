import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:kotoha/main.dart';
import 'package:kotoha/model_package_android.dart';
import 'package:kotoha/model_terms_import.dart';

Future<int> _matchingStoredPackages(VerifiedTerms review) async {
  var count = 0;
  String? after;
  while (true) {
    final page = await AndroidPackageReader.listStored(
      afterManifestDigest: after,
    );
    count += page.items.where((package) => package == review.identity).length;
    if (!page.hasMore) return count;
    after = page.items.last.manifestDigest;
  }
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('user-local PLaMo import becomes active without inference', (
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
    ModelSession? session;
    var handoffSucceeded = false;
    try {
      final review = await importer.verifyStoredUserLocalPlamo(reader);
      final storedMatchCount = await _matchingStoredPackages(review);
      if (storedMatchCount != 1) {
        fail(
          'The native-verified user-local package is not stored exactly once.',
        );
      }

      var termsAccepted = false;
      final authorization = await importer.runUserLocalPlamo(
        reader,
        (files) async {
          // The preceding native store test verified and copied these exact
          // declared weight bytes. They never enter Dart in this handoff.
          return storedMatchCount == 1 &&
              files.length == 1 &&
              files.single.path == 'plamo-3-translate-0.8b-Q4_K_M.gguf' &&
              files.single.sizeBytes == 573126848 &&
              files.single.sha256 ==
                  '70891ec70dc7ab4205745a38307867c2881b99239f20327927633abfe4bc9ec6';
        },
        (terms) async {
          if (terms.identity != review.identity ||
              terms.modelId != 'plamo-3-translate-0.8b' ||
              terms.verifiedTermsFileCount != 2 ||
              terms.provenance != ModelPackageProvenance.userLocal ||
              terms.signatureSha256 != null) {
            return false;
          }
          termsAccepted = true;
          return true;
        },
      );
      if (authorization == null || !termsAccepted) {
        fail('The user-local terms were not explicitly accepted.');
      }
      if (authorization.identity != review.identity) {
        fail('The accepted authorization differs from the stored package.');
      }

      session = ModelSession()
        ..authorization = authorization
        ..registry.install(authorization)
        ..registry.activate(authorization.manifestDigest);
      session.grantRuntimeTranslationUse(DateTime.now().toUtc());
      if (session.registry.activeId != authorization.manifestDigest ||
          !session.runtimeTranslationAllowed) {
        fail('The exact user-local package did not become active.');
      }
      await tester.pump();
      handoffSucceeded = true;
    } finally {
      session?.dispose();
      var deleted = false;
      try {
        deleted = await AndroidPackageReader.deleteStored(manifestDigest);
      } catch (_) {
        // Keep a primary terms/activation failure; the emulator is disposable.
      }
      if (handoffSucceeded && !deleted) {
        fail('The temporary user-local test package was not removed.');
      }
    }
  });
}
