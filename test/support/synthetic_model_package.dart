import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:kotoha/model_terms_import.dart';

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

MemoryReader rawReader(String rawJson, Map<String, String> termsByPath) {
  final files = <String, Uint8List>{'model_manifest.json': bytes(rawJson)};
  for (final entry in termsByPath.entries) {
    files[entry.key] = bytes(entry.value);
  }
  return MemoryReader(files);
}

/// Obtain a real, explicitly accepted review of a synthetic package. Only
/// manifest and terms bytes exist; weights and capabilities are declarations.
Future<EphemeralModelAuthorization> acceptSyntheticModel({
  String modelId = 'synthetic-model',
  String terms = 'Synthetic license',
  String weightsPath = 'weights.bin',
}) async {
  final manifest = fullManifest(
    terms,
    weightsPath: weightsPath,
    mutate: (m) => {...m, 'id': modelId},
  );
  final authorization = await const ModelTermsImport().run(
    reader(manifest, {'license/terms.txt': terms}),
    (_) async => true,
  );
  return authorization!;
}
