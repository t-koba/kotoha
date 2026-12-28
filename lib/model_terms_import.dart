import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:sodium/sodium.dart';

import 'language_roles.dart';
import 'model_capabilities.dart';
import 'unique_json.dart';

/// Largest byte count representable by a signed 64-bit JSON integer.
const int _maxByteCount = 0x7fffffffffffffff;

const _manifestPath = 'model_manifest.json';
const _manifestSignaturePath = 'model_manifest.sig';
// Size of an Ed25519 detached signature, not a deployment policy.
const _manifestSignatureBytes = 64;

// Scoped model-package path bounds: total printable-ASCII bytes, bytes per
// slash-separated component, and component count. Printable ASCII paths make
// String length equal byte length; enforced before traversal or storage.
const int _maxPathBytes = 1024;
const int _maxPathComponentBytes = 255;
const int _maxPathComponents = 32;

/// Metadata-only, read-in-place package access. Implementations must never follow
/// paths outside the selected package root or persist provider permissions.
abstract interface class PackageReader {
  Future<Uint8List?> readDirectoryFile(String relativePath, int maxBytes);
}

/// A file declared in the manifest. Only metadata crosses the
/// platform boundary; the native side streams the bytes in place when asked.
final class DeclaredModelFile {
  const DeclaredModelFile({
    required this.path,
    required this.role,
    required this.sizeBytes,
    required this.sha256,
  });
  final String path, role, sha256;
  final int sizeBytes;

  Map<String, Object> toPlatformArguments() => {
    'path': path,
    'sizeBytes': sizeBytes,
    'sha256': sha256,
  };
}

/// Origin evidence for one package record. A user-local record is content
/// identified and explicitly accepted, but has no publisher-signature claim.
enum ModelPackageProvenance {
  deploymentSigned('deployment_signed'),
  userLocal('user_local');

  const ModelPackageProvenance(this.wireValue);

  final String wireValue;

  static ModelPackageProvenance? fromWire(String? value) {
    for (final provenance in values) {
      if (provenance.wireValue == value) return provenance;
    }
    return null;
  }
}

/// Exact content identity shared by a verified review and Android storage.
typedef ModelPackageIdentity = ({
  String manifestDigest,
  String termsDigest,
  String? signatureSha256,
  ModelPackageProvenance provenance,
  String modelId,
});

final class VerifiedTerms {
  VerifiedTerms._({
    required this.modelId,
    required this.modelName,
    required this.publisher,
    required this.documents,
    required this.verifiedTermsFileCount,
    required this.manifestDigest,
    required this.termsDigest,
    required this.signatureSha256,
    required this.provenance,
    required this.declaredFiles,
    required this.allDeclaredFiles,
    Uint8List? localManifestBytes,
    this.capabilities = DeclaredModelCapabilities.empty,
  }) : _localManifestBytes = localManifestBytes == null
           ? null
           : Uint8List.fromList(localManifestBytes);
  final String modelId, modelName, publisher;
  final List<TermsDocument> documents;
  final List<DeclaredModelFile> declaredFiles;

  /// Includes terms, in manifest order. The manifest and sidecar are implicit.
  final List<DeclaredModelFile> allDeclaredFiles;
  final int verifiedTermsFileCount;
  final String manifestDigest, termsDigest;
  final String? signatureSha256;
  final ModelPackageProvenance provenance;
  final Uint8List? _localManifestBytes;

  /// Exact locally generated declaration for a user-local package. A copy is
  /// returned so review code cannot mutate the bytes later sent to storage.
  Uint8List? get localManifestBytes => _localManifestBytes == null
      ? null
      : Uint8List.fromList(_localManifestBytes);

  ModelPackageIdentity get identity => (
    manifestDigest: manifestDigest,
    termsDigest: termsDigest,
    signatureSha256: signatureSha256,
    provenance: provenance,
    modelId: modelId,
  );

  /// Manifest-DECLARED capability snapshot from the reviewed manifest: not
  /// verified support, availability or quality. A matching digest or declared
  /// route proves nothing about origin or runtime capability.
  final DeclaredModelCapabilities capabilities;
}

class TermsDocument {
  const TermsDocument(
    this.id,
    this.text,
    this.usageRequirements,
    this.attributions,
    this.coveredFiles,
  );
  final String id, text;
  final List<String> usageRequirements, attributions;

  /// Validated package-relative paths in this entry's manifest order.
  final List<String> coveredFiles;
}

/// Issued only by [ModelTermsImport.run] after explicit acceptance. It does
/// not authorize an engine: this review has no runtime or weight-file reader.
/// Callers must hold it only in volatile state, clear it on a new, declined,
/// or failed review, and never persist it.
final class EphemeralModelAuthorization {
  // The importer builds the entire declaration snapshot from the validated
  // manifest and freezes it before showing it to the reviewer.
  EphemeralModelAuthorization._(VerifiedTerms acceptedReview)
    : identity = acceptedReview.identity,
      declaredFiles = acceptedReview.declaredFiles,
      allDeclaredFiles = acceptedReview.allDeclaredFiles,
      _localManifestBytes = acceptedReview.localManifestBytes,
      capabilities = acceptedReview.capabilities;

