import 'package:kotoha/model_package_android.dart';
import 'package:kotoha/model_terms_import.dart';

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

Future<int> storedIdentityMatchCount(ModelPackageIdentity identity) async {
  var count = 0;
  String? after;
  while (true) {
    final page = await AndroidPackageReader.listStored(
      afterManifestDigest: after,
    );
    count += page.items.where((stored) => stored == identity).length;
    if (!page.hasMore) return count;
    after = page.items.last.manifestDigest;
  }
}
