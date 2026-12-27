import 'package:flutter/services.dart';

import 'model_file_integrity.dart';
import 'model_terms_import.dart';

/// Reads bounded terms files from the current temporary SAF folder selection.
/// The native side streams only the requested file; large weights are verified
/// and copied there without entering Dart.
class AndroidSelectedPackageReader implements PackageReader {
  const AndroidSelectedPackageReader();

  static const _channel = MethodChannel(ModelFileIntegrity.channelName);

  @override
  Future<Uint8List?> readDirectoryFile(String relativePath, int maxBytes) =>
      _channel.invokeMethod<Uint8List>('readSelectedFile', {
        'path': relativePath,
        'maxBytes': maxBytes,
      });
}

/// Bounded review metadata from a temporary SAF selection used only for reading or an
/// app-private copy. Stored reads do not use SAF. Model files never enter Dart.
final class StoredModelPage {
  const StoredModelPage({required this.items, required this.hasMore});

  final List<ModelPackageIdentity> items;
  final bool hasMore;
}

class AndroidPackageReader implements PackageReader {
  const AndroidPackageReader({this.storedManifestDigest});

  static const _channel = MethodChannel(ModelFileIntegrity.channelName);
  static const unsupportedStoreFormatErrorCode = 'unsupported_store_format';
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
    if (!policy.allowsFiles(authorization.allDeclaredFiles)) return false;
    final signature = authorization.signatureSha256;
    final localManifest = authorization.localManifestBytes;
    if ((authorization.provenance == ModelPackageProvenance.deploymentSigned) !=
            (signature != null) ||
        (authorization.provenance == ModelPackageProvenance.userLocal) !=
            (localManifest != null)) {
      return false;
    }
    return await _channel.invokeMethod<bool>('storePackage', {
          'manifestDigest': authorization.manifestDigest,
          'signatureSha256': ?signature,
          'provenance': authorization.provenance.wireValue,
          'manifestBytes': ?localManifest,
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

  // Native keyset pagination returns at most this many metadata rows and an
  // explicit hasMore flag from one indexed look-ahead query.
  static const storedPageSize = 64;

  static Future<StoredModelPage> listStored({
    String? afterManifestDigest,
  }) async {
    const invalid = FormatException('Invalid stored package list');
    if (afterManifestDigest != null && !_digest.hasMatch(afterManifestDigest)) {
      throw invalid;
    }
    final response = await _channel.invokeMapMethod<String, Object?>(
      'listStored',
      afterManifestDigest == null
          ? null
          : {'afterManifestDigest': afterManifestDigest},
    );
    final rows = response?['items'];
    final hasMore = response?['hasMore'];
    if (response == null ||
        response.keys.toSet().difference({'items', 'hasMore'}).isNotEmpty ||
        response.length != 2 ||
        rows is! List ||
        rows.length > storedPageSize ||
        hasMore is! bool ||
        (hasMore && rows.isEmpty)) {
      throw invalid;
    }
    final page = <ModelPackageIdentity>[];
    var lastDigest = afterManifestDigest ?? '';
    for (final value in rows) {
      if (value is! Map<Object?, Object?> ||
          value.length != 5 ||
          value.keys.toSet().difference({
            'manifestDigest',
            'signatureSha256',
            'termsDigest',
            'provenance',
            'modelId',
          }).isNotEmpty) {
        throw invalid;
      }
      final row = value;
      final manifest = row['manifestDigest'];
      final signature = row['signatureSha256'];
      final terms = row['termsDigest'];
      final provenanceValue = row['provenance'];
      final provenance = ModelPackageProvenance.fromWire(
        provenanceValue is String ? provenanceValue : null,
      );
      final modelId = row['modelId'];
      if (manifest is! String ||
          (signature != null && signature is! String) ||
          terms is! String ||
          provenance == null ||
          modelId is! String ||
          !_digest.hasMatch(manifest) ||
          !_digest.hasMatch(terms) ||
          !_modelId.hasMatch(modelId) ||
          manifest.compareTo(lastDigest) <= 0 ||
          (provenance == ModelPackageProvenance.deploymentSigned &&
              (signature is! String || !_digest.hasMatch(signature))) ||
          (provenance == ModelPackageProvenance.userLocal &&
              signature != null)) {
        throw invalid;
      }
      page.add((
        manifestDigest: manifest,
        termsDigest: terms,
        signatureSha256: signature as String?,
        provenance: provenance,
        modelId: modelId,
      ));
      lastDigest = manifest;
    }
    return StoredModelPage(items: List.unmodifiable(page), hasMore: hasMore);
  }

  static final _digest = RegExp(r'^[a-f0-9]{64}$');
  static final _modelId = RegExp(r'^[a-z][a-z0-9._-]*$');

  static Future<bool> deleteStored(String manifestDigest) async =>
      await _channel.invokeMethod<bool>('deleteStored', {
        'manifestDigest': manifestDigest,
      }) ??
      false;
}