  final ModelPackageIdentity identity;
  String get manifestDigest => identity.manifestDigest;
  String get termsDigest => identity.termsDigest;
  String? get signatureSha256 => identity.signatureSha256;
  ModelPackageProvenance get provenance => identity.provenance;
  final Uint8List? _localManifestBytes;
  Uint8List? get localManifestBytes => _localManifestBytes == null
      ? null
      : Uint8List.fromList(_localManifestBytes);

  /// Exact id of the reviewed manifest. Consent is bound to this id, so a
  /// receipt scoped to another model can never cover this authorization.
  String get modelId => identity.modelId;

  /// Declared non-terms files, in manifest order. An integrity check is a
  /// separate explicit action; acceptance alone never opens these files.
  final List<DeclaredModelFile> declaredFiles;

  /// All declared files, including terms, in manifest order.
  final List<DeclaredModelFile> allDeclaredFiles;

  /// Manifest-DECLARED capabilities carried over from the accepted review.
  /// Declaration-only: never verified support, availability, licensing or
  /// runtime authorization. Retained in volatile state so declaration-level
  /// eligibility queries can be made without re-reading the package.
  final DeclaredModelCapabilities capabilities;
}

/// Strict terms-review contract.
///
/// Verifies the exact manifest bytes with deployment-owned Ed25519 keys,
/// then binds the signed publisher to the matching configured identity.
/// Validates the full `model_manifest.schema.json` structure used here
/// (required top-level keys with no extras, identifier patterns, executor,
/// tasks, resources including the storage total, and exact complete terms
/// coverage with unique term IDs), then verifies every declared terms file
/// by exact byte length and SHA-256 before invoking the reviewer.
///
/// Neither the signature nor the file hashes establish licensing or runtime
/// readiness. Review opens only the manifest, its signature, and terms files;
/// a separate explicit action is required to stream any declared non-terms file.
class ModelTermsImport {
  const ModelTermsImport({
    this.trustedKeysJson = '[]',
    this.maxManifestBytes = 1024 * 1024,
    this.maxTermsBytes = 1024 * 1024,
    this.maxTotalTermsBytes = 4 * 1024 * 1024,
  });
  final String trustedKeysJson;
  final int maxManifestBytes, maxTermsBytes, maxTotalTermsBytes;

  /// Whether this importer can review any publisher-signed package under its
  /// current trust configuration. Invalid and empty trust fail closed.
  bool get hasValidTrustConfiguration {
    try {
      _parseTrustedKeys(trustedKeysJson);
      return true;
    } on FormatException {
      return false;
    }
  }

  Future<EphemeralModelAuthorization?> run(
    PackageReader reader,
    Future<bool> Function(VerifiedTerms review) reviewer,
  ) async {
    final review = await verify(reader);
    if (!await reviewer(review)) return null;
    return EphemeralModelAuthorization._(review);
  }

  /// Verifies and explicitly accepts the pinned user-local PLaMo package.
  /// Callers must obtain separate consent before invoking this method because
  /// model bytes are streamed and hashed before terms acceptance. Only the
  /// bounded license texts enter Dart. A local record carries no signature.
  Future<EphemeralModelAuthorization?> runUserLocalPlamo(
    PackageReader reader,
    Future<bool> Function(List<DeclaredModelFile> files) verifyModelFiles,
    Future<bool> Function(VerifiedTerms review) reviewer,
  ) async {
    final review = await verifyUserLocalPlamo(reader);
    if (!await verifyModelFiles(review.declaredFiles)) {
      throw const FormatException('PLaMo model integrity failure');
    }
    if (!await reviewer(review)) return null;
    return EphemeralModelAuthorization._(review);
  }

  /// Checks bounded publisher-signed metadata without recording acceptance.
  Future<VerifiedTerms> verify(PackageReader reader) async {
    final trustedKeys = _parseTrustedKeys(trustedKeysJson);
    final manifestBytes = await reader.readDirectoryFile(
      _manifestPath,
      maxManifestBytes,
    );
    if (manifestBytes == null) {
      throw const FormatException('Missing model manifest');
    }
    if (manifestBytes.length > maxManifestBytes) {
      throw const FormatException('Manifest too large');
    }
    final ownedManifestBytes = Uint8List.fromList(manifestBytes);
    final (signer, signatureSha256) = await _verifyManifestSignature(
      reader,
      ownedManifestBytes,
      trustedKeys,
    );
    return _reviewManifest(
      reader,
      ownedManifestBytes,
      publisherClaim: signer,
      signatureSha256: signatureSha256,
      provenance: ModelPackageProvenance.deploymentSigned,
    );
  }

  /// Reviews the exact pinned PLaMo declaration against license files in the
  /// currently selected folder. This does not authenticate the publisher.
  Future<VerifiedTerms> verifyUserLocalPlamo(PackageReader reader) async {
    final manifest = _userLocalPlamoManifest();
    return _reviewManifest(
      reader,
      manifest,
      publisherClaim: _plamoPublisherClaim,
      signatureSha256: null,
      provenance: ModelPackageProvenance.userLocal,
      localManifestBytes: manifest,
    );
  }

