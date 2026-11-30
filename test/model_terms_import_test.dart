import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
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

/// Lends a mutable manifest buffer and reuses it during the later terms read.
class ReusingManifestReader implements PackageReader {
  ReusingManifestReader(this.manifest, this.terms);

  final Uint8List manifest;
  final Uint8List terms;
  final requests = <String>[];

  @override
  Future<Uint8List?> readDirectoryFile(String path, int maxBytes) async {
    requests.add(path);
    if (path == 'model_manifest.json') return manifest;
    final needle = utf8.encode('test-model');
    for (var i = 0; i + needle.length <= manifest.length; i++) {
      var matches = true;
      for (var j = 0; j < needle.length; j++) {
        if (manifest[i + j] != needle[j]) {
          matches = false;
          break;
        }
      }
      if (matches) {
        manifest[i] = 0x54; // 't' -> 'T', same length, different bytes.
        break;
      }
    }
    return terms;
  }
}

Map<String, Object?> fullManifest(
  String terms, {
  String path = 'license/terms.txt',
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
      'path': 'weights.bin',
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
            'covered_files': ['weights.bin', path],
          },
        ],
  };
  if (mutate != null) return mutate(manifest);
  return manifest;
}

MemoryReader reader(Map<String, Object?> m, Map<String, String> termsByPath) {
  final files = <String, Uint8List>{
    'model_manifest.json': bytes(jsonEncode(m)),
  };
  for (final entry in termsByPath.entries) {
    files[entry.key] = bytes(entry.value);
  }
  return MemoryReader(files);
}

MemoryReader rawReader(String rawJson, Map<String, String> termsByPath) {
  final files = <String, Uint8List>{'model_manifest.json': bytes(rawJson)};
  for (final entry in termsByPath.entries) {
    files[entry.key] = bytes(entry.value);
  }
  return MemoryReader(files);
}

