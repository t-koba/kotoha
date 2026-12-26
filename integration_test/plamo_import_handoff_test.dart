import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:kotoha/model_package_android.dart';

import 'support/plamo_stored_package.dart';

// The workflow passes the digest of the exact local manifest staged for import.
const _expectedCopiedManifestDigest = String.fromEnvironment(
  'KOTOHA_PLAMO_EXPECTED_MANIFEST_SHA256',
);

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('user-local PLaMo import becomes active without inference', (
    WidgetTester tester,
  ) async {
    if (!Platform.isAndroid) fail('This evidence test requires Android.');

    final storedIdentity = await uniqueStoredUserLocalPlamoIdentity();
    if (!RegExp(r'^[a-f0-9]{64}$').hasMatch(_expectedCopiedManifestDigest) ||
        storedIdentity.manifestDigest != _expectedCopiedManifestDigest) {
      fail('The stored user-local package does not match the copied manifest.');
    }
    final manifestDigest = storedIdentity.manifestDigest;
    var handoffSucceeded = false;
    try {
      await activateStoredPlamo(tester, storedIdentity);
      handoffSucceeded = true;
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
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