  /// Recheck the stored declaration and terms against the listed identity.
  /// The runtime separately verifies the private weight before loading it.
  Future<EphemeralModelAuthorization?> runStored(
    PackageReader reader,
    ModelPackageIdentity package,
    Future<bool> Function(VerifiedTerms review) reviewer,
  ) async {
    final review = package.provenance == ModelPackageProvenance.userLocal
        ? await verifyStoredUserLocalPlamo(reader)
        : await verify(reader);
    if (review.identity != package) {
      throw const FormatException('Stored package identity changed');
    }
    if (!await reviewer(review)) return null;
    return EphemeralModelAuthorization._(review);
  }

  /// Reconstructs a previously stored user-local review only from the exact
  /// local declaration this app creates; no self-signature or trust bypass is
  /// involved. The stored license bytes are rechecked by [_reviewManifest].
  Future<VerifiedTerms> verifyStoredUserLocalPlamo(PackageReader reader) async {
    final bytes = await reader.readDirectoryFile(
      _manifestPath,
      maxManifestBytes,
    );
    if (bytes == null || bytes.length > maxManifestBytes) {
      throw const FormatException('Missing local model manifest');
    }
    final expected = _userLocalPlamoManifest();
    if (!_sameBytes(bytes, expected)) {
      throw const FormatException('Invalid local model manifest');
    }
    return _reviewManifest(
      reader,
      bytes,
      publisherClaim: _plamoPublisherClaim,
      signatureSha256: null,
      provenance: ModelPackageProvenance.userLocal,
      localManifestBytes: bytes,
    );
  }

  Future<VerifiedTerms> _reviewManifest(
    PackageReader reader,
    Uint8List manifestBytes, {
    required String publisherClaim,
    required String? signatureSha256,
    required ModelPackageProvenance provenance,
    Uint8List? localManifestBytes,
  }) async {
    if (manifestBytes.length > maxManifestBytes) {
      throw const FormatException('Manifest too large');
    }
    final ownedManifestBytes = Uint8List.fromList(manifestBytes);
    final manifestText = utf8.decode(ownedManifestBytes, allowMalformed: false);
    final Object? decoded = decodeUniqueJson(manifestText);
    if (decoded is! Map<String, dynamic>) {
      throw const FormatException('Invalid manifest');
    }
    final files = _validateManifest(decoded);
    if (decoded['publisher'] != publisherClaim) {
      throw const FormatException(
        'Model manifest publisher does not match signer',
      );
    }
    final capabilities = _buildDeclaredCapabilities(decoded);
    final docs = <TermsDocument>[];
    final verifiedText = <String, String>{};
    final terms = decoded['terms'] as List;
    final declaredTermsFiles = files.entries
        .where((entry) => entry.value['role'] == 'terms')
        .map((entry) => entry.key)
        .toSet();
    final referencedTermsFiles = terms
        .map((item) => (item as Map<String, dynamic>)['text_file'] as String)
        .toSet();
    if (!referencedTermsFiles.containsAll(declaredTermsFiles)) {
      throw const FormatException('Unreferenced terms file');
    }
    var totalTermsBytes = 0;
    for (final path in referencedTermsFiles) {
      final size = files[path]!['size_bytes'] as int;
      if (size > maxTermsBytes || size > maxTotalTermsBytes - totalTermsBytes) {
        throw const FormatException('Terms size limit exceeded');
      }
      totalTermsBytes += size;
    }
    for (final item in terms) {
      final entry = item as Map<String, dynamic>;
      final path = entry['text_file'] as String;
      final expected = entry['text_sha256'] as String;
      final size = files[path]!['size_bytes'] as int;
      if (size > maxTermsBytes) throw const FormatException('Terms too large');
      var text = verifiedText[path];
      if (text == null) {
        final bytes = await reader.readDirectoryFile(path, size);
        if (bytes == null ||
            bytes.length != size ||
            sha256.convert(bytes).toString() != expected) {
          throw const FormatException('Terms integrity failure');
        }
        text = utf8.decode(bytes, allowMalformed: false);
        verifiedText[path] = text;
      }
      docs.add(
        TermsDocument(
          entry['id'] as String,
          text,
          List<String>.unmodifiable(
            (entry['usage_requirements'] as List).cast<String>(),
          ),
          List<String>.unmodifiable(
            (entry['required_attributions'] as List).cast<String>(),
          ),
          List<String>.unmodifiable(entry['covered_files'] as List),
        ),
      );
    }
    final digestPaths = verifiedText.keys.toList()..sort();
    final digestEntries = digestPaths.map((path) {
      final digest = files[path]!['sha256'] as String;
      return '$path:$digest:${sha256.convert(utf8.encode(verifiedText[path]!))}';
    });
    final allDeclaredFiles = List<DeclaredModelFile>.unmodifiable(
      files.entries.map(
        (entry) => DeclaredModelFile(
          path: entry.key,
          role: entry.value['role'] as String,
          sizeBytes: entry.value['size_bytes'] as int,
          sha256: entry.value['sha256'] as String,
        ),
      ),
    );
    return VerifiedTerms._(
      modelId: decoded['id'] as String,
      modelName: decoded['display_name'] as String,
      publisher: publisherClaim,
      documents: List.unmodifiable(docs),
      verifiedTermsFileCount: verifiedText.length,
      manifestDigest: sha256.convert(ownedManifestBytes).toString(),
      termsDigest: sha256
          .convert(utf8.encode(digestEntries.join('\n')))
          .toString(),
      signatureSha256: signatureSha256,
      provenance: provenance,
      declaredFiles: List.unmodifiable(
        allDeclaredFiles.where((file) => file.role != 'terms'),
      ),
      allDeclaredFiles: allDeclaredFiles,
      localManifestBytes: localManifestBytes,
      capabilities: capabilities,
    );
  }
}

