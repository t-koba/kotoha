import 'package:flutter/services.dart';

import 'model_file_integrity.dart';
import 'model_terms_import.dart';

/// Bounded review metadata from a temporary read-only SAF selection or an
/// app-private copy. Stored reads do not use SAF. Model files never enter Dart.
class AndroidPackageReader implements PackageReader {
  const AndroidPackageReader({this.storedManifestDigest});

  static const _channel = MethodChannel(ModelFileIntegrity.channelName);
  final String? storedManifestDigest;

  @override
  Future<Uint8List?> readDirectoryFile(String relativePath, int maxBytes) {
    final digest = storedManifestDigest;
    return _channel.invokeMethod<Uint8List>(
      digest == null ? 'readFile' : 'readStoredFile',
      {'manifestDigest': ?digest, 'path': relativePath, 'maxBytes': maxBytes},
    );
  }

  static Future<void> release() async => _channel.invokeMethod<void>('release');
  static Future<bool> select() async =>
      await _channel.invokeMethod<bool>('selectDirectory') ?? false;

  /// Stores only an explicitly accepted session authorization.
  ///
  /// A merely verified review without acceptance cannot be stored: the
  /// parameter type seals the acceptance boundary.
  static Future<bool> store(
    EphemeralModelAuthorization authorization,
    ModelFileIntegrityPolicy policy,
  ) async {
    if (!policy.isValid) return false;
    return await _channel.invokeMethod<bool>('storePackage', {
          'manifestDigest': authorization.manifestDigest,
          'signatureSha256': authorization.signatureSha256,
          'modelId': authorization.modelId,
          'termsDigest': authorization.termsDigest,
          'files': authorization.allDeclaredFiles
              .map((file) => file.toPlatformArguments())
              .toList(),
          'maxFiles': policy.maxFiles,
          'maxFileBytes': policy.maxFileBytes,
          'maxTotalBytes': policy.maxTotalBytes,
        }) ??
        false;
  }

  // Native listStored sorts by digest and returns up to this many rows.
  static const storedPageSize = 64;

  static Future<List<ModelPackageIdentity>> listStored({
    String? afterManifestDigest,
  }) async {
    const invalid = FormatException('Invalid stored package list');
    final rows = await _channel.invokeListMethod<Map<Object?, Object?>>(
      'listStored',
      afterManifestDigest == null
          ? null
          : {'afterManifestDigest': afterManifestDigest},
    );
    if (rows == null || rows.length > storedPageSize) throw invalid;
    final page = <ModelPackageIdentity>[];
    var lastDigest = afterManifestDigest ?? '';
    for (final row in rows) {
      final manifest = row['manifestDigest'];
      final signature = row['signatureSha256'];
      final terms = row['termsDigest'];
      final modelId = row['modelId'];
      if (manifest is! String ||
          signature is! String ||
          terms is! String ||
          modelId is! String ||
          !_digest.hasMatch(manifest) ||
          !_digest.hasMatch(signature) ||
          !_digest.hasMatch(terms) ||
          !_modelId.hasMatch(modelId) ||
          manifest.compareTo(lastDigest) <= 0) {
        throw invalid;
      }
      page.add((
        manifestDigest: manifest,
        termsDigest: terms,
        signatureSha256: signature,
        modelId: modelId,
      ));
      lastDigest = manifest;
    }
    return List.unmodifiable(page);
  }

  static final _digest = RegExp(r'^[a-f0-9]{64}$');
  static final _modelId = RegExp(r'^[a-z][a-z0-9._-]*$');

  static Future<bool> deleteStored(String manifestDigest) async =>
      await _channel.invokeMethod<bool>('deleteStored', {
        'manifestDigest': manifestDigest,
      }) ??
      false;
}