void main() {
  test('manifest language routes use the app structural parser', () async {
    const rejected = <String>[
      'en-u',
      'de-1996-1996',
      'en-u-ca-gregory-u-nu-latn',
    ];
    for (final tag in rejected) {
      final reviewed = <VerifiedTerms>[];
      final manifest = fullManifest(
        'Synthetic license',
        mutate: (m) {
          final task = (m['tasks'] as List).first as Map<String, Object?>;
          final languages = task['languages'] as Map<String, Object?>;
          languages['source'] = [tag];
          languages['target'] = [tag];
          languages['routes'] = [
            {'source': tag, 'target': tag, 'evidence': 'user'},
          ];
          return m;
        },
      );
      await expectLater(
        const ModelTermsImport().run(
          reader(manifest, {'license/terms.txt': 'Synthetic license'}),
          (terms) async {
            reviewed.add(terms);
            return true;
          },
        ),
        throwsA(isA<FormatException>()),
      );
      expect(reviewed, isEmpty);
    }
  });

  test(
    'valid structural language tags stay importable and canonicalize',
    () async {
      const accepted = <String, String>{
        'en': 'en',
        'sr-Latn-RS-u-nu-latn': 'sr-latn-rs-u-nu-latn',
        'ja-JP-u-ca-japanese': 'ja-jp-u-ca-japanese',
        'de-DE-1996': 'de-de-1996',
        'en-CA-x-ca': 'en-ca-x-ca',
        'en-a-bbb-x-a-ccc': 'en-a-bbb-x-a-ccc',
      };
      for (final entry in accepted.entries) {
        VerifiedTerms? reviewed;
        final manifest = fullManifest(
          'Synthetic license',
          mutate: (m) {
            final task = (m['tasks'] as List).first as Map<String, Object?>;
            final languages = task['languages'] as Map<String, Object?>;
            languages['source'] = [entry.key];
            languages['target'] = [entry.key];
            languages['routes'] = [
              {'source': entry.key, 'target': entry.key, 'evidence': 'user'},
            ];
            return m;
          },
        );
        final authorization = await const ModelTermsImport().run(
          reader(manifest, {'license/terms.txt': 'Synthetic license'}),
          (terms) async {
            reviewed = terms;
            return true;
          },
        );
        expect(authorization, isNotNull);
        expect(
          reviewed!.capabilities.tasks.single.sourceLanguages.single,
          entry.value,
        );
        expect(
          reviewed!.capabilities.tasks.single.routes.single.source,
          entry.value,
        );
      }
    },
  );

  test(
    'manifest boundary accepts a grandfathered tag as declared data',
    () async {
      const tag = 'I-KLINGON';
      VerifiedTerms? reviewed;
      final manifest = fullManifest(
        'Synthetic license',
        mutate: (m) {
          final task = (m['tasks'] as List).first as Map<String, Object?>;
          final languages = task['languages'] as Map<String, Object?>;
          languages['source'] = [tag];
          languages['target'] = [tag];
          languages['routes'] = [
            {'source': tag, 'target': tag, 'evidence': 'user'},
          ];
          return m;
        },
      );
      final authorization = await const ModelTermsImport().run(
        reader(manifest, {'license/terms.txt': 'Synthetic license'}),
        (terms) async {
          reviewed = terms;
          return true;
        },
      );
      expect(authorization, isNotNull);
      final declared = reviewed!.capabilities.tasks.single;
      expect(declared.sourceLanguages, ['i-klingon']);
      expect(declared.targetLanguages, ['i-klingon']);
      expect(declared.routes.single.source, 'i-klingon');
      expect(declared.routes.single.target, 'i-klingon');
    },
  );

  test(
    'review only after verified manifest and terms; approval is digest-bound',
    () async {
      const terms = 'Synthetic license';
      final r = reader(fullManifest(terms), {'license/terms.txt': terms});
      VerifiedTerms? seen;
      final a = await const ModelTermsImport().run(r, (v) async {
        seen = v;
        return true;
      });
      expect(r.requests, ['model_manifest.json', 'license/terms.txt']);
      expect(r.requestLimits, [1024 * 1024, bytes(terms).length]);
      // No weight path is ever requested.
      expect(r.requests.contains('weights.bin'), isFalse);
      expect(seen!.documents.single.text, terms);
      expect(seen!.documents.single.usageRequirements, ['Use locally']);
      expect(seen!.modelId, 'test-model');
      expect(seen!.publisher, 'fixture');
      expect(seen!.verifiedTermsFileCount, 1);
      expect(
        a!.manifestDigest,
        sha256.convert(r.files['model_manifest.json']!).toString(),
      );
      expect(a.termsDigest, isNotEmpty);
      expect(a.modelId, seen!.modelId);
      expect(a.modelId, 'test-model');
    },
  );
  test('authorization exposes only declared non-terms metadata', () async {
    const terms = 'Synthetic license';
    final r = reader(fullManifest(terms), {'license/terms.txt': terms});
    VerifiedTerms? seen;
    final authorization = await const ModelTermsImport().run(r, (v) async {
      seen = v;
      return true;
    });

    final declared = seen!.declaredFiles.single;
    expect(declared.path, 'weights.bin');
    expect(declared.role, 'weights');
    expect(declared.sizeBytes, 8);
    expect(declared.sha256, 'a' * 64);
    expect(authorization!.declaredFiles.single.path, 'weights.bin');
    expect(authorization.declaredFiles.single.sizeBytes, 8);
    expect(seen!.declaredFiles.map((file) => file.toPlatformArguments()), [
      {'path': 'weights.bin', 'sizeBytes': 8, 'sha256': 'a' * 64},
    ]);
    // Declaring files never opens them during terms review.
    expect(r.requests, ['model_manifest.json', 'license/terms.txt']);
  });

  test(
    'reviewer runs only after every declared terms file is verified',
    () async {
      const first = 'First terms';
      const second = 'Second terms';
      final h1 = sha256.convert(bytes(first)).toString();
      final h2 = sha256.convert(bytes(second)).toString();
      final manifest = fullManifest(
        first,
        extraTermsFiles: [
          {
            'path': 'license/more.txt',
            'role': 'terms',
            'sha256': h2,
            'size_bytes': bytes(second).length,
          },
        ],
        termsEntries: [
          {
            'id': 'first-terms',
            'text_file': 'license/terms.txt',
            'text_sha256': h1,
            'consent': 'explicit',
            'usage_requirements': ['Use locally'],
            'required_attributions': [],
            'covered_files': ['weights.bin', 'license/terms.txt'],
          },
          {
            'id': 'second-terms',
            'text_file': 'license/more.txt',
            'text_sha256': h2,
            'consent': 'explicit',
            'usage_requirements': [],
            'required_attributions': ['Attribution Y'],
            'covered_files': ['license/more.txt', 'weights.bin'],
          },
        ],
      );
      // Fix the storage total for the two-terms fixture.
      (manifest['resources'] as Map)['storage_bytes'] =
          8 + bytes(first).length + bytes(second).length;
      // The aggregate bound rejects before reading any terms bytes.
      final limitedReader = reader(manifest, {
        'license/terms.txt': first,
        'license/more.txt': second,
      });
      await expectLater(
        const ModelTermsImport(maxTotalTermsBytes: 5)
            .run(limitedReader, (_) async => true),
        throwsA(isA<FormatException>()),
      );
      expect(limitedReader.requests, ['model_manifest.json']);
      // covered_files must cover every file; union here covers all three.
      final r = reader(manifest, {
        'license/terms.txt': first,
        'license/more.txt': second,
      });
      final seenRequestsAtReview = <List<String>>[];
      VerifiedTerms? seen;
      final a = await const ModelTermsImport().run(r, (v) async {
        seen = v;
        seenRequestsAtReview.add(List.of(r.requests));
        return true;
      });
      expect(seen!.documents, hasLength(2));
      // Reviewer saw both verified documents.
      expect(seen!.documents.map((d) => d.text), [first, second]);
      // Both terms files were read before the reviewer ran.
      expect(seenRequestsAtReview.single, [
        'model_manifest.json',
        'license/terms.txt',
        'license/more.txt',
      ]);
      expect(seen!.verifiedTermsFileCount, 2);
      expect(r.requests.contains('weights.bin'), isFalse);
      expect(a, isNotNull);
    },
  );
  test('termsDigest is independent of terms entry order', () async {
    const first = 'First terms';
    const second = 'Second terms';
    final firstHash = sha256.convert(bytes(first)).toString();
    final secondHash = sha256.convert(bytes(second)).toString();
    final firstEntry = <String, Object?>{
      'id': 'first-terms',
      'text_file': 'license/terms.txt',
      'text_sha256': firstHash,
      'consent': 'explicit',
      'usage_requirements': ['Use locally'],
      'required_attributions': [],
      'covered_files': ['weights.bin', 'license/terms.txt'],
    };
    final secondEntry = <String, Object?>{
      'id': 'second-terms',
      'text_file': 'license/more.txt',
      'text_sha256': secondHash,
      'consent': 'explicit',
      'usage_requirements': [],
      'required_attributions': ['Attribution Y'],
      'covered_files': ['license/more.txt', 'weights.bin'],
    };
    Map<String, Object?> manifest(List<Map<String, Object?>> entries) =>
        fullManifest(
          first,
          extraTermsFiles: [
            {
              'path': 'license/more.txt',
              'role': 'terms',
              'sha256': secondHash,
              'size_bytes': bytes(second).length,
            },
          ],
          termsEntries: entries,
        );
    final termsByPath = {
      'license/terms.txt': first,
      'license/more.txt': second,
    };
    final forward = reader(manifest([firstEntry, secondEntry]), termsByPath);
    final reverse = reader(manifest([secondEntry, firstEntry]), termsByPath);
    VerifiedTerms? forwardReview;
    VerifiedTerms? reverseReview;
    await const ModelTermsImport().run(forward, (v) async {
      forwardReview = v;
      return true;
    });
    await const ModelTermsImport().run(reverse, (v) async {
      reverseReview = v;
      return true;
    });

    expect(forwardReview, isNotNull);
    expect(reverseReview, isNotNull);
    final forwardTerms = forwardReview!;
    final reverseTerms = reverseReview!;
    expect(forwardTerms.termsDigest, reverseTerms.termsDigest);
    // Documents still follow manifest order in both imports.
    expect(forwardTerms.documents.map((d) => d.id), [
      'first-terms',
      'second-terms',
    ]);
    expect(reverseTerms.documents.map((d) => d.id), [
      'second-terms',
      'first-terms',
    ]);
    expect(reverseTerms.documents.map((d) => d.text), [second, first]);
    // Read order is unchanged as well.
    expect(forward.requests, [
      'model_manifest.json',
      'license/terms.txt',
      'license/more.txt',
    ]);
    expect(reverse.requests, [
      'model_manifest.json',
      'license/more.txt',
      'license/terms.txt',
    ]);
  });
  test('multiple term records may share one verified terms file', () async {
    const terms = 'Shared synthetic terms';
    final digest = sha256.convert(bytes(terms)).toString();
    final manifest = fullManifest(
      terms,
      termsEntries: [
        {
          'id': 'license-a',
          'text_file': 'license/terms.txt',
          'text_sha256': digest,
          'consent': 'explicit',
          'usage_requirements': ['Use locally'],
          'required_attributions': [],
          'covered_files': ['weights.bin', 'license/terms.txt'],
        },
        {
          'id': 'license-b',
          'text_file': 'license/terms.txt',
          'text_sha256': digest,
          'consent': 'explicit',
          'usage_requirements': [],
          'required_attributions': ['Attribution B'],
          'covered_files': ['license/terms.txt', 'weights.bin'],
        },
      ],
    );
    final r = reader(manifest, {'license/terms.txt': terms});
    VerifiedTerms? review;
    final authorization = await const ModelTermsImport().run(r, (value) async {
      review = value;
      return true;
    });

    expect(authorization, isNotNull);
    expect(r.requests, ['model_manifest.json', 'license/terms.txt']);
    expect(review!.documents, hasLength(2));
    expect(review!.documents.map((document) => document.id), [
      'license-a',
      'license-b',
    ]);
    expect(review!.verifiedTermsFileCount, 1);
  });
  test('storage size aggregation rejects integer overflow', () async {
    const terms = 'terms';
    final manifest = fullManifest(
      terms,
      mutate: (value) {
        (value['files'] as List).first['size_bytes'] = 0x7fffffffffffffff;
        (value['resources'] as Map)['storage_bytes'] = 0x7fffffffffffffff;
        return value;
      },
    );
    final r = reader(manifest, {'license/terms.txt': terms});
    var called = false;
    await expectLater(
      const ModelTermsImport().run(r, (_) async {
        called = true;
        return true;
      }),
      throwsA(isA<FormatException>()),
    );
    expect(called, isFalse);
    expect(r.requests, ['model_manifest.json']);
  });
  test('byte counts require exact JSON integer syntax', () async {
    const terms = 'terms';
    const marker = 987654321;
    const fields = [
      'size_bytes',
      'storage_bytes',
      'peak_host_bytes',
      'peak_accelerator_bytes',
    ];
    for (final key in fields) {
      for (final invalid in <Object?>[0.0, 1.5, marker]) {
        final encoded = jsonEncode(
          fullManifest(
            terms,
            mutate: (m) {
              if (key == 'size_bytes') {
                (m['files'] as List).first[key] = invalid;
              } else {
                (m['resources'] as Map)[key] = invalid;
              }
              return m;
            },
          ),
        );
        // Dart int is signed 64-bit, so 2^63 is injected as a raw JSON literal.
        final literal = invalid == marker ? '9223372036854775808' : '$invalid';
        final raw = invalid == marker
            ? encoded.replaceAll('$marker', literal)
            : encoded;
        expect(raw.contains('"$key":$literal'), isTrue, reason: key);
        final r = MemoryReader({
          'model_manifest.json': bytes(raw),
          'license/terms.txt': bytes(terms),
        });
        var called = false;
        await expectLater(
          const ModelTermsImport().run(r, (_) async {
            called = true;
            return true;
          }),
          throwsA(isA<FormatException>()),
          reason: '$key rejects $literal',
        );
        expect(called, isFalse, reason: '$key rejects $literal');
        expect(r.requests, ['model_manifest.json'], reason: key);
      }
    }
    // Valid integers, including the signed-64-bit maximum for peak fields,
    // still import.
    final accepted = fullManifest(
      terms,
      mutate: (m) {
        (m['files'] as List).first['size_bytes'] = 16;
        (m['resources'] as Map)['storage_bytes'] = 16 + bytes(terms).length;
        (m['resources'] as Map)['peak_host_bytes'] = 0x7fffffffffffffff;
        (m['resources'] as Map)['peak_accelerator_bytes'] = 0x7fffffffffffffff;
        return m;
      },
    );
    final r = reader(accepted, {'license/terms.txt': terms});
    expect(await const ModelTermsImport().run(r, (_) async => true), isNotNull);
  });
  test('missing manifest is a verification failure, not a decline', () async {
    var called = false;
    await expectLater(
      const ModelTermsImport().run(MemoryReader({}), (_) async {
        called = true;
        return true;
      }),
      throwsA(isA<FormatException>()),
    );
    expect(called, isFalse);
  });
  test('malformed manifest never invokes reviewer', () async {
    final r = MemoryReader({'model_manifest.json': bytes('{')});
    var called = false;
    await expectLater(
      const ModelTermsImport().run(r, (_) async {
        called = true;
        return true;
      }),
      throwsA(anything),
    );
    expect(called, isFalse);
  });
  test('duplicate top-level JSON member never invokes reviewer', () async {
    const terms = 'terms';
    final encoded = jsonEncode(fullManifest(terms));
    final raw =
        '${encoded.substring(0, encoded.length - 1)},'
        '"display_name":"shadow"}';
    final r = rawReader(raw, {'license/terms.txt': terms});
    var called = false;
    await expectLater(
      const ModelTermsImport().run(r, (_) async {
        called = true;
        return true;
      }),
      throwsA(
        isA<FormatException>().having(
          (e) => e.message,
          'message',
          'Duplicate JSON member name',
        ),
      ),
    );
    expect(called, isFalse);
    expect(r.requests, ['model_manifest.json']);
  });
  test('duplicate nested JSON member never invokes reviewer', () async {
    const terms = 'terms';
    final raw = jsonEncode(fullManifest(terms))
        .replaceFirst('"engine_id":', '"engine_id":"shadow","engine_id":');
    final r = rawReader(raw, {'license/terms.txt': terms});
    var called = false;
    await expectLater(
      const ModelTermsImport().run(r, (_) async {
        called = true;
        return true;
      }),
      throwsA(
        isA<FormatException>().having(
          (e) => e.message,
          'message',
          'Duplicate JSON member name',
        ),
      ),
    );
    expect(called, isFalse);
    expect(r.requests, ['model_manifest.json']);
  });
  test('escaped spelling of a JSON member name collides', () async {
    const terms = 'terms';
    final raw = jsonEncode(fullManifest(terms))
        .replaceFirst('"role":', r'"role":"shadow","r\u006fle":');
    final r = rawReader(raw, {'license/terms.txt': terms});
    var called = false;
    await expectLater(
      const ModelTermsImport().run(r, (_) async {
        called = true;
        return true;
      }),
      throwsA(
        isA<FormatException>().having(
          (e) => e.message,
          'message',
          'Duplicate JSON member name',
        ),
      ),
    );
    expect(called, isFalse);
    expect(r.requests, ['model_manifest.json']);
  });
  test('repeated non-key JSON strings stay importable', () async {
    const terms = 'terms';
    final manifest = fullManifest(
      terms,
      mutate: (m) {
        m['publisher'] = 'id'; // Value spelling like a member name.
        final entry = (m['terms'] as List).first as Map<String, Object?>;
        entry['usage_requirements'] = ['role', 'role'];
        entry['required_attributions'] = ['terms', 'terms'];
        return m;
      },
    );
    final r = reader(manifest, {'license/terms.txt': terms});
    VerifiedTerms? reviewed;
    final authorization = await const ModelTermsImport().run(r, (v) async {
      reviewed = v;
      return true;
    });
    expect(authorization, isNotNull);
    final seen = reviewed!;
    expect(seen.publisher, 'id');
    expect(seen.documents.single.usageRequirements, ['role', 'role']);
    expect(seen.documents.single.attributions, ['terms', 'terms']);
  });
  test(
    'unique escaped JSON member names keep the same authorization',
    () async {
      const terms = 'terms';
      final canonical = jsonEncode(fullManifest(terms));
      final escaped = canonical.replaceFirst(
        '"display_name":',
        r'"di\u0073play_name":',
      );
      final baseline = reader(fullManifest(terms), {
        'license/terms.txt': terms,
      });
      final raw = rawReader(escaped, {'license/terms.txt': terms});
      VerifiedTerms? baselineReview;
      VerifiedTerms? escapedReview;
      final baselineAuth = await const ModelTermsImport().run(baseline, (
        v,
      ) async {
        baselineReview = v;
        return true;
      });
      final escapedAuth = await const ModelTermsImport().run(raw, (v) async {
        escapedReview = v;
        return true;
      });
      expect(baselineAuth, isNotNull);
      expect(escapedAuth, isNotNull);
      final escapedSeen = escapedReview!;
      expect(escapedSeen.modelName, 'Test model');
      expect(escapedSeen.termsDigest, baselineReview!.termsDigest);
      expect(
        escapedAuth!.declaredFiles.map((file) => file.toPlatformArguments()),
        baselineAuth!.declaredFiles.map((file) => file.toPlatformArguments()),
      );
      // The digest still binds the exact raw bytes, escaped spelling included.
      expect(
        escapedAuth.manifestDigest,
        sha256.convert(bytes(escaped)).toString(),
      );
      expect(escapedAuth.manifestDigest, isNot(baselineAuth.manifestDigest));
    },
  );
  test('strict schema failures never invoke reviewer', () async {
    const terms = 'terms';
    final h = sha256.convert(bytes(terms)).toString();
    final cases = <Map<String, Object?>>[
      // Missing mandatory executor/tasks/resources.
      {
        'id': 'test-model',
        'display_name': 'Test model',
        'publisher': 'fixture',
        'files': [
          {
            'path': 'weights.bin',
            'role': 'weights',
            'sha256': 'a' * 64,
            'size_bytes': 8,
          },
        ],
        'terms': [],
      },
      // Unexpected top-level property.
      fullManifest(terms, mutate: (m) => {...m, 'extra': 1}),
      // Bad manifest id pattern.
      fullManifest(terms, mutate: (m) => {...m, 'id': 'Bad ID'}),
      // Duplicate file path.
      fullManifest(
        terms,
        mutate: (m) {
          final files = List.of(m['files'] as List);
          files.add((files.first as Map).map((k, v) => MapEntry(k, v)));
          return {...m, 'files': files};
        },
      ),
      // Storage total mismatch.
      fullManifest(
        terms,
        mutate: (m) => {
          ...m,
          'resources': {
            'storage_bytes': 999,
            'peak_host_bytes': 0,
            'peak_accelerator_bytes': 0,
            'basis': 'declared',
            'conditions': 'fixture',
          },
        },
      ),
      // Duplicate terms id.
      fullManifest(
        terms,
        extraTermsFiles: [
          {
            'path': 'license/more.txt',
            'role': 'terms',
            'sha256': h,
            'size_bytes': bytes(terms).length,
          },
        ],
        termsEntries: [
          {
            'id': 'dup',
            'text_file': 'license/terms.txt',
            'text_sha256': h,
            'consent': 'explicit',
            'usage_requirements': [],
            'required_attributions': [],
            'covered_files': ['weights.bin', 'license/terms.txt'],
          },
          {
            'id': 'dup',
            'text_file': 'license/more.txt',
            'text_sha256': h,
            'consent': 'explicit',
            'usage_requirements': [],
            'required_attributions': [],
            'covered_files': ['license/more.txt'],
          },
        ],
      ),
      // Duplicate covered path within one entry.
      fullManifest(
        terms,
        mutate: (m) {
          final termsList = (m['terms'] as List)
              .map((e) => Map<String, Object?>.of(e as Map<String, dynamic>))
              .toList();
          termsList[0]['covered_files'] = ['weights.bin', 'weights.bin'];
          return {...m, 'terms': termsList};
        },
      ),
      // Incomplete coverage: weights.bin uncovered.
      fullManifest(
        terms,
        mutate: (m) {
          final termsList = (m['terms'] as List)
              .map((e) => Map<String, Object?>.of(e as Map<String, dynamic>))
              .toList();
          termsList[0]['covered_files'] = ['license/terms.txt'];
          return {...m, 'terms': termsList};
        },
      ),
      // File entry with unexpected property.
      fullManifest(
        terms,
        mutate: (m) {
          final files = (m['files'] as List)
              .map((e) => Map<String, Object?>.of(e as Map<String, dynamic>))
              .toList();
          files[0]['unexpected'] = true;
          return {...m, 'files': files};
        },
      ),
    ];
    for (var i = 0; i < cases.length; i++) {
      final r = reader(cases[i], {'license/terms.txt': terms});
      var called = false;
      await expectLater(
        const ModelTermsImport().run(r, (_) async {
          called = true;
          return true;
        }),
        throwsA(anything),
        reason: 'case $i',
      );
      expect(called, isFalse, reason: 'case $i');
    }
  });
  test(
    'unexpected manifest keys are rejected without echoing caller content',
    () async {
      const secret = 'private-draft-secret';
      final topLevel = reader(
        fullManifest('terms', mutate: (m) => {...m, secret: 1}),
        {'license/terms.txt': 'terms'},
      );
      await expectLater(
        const ModelTermsImport().run(topLevel, (_) async => true),
        throwsA(
          isA<FormatException>().having(
            (e) => e.message,
            'message',
            'Unexpected manifest.<rejected>',
          ),
        ),
      );
      final route = reader(
        fullManifest(
          'terms',
          mutate: (m) {
            final tasks = (m['tasks'] as List)
                .map((e) => Map<String, Object?>.of(e as Map<String, dynamic>))
                .toList();
            final task = Map<String, Object?>.of(tasks[0]);
            final languages = Map<String, Object?>.of(
              task['languages'] as Map<String, dynamic>,
            );
            final routes = (languages['routes'] as List)
                .map((e) => Map<String, Object?>.of(e as Map<String, dynamic>))
                .toList();
            routes[0][secret] = 1;
            languages['routes'] = routes;
            task['languages'] = languages;
            tasks[0] = task;
            return {...m, 'tasks': tasks};
          },
        ),
        {'license/terms.txt': 'terms'},
      );
      await expectLater(
        const ModelTermsImport().run(route, (_) async => true),
        throwsA(
          isA<FormatException>().having(
            (e) => e.message,
            'message',
            'Unexpected route.<rejected>',
          ),
        ),
      );
    },
  );
  test('hash size and unsafe binding failures never invoke reviewer', () async {
    for (final m in [
      fullManifest('terms', hash: 'b' * 64),
      fullManifest('terms', size: 99),
      fullManifest('terms', path: '../terms.txt'),
    ]) {
      final r = reader(m, {'license/terms.txt': 'terms'});
      var called = false;
      await expectLater(
        const ModelTermsImport().run(r, (_) async {
          called = true;
          return true;
        }),
        throwsA(anything),
      );
      expect(called, isFalse);
      expect(r.requests.contains('weights.bin'), isFalse);
    }
  });
  test(
    'case-colliding declared paths are rejected before any package read',
    () async {
      const terms = 'fixture terms';
      final manifest = fullManifest(
        terms,
        mutate: (m) {
          final files = (m['files'] as List)
              .map((e) => Map<String, Object?>.of(e as Map<String, dynamic>))
              .toList();
          final termsFile = files[1];
          final collision = Map<String, Object?>.of(termsFile);
          collision['path'] = (termsFile['path'] as String).toUpperCase();
          files.add(collision);
          final resources = m['resources'] as Map<String, Object?>;
          return {
            ...m,
            'files': files,
            'resources': {
              ...resources,
              'storage_bytes':
                  (resources['storage_bytes'] as int) +
                  (termsFile['size_bytes'] as int),
            },
          };
        },
      );
      final r = reader(manifest, {'license/terms.txt': terms});
      await expectLater(
        const ModelTermsImport().run(r, (_) async => true),
        throwsA(
          isA<FormatException>().having(
            (e) => e.message,
            'message',
            'Duplicate file path',
          ),
        ),
      );
      expect(r.requests, ['model_manifest.json']);
    },
  );
  test(
    'non-ASCII declared paths are rejected before any package read',
    () async {
      const terms = 'fixture terms';
      final nfc = 'license/caf\u00e9.txt';
      final nfd = 'license/cafe\u0301.txt';
      final manifest = fullManifest(
        terms,
        mutate: (m) {
          final files = (m['files'] as List)
              .map((e) => Map<String, Object?>.of(e as Map<String, dynamic>))
              .toList();
          final termsFile = files[1];
          final first = Map<String, Object?>.of(termsFile);
          final second = Map<String, Object?>.of(termsFile);
          first['path'] = nfc;
          second['path'] = nfd;
          files
            ..removeAt(1)
            ..add(first)
            ..add(second);
          final resources = m['resources'] as Map<String, Object?>;
          final size = termsFile['size_bytes'] as int;
          // Keep the mutated manifest otherwise valid: both canonically
          // equivalent paths are declared, hashed, covered and counted. Without
          // the ASCII-only rule this manifest succeeds and reads both terms
          // files, so the assertion below genuinely guards that rule.
          return {
            ...m,
            'files': files,
            'resources': {
              ...resources,
              'storage_bytes': (resources['storage_bytes'] as int) + size,
            },
            'terms': [
              {
                'id': 'test-license',
                'text_file': nfc,
                'text_sha256': termsFile['sha256'],
                'consent': 'explicit',
                'usage_requirements': ['Use locally'],
                'required_attributions': ['Attribution X'],
                'covered_files': ['weights.bin', nfc],
              },
              {
                'id': 'test-license-nfd',
                'text_file': nfd,
                'text_sha256': termsFile['sha256'],
                'consent': 'explicit',
                'usage_requirements': ['Use locally'],
                'required_attributions': ['Attribution X'],
                'covered_files': ['weights.bin', nfd],
              },
            ],
          };
        },
      );
      final r = reader(manifest, {nfc: terms, nfd: terms});
      await expectLater(
        const ModelTermsImport().run(r, (_) async => true),
        throwsA(
          isA<FormatException>().having(
            (e) => e.message,
            'message',
            'Invalid file path',
          ),
        ),
      );
      expect(r.requests, ['model_manifest.json']);
    },
  );
  test(
    'reviewed manifest id is carried and validated on the authorization',
    () async {
      const terms = 'Synthetic license';
      const reviewedId = 'reviewed-model.1';
      final manifest = fullManifest(
        terms,
        mutate: (m) => <String, Object?>{...m, 'id': reviewedId},
      );
      final authorization = await const ModelTermsImport().run(
        reader(manifest, {'license/terms.txt': terms}),
        (_) async => true,
      );

      expect(authorization!.modelId, reviewedId);
      expect(
        () => EphemeralModelAuthorization('a' * 64, 'b' * 64, 'Invalid.Model'),
        throwsArgumentError,
      );
      expect(
        () => EphemeralModelAuthorization('a' * 64, 'b' * 64, 'valid-model'),
        returnsNormally,
      );
    },
  );

  test('decline gives no approval and never reads weights', () async {
    const terms = 'terms';
    final r = reader(fullManifest(terms), {'license/terms.txt': terms});
    final a = await const ModelTermsImport().run(r, (_) async => false);
    expect(a, isNull);
    expect(r.requests, ['model_manifest.json', 'license/terms.txt']);
    expect(r.requests.contains('weights.bin'), isFalse);
  });

  test(
    'review and authorization bind owned manifest bytes before later reads',
    () async {
      const terms = 'terms';
      final manifestBytes = bytes(jsonEncode(fullManifest(terms)));
      final expectedDigest = sha256
          .convert(Uint8List.fromList(manifestBytes))
          .toString();
      final r = ReusingManifestReader(manifestBytes, bytes(terms));
      VerifiedTerms? seen;
      final authorization = await const ModelTermsImport().run(r, (
        review,
      ) async {
        seen = review;
        return true;
      });

      expect(r.requests, ['model_manifest.json', 'license/terms.txt']);
      expect(
        sha256.convert(manifestBytes).toString(),
        isNot(expectedDigest),
        reason: 'reader must actually mutate the lent buffer',
      );
      expect(seen!.manifestDigest, expectedDigest);
      expect(authorization!.manifestDigest, expectedDigest);
    },
  );
}