const _plamoPublisherClaim = 'Preferred Networks';
const _plamoWeightPath = 'plamo-3-translate-0.8b-Q4_K_M.gguf';
const _plamoWeightSize = 573126848;
const _plamoWeightSha256 =
    '70891ec70dc7ab4205745a38307867c2881b99239f20327927633abfe4bc9ec6';
const _plamoEnglishLicensePath = 'LICENSE/en';
const _plamoEnglishLicenseSize = 14585;
const _plamoEnglishLicenseSha256 =
    '0a91796807d0f1641a0543f2ace9a973190d3acd71a6336251988af410d6c2f7';
const _plamoJapaneseLicensePath = 'LICENSE/ja';
const _plamoJapaneseLicenseSize = 15669;
const _plamoJapaneseLicenseSha256 =
    '835e967f5a744c4a337e474f9f23a4cb879a6ac442fcc3e3a557df07d561c68a';

/// Identity of the exact local declaration, including the weight and terms pins.
final userLocalPlamoManifestDigest = sha256
    .convert(_userLocalPlamoManifest())
    .toString();

/// Paths relative to the folder the user selects, also covered by both terms.
const userLocalPlamoFiles = [
  _plamoWeightPath,
  _plamoEnglishLicensePath,
  _plamoJapaneseLicensePath,
];

Uint8List _userLocalPlamoManifest() {
  final manifest = {
    'id': 'plamo-3-translate-0.8b',
    'display_name': 'PLaMo 3 Translate 0.8B Q4_K_M',
    'publisher': _plamoPublisherClaim,
    'files': [
      {
        'path': _plamoWeightPath,
        'role': 'weights',
        'sha256': _plamoWeightSha256,
        'size_bytes': _plamoWeightSize,
      },
      {
        'path': _plamoEnglishLicensePath,
        'role': 'terms',
        'sha256': _plamoEnglishLicenseSha256,
        'size_bytes': _plamoEnglishLicenseSize,
      },
      {
        'path': _plamoJapaneseLicensePath,
        'role': 'terms',
        'sha256': _plamoJapaneseLicenseSha256,
        'size_bytes': _plamoJapaneseLicenseSize,
      },
    ],
    'executor': {
      'engine_id': 'llama.cpp',
      'adapter_id': 'llama.cpp',
      'required_capabilities': ['translation.text'],
    },
    'tasks': [
      {
        'capability': 'translation.text',
        'input_types': ['text'],
        'output_types': ['translations'],
        'languages': {
          'source': ['en', 'ja'],
          'target': ['en', 'ja'],
          'routes': [
            {'source': 'en', 'target': 'ja', 'evidence': 'user'},
            {'source': 'ja', 'target': 'en', 'evidence': 'user'},
          ],
          'scripts': ['Latn', 'Jpan'],
        },
      },
    ],
    'resources': {
      'storage_bytes':
          _plamoWeightSize +
          _plamoEnglishLicenseSize +
          _plamoJapaneseLicenseSize,
      'peak_host_bytes': 0,
      'peak_accelerator_bytes': 0,
      'basis': 'declared',
      'conditions': 'No peak-memory figures are declared; device capacity and runtime performance are not measured.',
    },
    'terms': [
      {
        'id': 'plamo-community-license-en',
        'text_file': _plamoEnglishLicensePath,
        'text_sha256': _plamoEnglishLicenseSha256,
        'consent': 'explicit',
        'usage_requirements': <String>[],
        'required_attributions': <String>[],
        'covered_files': userLocalPlamoFiles,
      },
      {
        'id': 'plamo-community-license-ja',
        'text_file': _plamoJapaneseLicensePath,
        'text_sha256': _plamoJapaneseLicenseSha256,
        'consent': 'explicit',
        'usage_requirements': <String>[],
        'required_attributions': <String>[],
        'covered_files': userLocalPlamoFiles,
      },
    ],
  };
  return Uint8List.fromList(utf8.encode(jsonEncode(manifest)));
}

bool _sameBytes(List<int> first, List<int> second) {
  if (first.length != second.length) return false;
  for (var index = 0; index < first.length; index++) {
    if (first[index] != second[index]) return false;
  }
  return true;
}

typedef _TrustedKey = ({String publisher, Uint8List publicKey});

