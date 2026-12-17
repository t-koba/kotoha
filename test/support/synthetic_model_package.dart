import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:kotoha/model_terms_import.dart';
import 'package:sodium/sodium.dart';

import 'hex_bytes.dart';

class MemoryReader implements PackageReader {
  MemoryReader(this.files);
  final Map<String, Uint8List> files;
  final requests = <String>[];
  final requestLimits = <int>[];
  @override
  Future<Uint8List?> readDirectoryFile(String path, int maxBytes) async {
    requests.add(path);
    requestLimits.add(maxBytes);
    return files[path];
  }
}

Uint8List bytes(String s) => Uint8List.fromList(utf8.encode(s));

// RFC 8032 section 7.1, TEST 1. This public test seed is never deployed.
const rfcPublicKey =
    'd75a980182b10ab7d54bfed3c964073a0ee172f3daa62325af021a68f707511a';
const fixtureTrustJson =
    '[{"publisher":"fixture","public_key_hex":"$rfcPublicKey"}]';
const fixtureImporter = ModelTermsImport(trustedKeysJson: fixtureTrustJson);
const manifestRequests = ['model_manifest.json', 'model_manifest.sig'];

Uint8List signManifest(Uint8List manifest) {
  // Fixtures run in Flutter's native test VM, where initialization is synchronous.
  final sodium = SodiumInit.init() as Sodium;
  final sign = sodium.crypto.sign;
  final seed = sodium.secureCopy(
    hexBytes(
      '9d61b19deffd5a60ba844af492ec2cc44449c5697b326919703bac031cae7f60',
    ),
  );
  try {
    final keyPair = sign.seedKeyPair(seed);
    try {
      return sign.detached(message: manifest, secretKey: keyPair.secretKey);
    } finally {
      keyPair.dispose();
    }
  } finally {
    seed.dispose();
  }
}

Map<String, Uint8List> signedPackageFiles(
  Uint8List manifest,
  Map<String, String> termsByPath,
) => {
  for (final entry in termsByPath.entries) entry.key: bytes(entry.value),
  'model_manifest.json': manifest,
  'model_manifest.sig': signManifest(manifest),
};

Map<String, Object?> fullManifest(
  String terms, {
  String path = 'license/terms.txt',
  String weightsPath = 'weights.bin',
  int? size,
  String? hash,
  List<Map<String, Object?>>? extraTermsFiles,
  List<Map<String, Object?>>? termsEntries,
  Map<String, Object?> Function(Map<String, Object?>)? mutate,
}) {
  final h = sha256.convert(bytes(terms)).toString();
  final termsBytes = bytes(terms).length;
  final termsSize = size ?? termsBytes;
  final total = 8 + termsSize;
  final files = <Map<String, Object?>>[
    {
      'path': weightsPath,
      'role': 'weights',
      'sha256': 'a' * 64,
      'size_bytes': 8,
    },
    {
      'path': path,
      'role': 'terms',
      'sha256': hash ?? h,
      'size_bytes': termsSize,
    },
    ...?extraTermsFiles,
  ];
  var computedTotal = total;
  for (final extra in extraTermsFiles ?? const []) {
    computedTotal += (extra['size_bytes'] as int);
  }
  final manifest = <String, Object?>{
    'id': 'test-model',
    'display_name': 'Test model',
    'publisher': 'fixture',
    'files': files,
    'executor': {
      'engine_id': 'local.engine',
      'adapter_id': 'local.adapter',
      'required_capabilities': ['translation.text'],
    },
    'tasks': [
      {
        'capability': 'translation.text',
        'input_types': ['text'],
        'output_types': ['translations'],
        'languages': {
          'source': ['de'],
          'target': ['ar'],
          'routes': [
            {'source': 'de', 'target': 'ar', 'evidence': 'user'},
          ],
          'scripts': ['Latn'],
        },
      },
    ],
    'resources': {
      'storage_bytes': computedTotal,
      'peak_host_bytes': 0,
      'peak_accelerator_bytes': 0,
      'basis': 'declared',
      'conditions': 'fixture',
    },
    'terms':
        termsEntries ??
        [
          {
            'id': 'test-license',
            'text_file': path,
            'text_sha256': hash ?? h,
            'consent': 'explicit',
            'usage_requirements': ['Use locally'],
            'required_attributions': ['Attribution X'],
            'covered_files': [weightsPath, path],
          },
        ],
  };
  if (mutate != null) return mutate(manifest);
  return manifest;
}

MemoryReader reader(Map<String, Object?> m, Map<String, String> termsByPath) =>
    rawReader(jsonEncode(m), termsByPath);

MemoryReader rawReader(String rawJson, Map<String, String> termsByPath) =>
    MemoryReader(signedPackageFiles(bytes(rawJson), termsByPath));

/// Obtain a real, explicitly accepted review of a synthetic package. Only
/// manifest and terms bytes exist; weights and capabilities are declarations.
Future<EphemeralModelAuthorization> acceptSyntheticModel({
  String modelId = 'synthetic-model',
  String terms = 'Synthetic license',
  String weightsPath = 'weights.bin',
  List<Map<String, Object?>>? extraTasks,
}) async {
  final manifest = fullManifest(
    terms,
    weightsPath: weightsPath,
    mutate: (m) => {
      ...m,
      'id': modelId,
      if (extraTasks != null) ...{
        'tasks': [...(m['tasks'] as List), ...extraTasks],
        'executor': {
          ...(m['executor'] as Map<String, Object?>),
          'required_capabilities': [
            ...((m['executor'] as Map<String, Object?>)['required_capabilities']
                as List),
            ...extraTasks.map((task) => task['capability']),
          ],
        },
      },
    },
  );
  final authorization = await fixtureImporter.run(
    reader(manifest, {'license/terms.txt': terms}),
    (_) async => true,
  );
  return authorization!;
}