List<_TrustedKey> _parseTrustedKeys(String text) {
  const invalid = FormatException('Invalid model manifest trust configuration');
  final Object? decoded;
  try {
    decoded = decodeUniqueJson(text);
  } on FormatException {
    throw invalid;
  }
  if (decoded is! List || decoded.isEmpty) throw invalid;
  final seenKeys = <String>{};
  final keys = <_TrustedKey>[];
  for (final entry in decoded) {
    if (entry is! Map || entry.length != 2) throw invalid;
    final publisher = entry['publisher'];
    final hex = entry['public_key_hex'];
    if (publisher is! String ||
        publisher.isEmpty ||
        hex is! String ||
        hex.length != 64 ||
        !_shaPattern.hasMatch(hex) ||
        !seenKeys.add(hex)) {
      throw invalid;
    }
    keys.add((
      publisher: publisher,
      publicKey: Uint8List.fromList(
        List.generate(
          32,
          (i) => int.parse(hex.substring(2 * i, 2 * i + 2), radix: 16),
        ),
      ),
    ));
  }
  return keys;
}

Future<(String, String)> _verifyManifestSignature(
  PackageReader reader,
  Uint8List manifest,
  List<_TrustedKey> trustedKeys,
) async {
  const invalid = FormatException('Invalid model manifest signature');
  final Uint8List? signature;
  try {
    signature = await reader.readDirectoryFile(
      _manifestSignaturePath,
      _manifestSignatureBytes,
    );
  } catch (_) {
    // Platform channel failures may be Error subclasses, not Exceptions.
    throw invalid;
  }
  if (signature == null || signature.length != _manifestSignatureBytes) {
    throw invalid;
  }
  final ownedSignature = Uint8List.fromList(signature);
  String? publisher;
  try {
    final sodium = await SodiumInit.init();
    final sign = sodium.crypto.sign;
    for (final key in trustedKeys) {
      if (sign.verifyDetached(
        message: manifest,
        signature: ownedSignature,
        publicKey: key.publicKey,
      )) {
        if (publisher != null) throw invalid;
        publisher = key.publisher;
      }
    }
  } catch (_) {
    // Native initialization or verification can also throw an Error. Do not
    // leak platform or input details, and never proceed to decode on failure.
    throw invalid;
  }
  return (
    publisher ?? (throw invalid),
    sha256.convert(ownedSignature).toString(),
  );
}

/// Copies the already-validated manifest capability declarations into a typed
/// snapshot. Any unexpected shape fails closed before the reviewer runs.
/// The snapshot reports manifest-DECLARED values only: not verified support,
/// availability or quality; a matching digest or declared route proves nothing
/// about origin or runtime capability.
DeclaredModelCapabilities _buildDeclaredCapabilities(
  Map<String, dynamic> manifest,
) {
  try {
    final executor = manifest['executor'] as Map<String, dynamic>;
    final resources = manifest['resources'] as Map<String, dynamic>;
    final tasks = (manifest['tasks'] as List).map((item) {
      final task = item as Map<String, dynamic>;
      final languages = task['languages'] as Map<String, dynamic>;
      final routes = (languages['routes'] as List).map((item) {
        final route = item as Map<String, dynamic>;
        final evidence = parseDeclaredRouteEvidence(
          route['evidence'] as String,
        );
        if (evidence == null) {
          throw const FormatException('Invalid capability declarations');
        }
        return DeclaredRoute(
          source: _requireLanguageTag(
            route['source'] as String,
            'route source',
          ),
          target: _requireLanguageTag(
            route['target'] as String,
            'route target',
          ),
          evidence: evidence,
          evidenceRef: route['evidence_ref'] as String?,
        );
      }).toList();
      return DeclaredTaskCapability(
        id: task['capability'] as String,
        inputTypes: List<String>.unmodifiable(
          (task['input_types'] as List).cast<String>(),
        ),
        outputTypes: List<String>.unmodifiable(
          (task['output_types'] as List).cast<String>(),
        ),
        sourceLanguages: List<String>.unmodifiable(
          (languages['source'] as List).map(
            (tag) => _requireLanguageTag(tag as String, 'language tag'),
          ),
        ),
        targetLanguages: List<String>.unmodifiable(
          (languages['target'] as List).map(
            (tag) => _requireLanguageTag(tag as String, 'language tag'),
          ),
        ),
        scripts: List<String>.unmodifiable(
          (languages['scripts'] as List).cast<String>(),
        ),
        routes: List<DeclaredRoute>.unmodifiable(routes),
      );
    }).toList();
    return DeclaredModelCapabilities(
      modelId: manifest['id'] as String,
      engineId: executor['engine_id'] as String,
      adapterId: executor['adapter_id'] as String,
      tasks: List<DeclaredTaskCapability>.unmodifiable(tasks),
      requiredCapabilities: List<String>.unmodifiable(
        (executor['required_capabilities'] as List).cast<String>(),
      ),
      resources: DeclaredResourceNeeds(
        storageBytes: resources['storage_bytes'] as int,
        peakHostBytes: resources['peak_host_bytes'] as int,
        peakAcceleratorBytes: resources['peak_accelerator_bytes'] as int,
        basis: resources['basis'] as String,
        conditions: resources['conditions'] as String,
      ),
    );
  } catch (_) {
    throw const FormatException('Invalid capability declarations');
  }
}

/// The single lowercase-id rule shared by reviewed authorizations and
/// consent scopes (lib/consent_store.dart). A rejected value is never echoed
/// in the error.
final RegExp _lowercaseIdPattern = RegExp(r'^[a-z][a-z0-9._-]*$');
const String _rejectedIdValue = '<rejected>';

/// Validates a lowercase identifier with the rule used by consent scopes in
/// lib/consent_store.dart; malformed values fail closed.
String requireLowercaseId(String value, String name) {
  if (!_lowercaseIdPattern.hasMatch(value)) {
    throw ArgumentError.value(_rejectedIdValue, name, 'invalid lowercase id');
  }
  return value;
}

final RegExp _shaPattern = RegExp(r'^[a-f0-9]{64}$');
const Set<String> _fileRoles = {
  'weights',
  'tokenizer',
  'vocabulary',
  'configuration',
  'terms',
  'auxiliary',
};

Never _invalid(String detail) {
  throw FormatException(detail);
}

/// Validates a manifest language tag with the same structural parser the
/// application uses and returns its lowercase canonical form. Registry checks
/// are deliberately not performed here.
String _requireLanguageTag(String entry, String context) {
  if (entry.trim() != entry) _invalid('Invalid $context');
  final tag = LanguageTag.parse(entry);
  if (tag == null) _invalid('Invalid $context');
  return tag.canonical.toLowerCase();
}

void _requireKeys(
  Map<String, dynamic> map,
  Set<String> required,
  Set<String> allowed,
  String context,
) {
  for (final key in required) {
    if (!map.containsKey(key)) _invalid('Missing $context.$key');
  }
  for (final key in map.keys) {
    if (!allowed.contains(key)) _invalid('Unexpected $context.<rejected>');
  }
}

void _requireIdString(Object? value, String context) {
  if (value is! String || !_lowercaseIdPattern.hasMatch(value)) {
    _invalid('Invalid $context');
  }
}

void _requireNonEmptyString(Object? value, String context) {
  if (value is! String || value.isEmpty) _invalid('Invalid $context');
}

/// `jsonDecode` turns 0.0 and integers beyond int64 into doubles; never
/// round those into a byte count.
void _requireByteCount(Object? value, int minimum, String context) {
  if (value is! int || value < minimum || value > _maxByteCount) {
    _invalid('Invalid $context');
  }
}

void _requireStringList(
  Object? value,
  String context, {
  bool allowEmpty = true,
}) {
  if (value is! List) _invalid('Invalid $context');
  final list = value;
  if (!allowEmpty && list.isEmpty) _invalid('Invalid $context');
  for (final entry in list) {
    if (entry is! String || entry.isEmpty) _invalid('Invalid $context');
  }
}

void _requireUniqueStrings(List list, String context) {
  if (list.toSet().length != list.length) _invalid('Duplicate $context');
}

/// Returns the validated `files` table keyed by exact path.
Map<String, Map<String, dynamic>> _validateManifest(
  Map<String, dynamic> manifest,
) {
  _requireKeys(
    manifest,
    const {
      'id',
      'display_name',
      'publisher',
      'files',
      'executor',
      'tasks',
      'resources',
      'terms',
    },
    const {
      'id',
      'display_name',
      'publisher',
      'files',
      'executor',
      'tasks',
      'resources',
      'terms',
    },
    'manifest',
  );
  _requireIdString(manifest['id'], 'manifest.id');
  _requireNonEmptyString(manifest['display_name'], 'manifest.display_name');
  _requireNonEmptyString(manifest['publisher'], 'manifest.publisher');

  final filesRaw = manifest['files'];
  if (filesRaw is! List || filesRaw.isEmpty) _invalid('Invalid files');
  final files = <String, Map<String, dynamic>>{};
  // Portable file/directory topology matching Android storage: the reserved
  // manifest and signature occupy file nodes so no declared path can collide
  // with them in any case spelling or use them as a directory prefix.
  final storageRoot = _StorageNode('', false);
  for (final reserved in const [_manifestPath, _manifestSignaturePath]) {
    storageRoot.children[reserved] = _StorageNode(reserved, true);
  }
  for (final item in filesRaw) {
    if (item is! Map<String, dynamic>) _invalid('Invalid file entry');
    _requireKeys(
      item,
      const {'path', 'role', 'sha256', 'size_bytes'},
      const {'path', 'role', 'sha256', 'size_bytes'},
      'files entry',
    );
    final path = item['path'];
    if (path is! String || !_safePath(path)) _invalid('Invalid file path');
    _insertStoragePath(storageRoot, path);
    if (item['role'] is! String || !_fileRoles.contains(item['role'])) {
      _invalid('Invalid file role');
    }
    if (item['sha256'] is! String ||
        !_shaPattern.hasMatch(item['sha256'] as String)) {
      _invalid('Invalid file digest');
    }
    _requireByteCount(item['size_bytes'], 1, 'file size');
    files[path] = item;
  }

  final executor = manifest['executor'];
  if (executor is! Map<String, dynamic>) _invalid('Invalid executor');
  _requireKeys(
    executor,
    const {'engine_id', 'adapter_id', 'required_capabilities'},
    const {'engine_id', 'adapter_id', 'required_capabilities'},
    'executor',
  );
  _requireIdString(executor['engine_id'], 'executor.engine_id');
  _requireIdString(executor['adapter_id'], 'executor.adapter_id');
  if (executor['required_capabilities'] is! List ||
      (executor['required_capabilities'] as List).isEmpty) {
    _invalid('Invalid required capabilities');
  }
  final capabilities = executor['required_capabilities'] as List;
  for (final cap in capabilities) {
    _requireIdString(cap, 'required capability');
  }
  _requireUniqueStrings(capabilities, 'required capability');
  final requiredCaps = capabilities.cast<String>().toSet();

  final tasksRaw = manifest['tasks'];
  if (tasksRaw is! List || tasksRaw.isEmpty) _invalid('Invalid tasks');
  final seenCaps = <String>{};
  for (final item in tasksRaw) {
    if (item is! Map<String, dynamic>) _invalid('Invalid task entry');
    _requireKeys(
      item,
      const {'capability', 'input_types', 'output_types', 'languages'},
      const {'capability', 'input_types', 'output_types', 'languages'},
      'task',
    );
    _requireIdString(item['capability'], 'task.capability');
    final cap = item['capability'] as String;
    if (!seenCaps.add(cap)) _invalid('Duplicate task capability');
    if (!requiredCaps.contains(cap)) {
      _invalid('Task capability missing from executor');
    }
    for (final key in ['input_types', 'output_types']) {
      if (item[key] is! List || (item[key] as List).isEmpty) {
        _invalid('Invalid task.$key');
      }
      final list = item[key] as List;
      for (final entry in list) {
        _requireIdString(entry, 'task.$key');
      }
      _requireUniqueStrings(list, 'task.$key');
    }
    final languages = item['languages'];
    if (languages is! Map<String, dynamic>) _invalid('Invalid languages');
    _requireKeys(
      languages,
      const {'source', 'target', 'routes', 'scripts'},
      const {'source', 'target', 'routes', 'scripts'},
      'languages',
    );
    for (final side in ['source', 'target']) {
      if (languages[side] is! List) _invalid('Invalid languages.$side');
      final tags = languages[side] as List;
      for (final tag in tags) {
        if (tag is! String) _invalid('Invalid language tag');
      }
      final folded = tags
          .map((tag) => _requireLanguageTag(tag as String, 'language tag'))
          .toList();
      if (folded.toSet().length != folded.length) {
        _invalid('Duplicate language tag');
      }
    }
    if (languages['scripts'] is! List) _invalid('Invalid scripts');
    final scripts = languages['scripts'] as List;
    for (final script in scripts) {
      _requireNonEmptyString(script, 'script');
    }
    _requireUniqueStrings(scripts, 'script');
    if (languages['routes'] is! List) _invalid('Invalid routes');
    final routes = languages['routes'] as List;
    final sources = (languages['source'] as List)
        .map((tag) => _requireLanguageTag(tag as String, 'language tag'))
        .toSet();
    final targets = (languages['target'] as List)
        .map((tag) => _requireLanguageTag(tag as String, 'language tag'))
        .toSet();
    final pairs = <String>{};
    for (final route in routes) {
      if (route is! Map<String, dynamic>) _invalid('Invalid route');
      _requireKeys(
        route,
        const {'source', 'target', 'evidence'},
        const {'source', 'target', 'evidence', 'evidence_ref'},
        'route',
      );
      if (route['source'] is! String) _invalid('Invalid route source');
      if (route['target'] is! String) _invalid('Invalid route target');
      final routeSource = _requireLanguageTag(
        route['source'] as String,
        'route source',
      );
      final routeTarget = _requireLanguageTag(
        route['target'] as String,
        'route target',
      );
      if (route['evidence'] is! String ||
          !const {
            'provider',
            'evaluation',
            'user',
          }.contains(route['evidence'])) {
        _invalid('Invalid route evidence');
      }
      final pair = '$routeSource→$routeTarget';
      if (!pairs.add(pair)) _invalid('Duplicate language route');
      if (!sources.contains(routeSource)) _invalid('Unknown route source');
      if (!targets.contains(routeTarget)) _invalid('Unknown route target');
      if (route['evidence'] == 'evaluation') {
        _requireNonEmptyString(route['evidence_ref'], 'route.evidence_ref');
      } else if (route.containsKey('evidence_ref')) {
        _requireNonEmptyString(route['evidence_ref'], 'route.evidence_ref');
      }
    }
    if (routes.length != pairs.length) _invalid('Duplicate language route');
    if (cap.startsWith('translation.') && routes.isEmpty) {
      _invalid('Translation routes required');
    }
  }

  final resources = manifest['resources'];
  if (resources is! Map<String, dynamic>) _invalid('Invalid resources');
  _requireKeys(
    resources,
    const {
      'storage_bytes',
      'peak_host_bytes',
      'peak_accelerator_bytes',
      'basis',
      'conditions',
    },
    const {
      'storage_bytes',
      'peak_host_bytes',
      'peak_accelerator_bytes',
      'basis',
      'conditions',
    },
    'resources',
  );
  _requireByteCount(resources['storage_bytes'], 1, 'storage bytes');
  _requireByteCount(resources['peak_host_bytes'], 0, 'peak_host_bytes');
  _requireByteCount(
    resources['peak_accelerator_bytes'],
    0,
    'peak_accelerator_bytes',
  );
  if (resources['basis'] is! String ||
      !const {'declared', 'measured'}.contains(resources['basis'])) {
    _invalid('Invalid basis');
  }
  _requireNonEmptyString(resources['conditions'], 'resources.conditions');
  var total = 0;
  for (final entry in files.values) {
    final size = entry['size_bytes'] as int;
    if (size > _maxByteCount - total) _invalid('Storage total overflow');
    total += size;
  }
  if (total != resources['storage_bytes']) _invalid('Storage total mismatch');

  final termsRaw = manifest['terms'];
  if (termsRaw is! List || termsRaw.isEmpty) _invalid('Invalid terms');
  final termIds = <String>{};
  final coverage = <String>{};
  for (final item in termsRaw) {
    if (item is! Map<String, dynamic>) _invalid('Invalid terms entry');
    _requireKeys(
      item,
      const {
        'id',
        'text_file',
        'text_sha256',
        'consent',
        'usage_requirements',
        'required_attributions',
        'covered_files',
      },
      const {
        'id',
        'text_file',
        'text_sha256',
        'consent',
        'usage_requirements',
        'required_attributions',
        'covered_files',
      },
      'terms entry',
    );
    _requireIdString(item['id'], 'terms.id');
    if (!termIds.add(item['id'] as String)) _invalid('Duplicate terms id');
    final path = item['text_file'];
    if (path is! String || !_safePath(path)) _invalid('Invalid terms path');
    final expected = item['text_sha256'];
    if (expected is! String || !_shaPattern.hasMatch(expected)) {
      _invalid('Invalid terms digest');
    }
    if (item['consent'] != 'explicit') _invalid('Invalid terms consent');
    _requireStringList(item['usage_requirements'], 'usage_requirements');
    _requireStringList(item['required_attributions'], 'required_attributions');
    final covered = item['covered_files'];
    if (covered is! List || covered.isEmpty) _invalid('Invalid covered files');
    final coveredSet = <String>{};
    for (final entry in covered) {
      if (entry is! String || !_safePath(entry)) {
        _invalid('Invalid covered path');
      }
      if (!coveredSet.add(entry)) _invalid('Duplicate covered path');
      if (!files.containsKey(entry)) _invalid('Unknown covered file');
    }
    if (!coveredSet.contains(path)) _invalid('Terms must cover its own file');
    final binding = files[path];
    if (binding == null ||
        binding['role'] != 'terms' ||
        binding['sha256'] != expected) {
      _invalid('Terms file binding mismatch');
    }
    coverage.addAll(coveredSet);
  }
  if (coverage.length != files.length || !coverage.containsAll(files.keys)) {
    _invalid('Incomplete terms coverage');
  }
  return files;
}

bool _safePath(String path) {
  if (path.isEmpty ||
      path.startsWith('/') ||
      path.contains('\\') ||
      path.length > _maxPathBytes) {
    return false;
  }
  // Deliberately printable ASCII only: default APFS/macOS and Windows compare names
  // case- and normalization-insensitively, so canonically equivalent Unicode
  // spellings can collapse onto one on-disk entry.
  if (path.codeUnits.any((unit) => unit < 0x20 || unit > 0x7e) ||
      path.contains(RegExp(r'[<>:"|?*]'))) {
    return false;
  }
  final parts = path.split('/');
  if (parts.length > _maxPathComponents) {
    return false;
  }
  const reserved = {'con', 'prn', 'aux', 'nul'};
  for (final part in parts) {
    if (part.length > _maxPathComponentBytes ||
        part.isEmpty ||
        part == '.' ||
        part == '..' ||
        part.endsWith('.') ||
        part.endsWith(' ') ||
        part.contains(':')) {
      return false;
    }
    final base = part.split('.').first.toLowerCase();
    if (reserved.contains(base) || RegExp(r'^(com|lpt)[1-9]$').hasMatch(base)) {
      return false;
    }
  }
  return true;
}

class _StorageNode {
  _StorageNode(this.name, this.isFile);
  final String name;
  final bool isFile;
  final Map<String, _StorageNode> children = <String, _StorageNode>{};
}

/// Inserts [path] into the portable storage tree, mirroring Android
/// `ModelPackagePlugin.uniqueStoragePaths`. The caller validates [path] with
/// [_safePath] first; this check only enforces the shared topology:
/// distinct files may share an exact-case directory prefix, while any
/// component case-alias, full-path collision, file used as an ancestor, or
/// directory later declared as a file is rejected in either declaration
/// order. Collisions with the reserved manifest or signature nodes report an
/// invalid path; other collisions report a duplicate. Never echoes the path.
void _insertStoragePath(_StorageNode root, String path) {
  var node = root;
  final parts = path.split('/');
  for (var i = 0; i < parts.length; i++) {
    final part = parts[i];
    final leaf = i == parts.length - 1;
    final key = part.toLowerCase();
    final existing = node.children[key];
    if (existing != null) {
      if (leaf || existing.isFile || existing.name != part) {
        final reserved =
            node == root &&
            (key == _manifestPath || key == _manifestSignaturePath);
        if (reserved) {
          _invalid('Invalid file path');
        } else {
          _invalid('Duplicate file path');
        }
      }
      node = existing;
    } else {
      final created = _StorageNode(part, leaf);
      node.children[key] = created;
      node = created;
    }
  }
}
