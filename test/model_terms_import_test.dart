import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kotoha/model_capabilities.dart';
import 'package:kotoha/model_terms_import.dart';

import 'support/hex_bytes.dart';
import 'support/synthetic_model_package.dart';

/// Lends a mutable buffer and reuses it during the signature read.
class ReusingManifestReader implements PackageReader {
  ReusingManifestReader(this.manifest, this.terms)
    : signature = signManifest(manifest);

  final Uint8List manifest;
  final Uint8List terms, signature;
  final requests = <String>[];

  @override
  Future<Uint8List?> readDirectoryFile(String path, int maxBytes) async {
    requests.add(path);
    if (path == 'model_manifest.json') return manifest;
    if (path != 'model_manifest.sig') return terms;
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
    return signature;
  }
}

class PlamoFixtureReader implements PackageReader {
  PlamoFixtureReader(this.directory);

  final Directory directory;
  final requests = <String>[];

  @override
  Future<Uint8List?> readDirectoryFile(String path, int maxBytes) async {
    requests.add(path);
    final digest = switch (path) {
      'LICENSE/en' =>
        '0a91796807d0f1641a0543f2ace9a973190d3acd71a6336251988af410d6c2f7',
      'LICENSE/ja' =>
        '835e967f5a744c4a337e474f9f23a4cb879a6ac442fcc3e3a557df07d561c68a',
      _ => null,
    };
    if (digest == null) return null;
    final bytes = await File('${directory.path}/$digest').readAsBytes();
    return bytes.length <= maxBytes ? bytes : null;
  }
}

class ErrorOnSignatureReader extends MemoryReader {
  ErrorOnSignatureReader(super.files);

  @override
  Future<Uint8List?> readDirectoryFile(String path, int maxBytes) async {
    if (path == 'model_manifest.sig') {
      requests.add(path);
      requestLimits.add(maxBytes);
      throw StateError('synthetic reader failure');
    }
    return super.readDirectoryFile(path, maxBytes);
  }
}

const _wrongPublicKey = // RFC 8032 section 7.1, TEST 2.
    '3d4017c3e843895a92b70aa74d1b7ebc9c982ccf2ec4968cc0cd55f12af4660c';

Map<String, String> _key(String publisher, String hex) => {
  'publisher': publisher,
  'public_key_hex': hex,
};

const _invalidSignature = 'Invalid model manifest signature';
const _invalidTrust = 'Invalid model manifest trust configuration';

Future<void> _rejectBeforeReview(
  ModelTermsImport importer,
  MemoryReader reader,
  String message, {
  List<String> requests = manifestRequests,
}) async {
  await expectLater(
    importer.run(reader, (_) async => fail('review must not be invoked')),
    throwsA(
      isA<FormatException>()
          .having((e) => e.message, 'message', message)
          .having((e) => e.source, 'source', isNull),
    ),
  );
  expect(reader.requests, requests);
}

/// Reads a manifest with a single default terms file.
MemoryReader _singleTermsReader(String terms) =>
    reader(fullManifest(terms), {'license/terms.txt': terms});

/// Expects only the manifest, signature and single terms reads.
void _expectTermsRead(MemoryReader reader) {
  expect(reader.requests, [...manifestRequests, 'license/terms.txt']);
}

/// Copies manifest rows so mutations do not alias the built manifest.
List<Map<String, Object?>> _cloneRows(Object? rows) => (rows as List)
    .map((e) => Map<String, Object?>.of(e as Map<String, dynamic>))
    .toList();

/// Overrides the manifest language routes with a single user-evidence route.
Map<String, Object?> _withRoutes(
  Map<String, Object?> manifest,
  String source,
  String target,
) {
  final task = (manifest['tasks'] as List).first as Map<String, Object?>;
  final languages = task['languages'] as Map<String, Object?>;
  languages['source'] = [source];
  languages['target'] = [target];
  languages['routes'] = [
    {'source': source, 'target': target, 'evidence': 'user'},
  ];
  return manifest;
}

void main() {
  test(
    'RFC 8032 vector verifies; changed message and noncanonical S fail',
    () async {
      // TEST 1 has an empty message (not a manifest), so a successful signature
      // check reaches JSON decoding and fails there, before any terms read.
      const r =
          'e5564300c360ac729086e2cc806e828a84877f1eb8e5d974d873e06522490155';
      const s =
          '5fb8821590a33bacc61e39701cf9b46bd25bf5f0595bbe24655141438e7a100b';
      const sPlusL =
          '4c8c7872aa064e049dbb3013fbf29380d25bf5f0595bbe24655141438e7a101b';
      MemoryReader vector(Uint8List message, String scalar) => MemoryReader({
        'model_manifest.json': message,
        'model_manifest.sig': hexBytes('$r$scalar'),
      });

      final known = vector(Uint8List(0), s);
      await expectLater(
        fixtureImporter.run(
          known,
          (_) async => fail('empty manifest reached review'),
        ),
        throwsA(
          isA<FormatException>().having((e) => e.source, 'JSON source', ''),
        ),
      );
      expect(known.requests, manifestRequests);
      await _rejectBeforeReview(
        fixtureImporter,
        vector(bytes('x'), s),
        _invalidSignature,
      );
      // S + L still has its high three bits clear: a high-bit mask is insufficient.
      expect(hexBytes(sPlusL).last & 0xe0, 0);
      await _rejectBeforeReview(
        fixtureImporter,
        vector(Uint8List(0), sPlusL),
        _invalidSignature,
      );
    },
  );

  test(
    'non-ASCII manifest and trailing newline are verified as exact bytes',
    () async {
      const terms = 'Terms';
      const name = 'ことは → العربية';
      final json = jsonEncode(
        fullManifest(terms, mutate: (m) => {...m, 'display_name': name}),
      );
      final package = rawReader('$json\n', {'license/terms.txt': terms});
      final importer = ModelTermsImport(
        trustedKeysJson: jsonEncode([
          _key('fixture', _wrongPublicKey),
          _key('fixture', rfcPublicKey),
        ]),
      );
      final authorization = await importer.run(package, (review) async {
        expect(review.modelName, name);
        expect(review.publisher, 'fixture');
        return true;
      });
      expect(
        authorization!.manifestDigest,
        sha256.convert(bytes('$json\n')).toString(),
      );
      _expectTermsRead(package);

      final changed = MemoryReader({
        ...package.files,
        'model_manifest.json': bytes(json),
      });
      await _rejectBeforeReview(importer, changed, _invalidSignature);
    },
  );

  test(
    'PLaMo local import rejects changed license bytes before acceptance',
    () async {
      final reader = MemoryReader({
        'LICENSE/en': bytes('not the pinned license'),
      });
      var modelVerified = false;
      var reviewed = false;
      await expectLater(
        const ModelTermsImport().runUserLocalPlamo(
          reader,
          (_) async {
            modelVerified = true;
            return true;
          },
          (_) async {
            reviewed = true;
            return true;
          },
        ),
        throwsA(isA<FormatException>()),
      );
      expect(reader.requests, ['LICENSE/en']);
      expect(modelVerified, isFalse);
      expect(reviewed, isFalse);
    },
  );

  test(
    'PLaMo local import binds pinned fixture bytes before acceptance',
    () async {
      const modelDigest =
          '70891ec70dc7ab4205745a38307867c2881b99239f20327927633abfe4bc9ec6';
      const modelSize = 573126848;
      final fixtureDirectory = Directory(
        Platform.environment['KOTOHA_PLAMO_FIXTURE_DIR']!,
      );
      final reader = PlamoFixtureReader(fixtureDirectory);
      var modelVerified = false;
      var reviewerCalled = false;

      final authorization = await const ModelTermsImport().runUserLocalPlamo(
        reader,
        (files) async {
          if (files.length != 1) return false;
          final declared = files.single;
          if (declared.path != 'plamo-3-translate-0.8b-Q4_K_M.gguf' ||
              declared.role != 'weights' ||
              declared.sizeBytes != modelSize ||
              declared.sha256 != modelDigest) {
            return false;
          }
          // This fixture test streams the bytes for evidence; production
          // verifies them natively so model bytes never enter Dart.
          final model = File('${fixtureDirectory.path}/$modelDigest');
          if (await model.length() != modelSize) return false;
          modelVerified =
              (await sha256.bind(model.openRead()).first).toString() ==
              modelDigest;
          return modelVerified;
        },
        (review) async {
          expect(modelVerified, isTrue);
          reviewerCalled = true;
          expect(review.modelId, 'plamo-3-translate-0.8b');
          expect(review.verifiedTermsFileCount, 2);
          expect(review.provenance, ModelPackageProvenance.userLocal);
          expect(review.signatureSha256, isNull);
          return true;
        },
      );

      expect(reader.requests, ['LICENSE/en', 'LICENSE/ja']);
      expect(modelVerified, isTrue);
      expect(reviewerCalled, isTrue);
      expect(authorization, isNotNull);
      expect(authorization!.provenance, ModelPackageProvenance.userLocal);
      expect(authorization.signatureSha256, isNull);
      final localManifest = authorization.localManifestBytes;
      expect(localManifest, isNotNull);
      final manifestOutput =
          Platform.environment['KOTOHA_PLAMO_LOCAL_MANIFEST_OUTPUT'];
      if (manifestOutput != null) {
        await File(manifestOutput).writeAsBytes(localManifest!, flush: true);
        await File('$manifestOutput.terms-digest')
            .writeAsString(authorization.termsDigest, flush: true);
      }
    },
    skip: Platform.environment['KOTOHA_PLAMO_FIXTURE_DIR'] == null,
  );

  test('stored local review rejects a noncanonical local manifest', () async {
    final reader = MemoryReader({'model_manifest.json': bytes('{}')});
    await expectLater(
      const ModelTermsImport().verifyStoredUserLocalPlamo(reader),
      throwsA(isA<FormatException>()),
    );
    expect(reader.requests, ['model_manifest.json']);
  });

  test(
    'signature sidecar must have exactly 64 raw bytes within read bound',
    () async {
      for (final length in [null, 63, 65, 4096]) {
        final package = MemoryReader({
          'model_manifest.json': bytes('{}'),
          if (length != null) 'model_manifest.sig': Uint8List(length),
        });
        await _rejectBeforeReview(fixtureImporter, package, _invalidSignature);
        expect(package.requestLimits, [1024 * 1024, 64]);
      }
    },
  );

  test('empty and malformed deployment trust fail before package reads', () async {
    final package = MemoryReader({});
    await _rejectBeforeReview(
      const ModelTermsImport(),
      package,
      _invalidTrust,
      requests: [],
    );
    for (final config in [
      '',
      '{',
      '{}',
      '[null]',
      '[{"publisher":"fixture"}]',
      '[{"publisher":"","public_key_hex":"$rfcPublicKey"}]',
      '[{"publisher":42,"public_key_hex":"$rfcPublicKey"}]',
      '[{"publisher":"fixture","public_key_hex":"${rfcPublicKey.substring(2)}"}]',
      '[{"publisher":"fixture","public_key_hex":"${rfcPublicKey.toUpperCase()}"}]',
      '[{"publisher":"fixture","public_key_hex":"$rfcPublicKey","extra":true}]',
      r'[{"publisher":"other","\u0070ublisher":"fixture","public_key_hex":"'
          '$rfcPublicKey"}]',
      jsonEncode([
        _key('fixture', rfcPublicKey),
        _key('fixture', rfcPublicKey),
      ]),
      jsonEncode([_key('fixture', rfcPublicKey), _key('other', rfcPublicKey)]),
    ]) {
      await _rejectBeforeReview(
        ModelTermsImport(trustedKeysJson: config),
        package,
        _invalidTrust,
        requests: [],
      );
    }
  });

  test(
    'signed publisher must match the identity assigned to the verifying key',
    () async {
      const terms = 'Terms';
      final package = _singleTermsReader(terms);
      final wrongKey = ModelTermsImport(
        trustedKeysJson: jsonEncode([_key('fixture', _wrongPublicKey)]),
      );
      await _rejectBeforeReview(wrongKey, package, _invalidSignature);
      final wrongPublisher = ModelTermsImport(
        trustedKeysJson: jsonEncode([
          _key('fixture', _wrongPublicKey),
          _key('other', rfcPublicKey),
        ]),
      );
      await _rejectBeforeReview(
        wrongPublisher,
        MemoryReader(package.files),
        'Model manifest publisher does not match signer',
      );
    },
  );

  test(
    'signature reader errors fail with a fixed error before review',
    () async {
      final valid = _singleTermsReader('Terms');
      final package = ErrorOnSignatureReader(valid.files);
      await _rejectBeforeReview(fixtureImporter, package, _invalidSignature);
      expect(package.requestLimits, [1024 * 1024, 64]);
    },
  );

  test('invalid signature blocks even decoding invalid UTF-8', () async {
    final package = MemoryReader({
      'model_manifest.json': Uint8List.fromList([0xff]),
      'model_manifest.sig': Uint8List(64),
    });
    await _rejectBeforeReview(fixtureImporter, package, _invalidSignature);
  });

  test('the root signature is reserved, not a declared file', () async {
    final package = reader(
      fullManifest('Terms', weightsPath: 'MODEL_MANIFEST.SIG'),
      {'license/terms.txt': 'Terms'},
    );
    await _rejectBeforeReview(fixtureImporter, package, 'Invalid file path');
  });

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
        mutate: (m) => _withRoutes(m, tag, tag),
      );
      await expectLater(
        fixtureImporter.run(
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
    'duplicate language routes fail before review even when evidence differs',
    () async {
      final package = reader(
        fullManifest(
          'Synthetic license',
          mutate: (manifest) {
            final task =
                (manifest['tasks'] as List).first as Map<String, Object?>;
            final languages = task['languages'] as Map<String, Object?>;
            languages['routes'] = [
              {'source': 'de', 'target': 'ar', 'evidence': 'user'},
              {'source': 'de', 'target': 'ar', 'evidence': 'provider'},
            ];
            return manifest;
          },
        ),
        {'license/terms.txt': 'Synthetic license'},
      );

      await _rejectBeforeReview(
        fixtureImporter,
        package,
        'Duplicate language route',
      );
    },
  );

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
          mutate: (m) => _withRoutes(m, entry.key, entry.key),
        );
        final authorization = await fixtureImporter.run(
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
        mutate: (m) => _withRoutes(m, tag, tag),
      );
      final authorization = await fixtureImporter.run(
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
      final r = _singleTermsReader(terms);
      VerifiedTerms? seen;
      final a = await fixtureImporter.run(r, (v) async {
        seen = v;
        return true;
      });
      _expectTermsRead(r);
      expect(r.requestLimits, [1024 * 1024, 64, bytes(terms).length]);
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
  test(
    'authorization snapshots all file metadata and the exact signature',
    () async {
      const terms = 'Synthetic license';
      final r = _singleTermsReader(terms);
      VerifiedTerms? seen;
      final authorization = await fixtureImporter.run(r, (v) async {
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
      final signatureDigest = sha256
          .convert(r.files['model_manifest.sig']!)
          .toString();
      expect(seen!.signatureSha256, signatureDigest);
      expect(authorization.signatureSha256, signatureDigest);
      expect(seen!.provenance, ModelPackageProvenance.deploymentSigned);
      expect(authorization.provenance, ModelPackageProvenance.deploymentSigned);
      expect(authorization.allDeclaredFiles.map((file) => file.role), [
        'weights',
        'terms',
      ]);
      expect(authorization.allDeclaredFiles, seen!.allDeclaredFiles);
      expect(() => seen!.allDeclaredFiles.clear(), throwsUnsupportedError);
      expect(
        () => authorization.allDeclaredFiles.clear(),
        throwsUnsupportedError,
      );
      // Declaring files never opens them during terms review.
      _expectTermsRead(r);
    },
  );

  test('vocabulary files stay in the non-terms integrity binding', () async {
    const terms = 'Synthetic license';
    const vocabularyPath = 'vocab/custom.json';
    final vocabularyDigest = 'b' * 64;
    const vocabularySize = 17;
    final termsDigest = sha256.convert(bytes(terms)).toString();
    final manifest = fullManifest(
      terms,
      extraTermsFiles: [
        {
          'path': vocabularyPath,
          'role': 'vocabulary',
          'sha256': vocabularyDigest,
          'size_bytes': vocabularySize,
        },
      ],
      termsEntries: [
        {
          'id': 'test-license',
          'text_file': 'license/terms.txt',
          'text_sha256': termsDigest,
          'consent': 'explicit',
          'usage_requirements': ['Use locally'],
          'required_attributions': ['Attribution X'],
          'covered_files': ['weights.bin', 'license/terms.txt', vocabularyPath],
        },
      ],
    );
    final package = reader(manifest, {'license/terms.txt': terms});
    VerifiedTerms? review;
    final authorization = await fixtureImporter.run(package, (value) async {
      review = value;
      return true;
    });

    expect(authorization, isNotNull);
    final accepted = authorization!;
    final reviewedVocabulary = review!.declaredFiles.singleWhere(
      (file) => file.path == vocabularyPath,
    );
    final acceptedVocabulary = accepted.declaredFiles.singleWhere(
      (file) => file.path == vocabularyPath,
    );
    for (final file in [reviewedVocabulary, acceptedVocabulary]) {
      expect(file.role, 'vocabulary');
      expect(file.sizeBytes, vocabularySize);
      expect(file.sha256, vocabularyDigest);
    }
    expect(accepted.declaredFiles.map((file) => file.path), [
      'weights.bin',
      vocabularyPath,
    ]);
    expect(accepted.allDeclaredFiles.map((file) => file.role), [
      'weights',
      'terms',
      'vocabulary',
    ]);
    _expectTermsRead(package);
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
        const ModelTermsImport(
          trustedKeysJson: fixtureTrustJson,
          maxTotalTermsBytes: 5,
        ).run(limitedReader, (_) async => true),
        throwsA(isA<FormatException>()),
      );
      expect(limitedReader.requests, manifestRequests);
      // covered_files must cover every file; union here covers all three.
      final r = reader(manifest, {
        'license/terms.txt': first,
        'license/more.txt': second,
      });
      final seenRequestsAtReview = <List<String>>[];
      VerifiedTerms? seen;
      final a = await fixtureImporter.run(r, (v) async {
        seen = v;
        seenRequestsAtReview.add(List.of(r.requests));
        return true;
      });
      expect(seen!.documents, hasLength(2));
      // Reviewer saw both verified documents.
      expect(seen!.documents.map((d) => d.text), [first, second]);
      expect(seen!.documents.map((d) => d.coveredFiles), [
        ['weights.bin', 'license/terms.txt'],
        ['license/more.txt', 'weights.bin'],
      ]);
      expect(
        () => seen!.documents.first.coveredFiles.clear(),
        throwsUnsupportedError,
      );
      // Both terms files were read before the reviewer ran.
      expect(seenRequestsAtReview.single, [
        ...manifestRequests,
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
    await fixtureImporter.run(forward, (v) async {
      forwardReview = v;
      return true;
    });
    await fixtureImporter.run(reverse, (v) async {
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
      ...manifestRequests,
      'license/terms.txt',
      'license/more.txt',
    ]);
    expect(reverse.requests, [
      ...manifestRequests,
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
    final authorization = await fixtureImporter.run(r, (value) async {
      review = value;
      return true;
    });

    expect(authorization, isNotNull);
    _expectTermsRead(r);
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
      fixtureImporter.run(r, (_) async {
        called = true;
        return true;
      }),
      throwsA(isA<FormatException>()),
    );
    expect(called, isFalse);
    expect(r.requests, manifestRequests);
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
    const invalidTokens = [
      '0.0',
      '1.5',
      '9223372036854775808',
      '9007199254740993.0',
      '1e3',
    ];
    for (final key in fields) {
      for (final literal in invalidTokens) {
        final encoded = jsonEncode(
          fullManifest(
            terms,
            mutate: (m) {
              if (key == 'size_bytes') {
                (m['files'] as List).first[key] = marker;
              } else {
                (m['resources'] as Map)[key] = marker;
              }
              return m;
            },
          ),
        );
        final property = '"$key":$marker';
        expect(encoded.contains(property), isTrue, reason: key);
        // Keep large/decimal numbers as source tokens, never Dart doubles.
        final raw = encoded.replaceFirst(property, '"$key":$literal');
        final r = rawReader(raw, {'license/terms.txt': terms});
        var called = false;
        await expectLater(
          fixtureImporter.run(r, (_) async {
            called = true;
            return true;
          }),
          throwsA(isA<FormatException>()),
          reason: '$key rejects $literal',
        );
        expect(called, isFalse, reason: '$key rejects $literal');
        expect(r.requests, manifestRequests, reason: key);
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
    expect(await fixtureImporter.run(r, (_) async => true), isNotNull);
  });
  test('missing manifest is a verification failure, not a decline', () async {
    var called = false;
    await expectLater(
      fixtureImporter.run(MemoryReader({}), (_) async {
        called = true;
        return true;
      }),
      throwsA(isA<FormatException>()),
    );
    expect(called, isFalse);
  });
  test('malformed signed JSON still never invokes reviewer', () async {
    final r = rawReader('{', {});
    var called = false;
    await expectLater(
      fixtureImporter.run(r, (_) async {
        called = true;
        return true;
      }),
      throwsA(
        isA<FormatException>().having((e) => e.source, 'JSON source', '{'),
      ),
    );
    expect(called, isFalse);
    expect(r.requests, manifestRequests);
  });
  test('duplicate JSON member names never invoke reviewer', () async {
    const terms = 'terms';
    final encoded = jsonEncode(fullManifest(terms));
    final cases = <String, String>{
      'top-level':
          '${encoded.substring(0, encoded.length - 1)},'
          '"display_name":"shadow"}',
      'nested': encoded.replaceFirst(
        '"engine_id":',
        '"engine_id":"shadow","engine_id":',
      ),
      'escaped spelling': encoded.replaceFirst(
        '"role":',
        r'"role":"shadow","r\u006fle":',
      ),
    };
    for (final entry in cases.entries) {
      final r = rawReader(entry.value, {'license/terms.txt': terms});
      var called = false;
      await expectLater(
        fixtureImporter.run(r, (_) async {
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
        reason: entry.key,
      );
      expect(called, isFalse, reason: entry.key);
      expect(r.requests, manifestRequests, reason: entry.key);
    }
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
    const importer = ModelTermsImport(
      trustedKeysJson: '[{"publisher":"id","public_key_hex":"$rfcPublicKey"}]',
    );
    final authorization = await importer.run(r, (v) async {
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
      final baseline = _singleTermsReader(terms);
      final raw = rawReader(escaped, {'license/terms.txt': terms});
      VerifiedTerms? baselineReview;
      VerifiedTerms? escapedReview;
      final baselineAuth = await fixtureImporter.run(baseline, (v) async {
        baselineReview = v;
        return true;
      });
      final escapedAuth = await fixtureImporter.run(raw, (v) async {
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
      fullManifest(terms, mutate: (m) => {...m, 'id': 'Invalid.Model'}),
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
          final termsList = _cloneRows(m['terms']);
          termsList[0]['covered_files'] = ['weights.bin', 'weights.bin'];
          return {...m, 'terms': termsList};
        },
      ),
      // Incomplete coverage: weights.bin uncovered.
      fullManifest(
        terms,
        mutate: (m) {
          final termsList = _cloneRows(m['terms']);
          termsList[0]['covered_files'] = ['license/terms.txt'];
          return {...m, 'terms': termsList};
        },
      ),
      // File entry with unexpected property.
      fullManifest(
        terms,
        mutate: (m) {
          final files = _cloneRows(m['files']);
          files[0]['unexpected'] = true;
          return {...m, 'files': files};
        },
      ),
    ];
    for (var i = 0; i < cases.length; i++) {
      final r = reader(cases[i], {'license/terms.txt': terms});
      var called = false;
      await expectLater(
        fixtureImporter.run(r, (_) async {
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
        fixtureImporter.run(topLevel, (_) async => true),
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
            final tasks = _cloneRows(m['tasks']);
            final task = Map<String, Object?>.of(tasks[0]);
            final languages = Map<String, Object?>.of(
              task['languages'] as Map<String, dynamic>,
            );
            final routes = _cloneRows(languages['routes']);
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
        fixtureImporter.run(route, (_) async => true),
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
      for (final hash in ['', 'abc', 'A' * 64, 'g' * 64, 'a' * 63, 'a' * 65])
        fullManifest('terms', hash: hash),
      fullManifest('terms', hash: 'b' * 64),
      fullManifest('terms', size: 99),
      fullManifest('terms', path: '../terms.txt'),
    ]) {
      final r = reader(m, {'license/terms.txt': 'terms'});
      var called = false;
      await expectLater(
        fixtureImporter.run(r, (_) async {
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
          final files = _cloneRows(m['files']);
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
        fixtureImporter.run(r, (_) async => true),
        throwsA(
          isA<FormatException>().having(
            (e) => e.message,
            'message',
            'Duplicate file path',
          ),
        ),
      );
      expect(r.requests, manifestRequests);
    },
  );
  test('shared exact-case directories stay importable', () async {
    const terms = 'Shared directory terms';
    final digest = sha256.convert(bytes(terms)).toString();
    final manifest = fullManifest(
      terms,
      extraTermsFiles: [
        {
          'path': 'license/extra.bin',
          'role': 'auxiliary',
          'sha256': 'c' * 64,
          'size_bytes': 4,
        },
      ],
      termsEntries: [
        {
          'id': 'test-license',
          'text_file': 'license/terms.txt',
          'text_sha256': digest,
          'consent': 'explicit',
          'usage_requirements': ['Use locally'],
          'required_attributions': ['Attribution X'],
          'covered_files': [
            'weights.bin',
            'license/terms.txt',
            'license/extra.bin',
          ],
        },
      ],
    );
    final package = reader(manifest, {'license/terms.txt': terms});
    VerifiedTerms? seen;
    final authorization = await fixtureImporter.run(package, (review) async {
      seen = review;
      return true;
    });
    expect(authorization, isNotNull);
    expect(seen!.allDeclaredFiles.map((file) => file.path), [
      'weights.bin',
      'license/terms.txt',
      'license/extra.bin',
    ]);
    _expectTermsRead(package);
  });
  test(
    'case-aliased directory components are rejected before terms are read',
    () async {
      const terms = 'terms';
      final manifest = fullManifest(
        terms,
        weightsPath: 'shared/weights.bin',
        path: 'SHARED/terms.txt',
      );
      final package = reader(manifest, {'SHARED/terms.txt': terms});
      await _rejectBeforeReview(
        fixtureImporter,
        package,
        'Duplicate file path',
      );
    },
  );
  test(
    'file and directory ancestor conflicts are rejected in either order',
    () async {
      const terms = 'terms';
      final forward = fullManifest(
        terms,
        weightsPath: 'flat',
        path: 'flat/terms.txt',
      );
      await _rejectBeforeReview(
        fixtureImporter,
        reader(forward, {'flat/terms.txt': terms}),
        'Duplicate file path',
      );
      final reverse = fullManifest(
        terms,
        weightsPath: 'flat',
        path: 'flat/terms.txt',
        mutate: (m) {
          final files = List.of(m['files'] as List);
          return {
            ...m,
            'files': [files[1], files[0]],
          };
        },
      );
      await _rejectBeforeReview(
        fixtureImporter,
        reader(reverse, {'flat/terms.txt': terms}),
        'Duplicate file path',
      );
    },
  );
  test(
    'reserved manifest and signature paths and descendants are rejected',
    () async {
      const terms = 'terms';
      final cases = <Map<String, Object?>>[
        fullManifest(terms, weightsPath: 'model_manifest.json'),
        fullManifest(terms, weightsPath: 'model_manifest.json/weights.bin'),
        fullManifest(terms, weightsPath: 'model_manifest.sig'),
        fullManifest(terms, weightsPath: 'model_manifest.sig/weights.bin'),
      ];
      for (var i = 0; i < cases.length; i++) {
        await _rejectBeforeReview(
          fixtureImporter,
          reader(cases[i], {'license/terms.txt': terms}),
          'Invalid file path',
        );
      }
    },
  );
  test('non-ASCII declared paths are rejected before any package read', () async {
    const terms = 'fixture terms';
    final nfc = 'license/caf\u00e9.txt';
    final nfd = 'license/cafe\u0301.txt';
    final manifest = fullManifest(
      terms,
      mutate: (m) {
        final files = _cloneRows(m['files']);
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
        // the printable-ASCII rule this manifest succeeds and reads both terms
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
      fixtureImporter.run(r, (_) async => true),
      throwsA(
        isA<FormatException>().having(
          (e) => e.message,
          'message',
          'Invalid file path',
        ),
      ),
    );
    expect(r.requests, manifestRequests);
  });
  test('DEL in declared paths is rejected before any package read', () async {
    const terms = 'fixture terms';
    final path = 'weights${String.fromCharCode(0x7f)}.bin';
    await _rejectBeforeReview(
      fixtureImporter,
      reader(fullManifest(terms, weightsPath: path), {
        'license/terms.txt': terms,
      }),
      'Invalid file path',
    );
  });

  test('authorization carries the immutable reviewed declarations', () async {
    const terms = 'Synthetic license';
    const reviewedId = 'reviewed-model.1';
    final manifest = fullManifest(
      terms,
      mutate: (m) => {...m, 'id': reviewedId},
    );

    void expectFrozen(
      List<DeclaredModelFile> files,
      DeclaredModelCapabilities capabilities,
    ) {
      final task = capabilities.tasks.single;
      for (final list in <List<Object>>[
        files,
        capabilities.tasks,
        capabilities.requiredCapabilities,
        task.inputTypes,
        task.outputTypes,
        task.sourceLanguages,
        task.targetLanguages,
        task.scripts,
        task.routes,
      ]) {
        expect(() => list.clear(), throwsUnsupportedError);
      }
    }

    late VerifiedTerms reviewed;
    final authorization = (await fixtureImporter.run(
      reader(manifest, {'license/terms.txt': terms}),
      (review) async {
        reviewed = review;
        expectFrozen(review.declaredFiles, review.capabilities);
        return true;
      },
    ))!;

    expect(authorization.modelId, reviewedId);
    expect(authorization.manifestDigest, reviewed.manifestDigest);
    expect(authorization.termsDigest, reviewed.termsDigest);
    expect(authorization.declaredFiles.single.path, 'weights.bin');
    expect(authorization.capabilities.modelId, reviewedId);
    expect(authorization.capabilities.tasks.single.routes.single.target, 'ar');
    expectFrozen(authorization.declaredFiles, authorization.capabilities);
  });

  test(
    'declining verified terms yields no authorization or weight read',
    () async {
      const terms = 'terms';
      final r = _singleTermsReader(terms);
      var reviews = 0;
      final authorization = await fixtureImporter.run(r, (review) async {
        reviews++;
        expect(review.documents.single.text, terms);
        return false;
      });
      expect(reviews, 1);
      expect(authorization, isNull);
      _expectTermsRead(r);
    },
  );

  test(
    'signature and review bind owned manifest bytes before later reads',
    () async {
      const terms = 'terms';
      final manifestBytes = bytes(jsonEncode(fullManifest(terms)));
      final expectedDigest = sha256
          .convert(Uint8List.fromList(manifestBytes))
          .toString();
      final r = ReusingManifestReader(manifestBytes, bytes(terms));
      VerifiedTerms? seen;
      final authorization = await fixtureImporter.run(r, (review) async {
        seen = review;
        return true;
      });

      expect(r.requests, [...manifestRequests, 'license/terms.txt']);
      expect(
        sha256.convert(manifestBytes).toString(),
        isNot(expectedDigest),
        reason: 'reader must actually mutate the lent buffer',
      );
      expect(seen!.manifestDigest, expectedDigest);
      expect(authorization!.manifestDigest, expectedDigest);
    },
  );

  test('package path bounds allow maxima and reject one-over', () async {
    String repeat(String char, int count) => List.filled(count, char).join();
    final maxTotal = List.filled(5, repeat('a', 204)).join('/');
    expect(maxTotal.length, 1024);
    final overTotal = '${maxTotal}b';
    expect(overTotal.length, 1025);
    final maxComponent = repeat('a', 255);
    final overComponent = repeat('a', 256);
    final maxDepth = List.filled(32, 'a').join('/');
    expect(maxDepth.split('/').length, 32);
    final overDepth = List.filled(33, 'a').join('/');
    expect(overDepth.split('/').length, 33);
    for (final validPath in [maxTotal, maxComponent, maxDepth]) {
      final manifest = fullManifest('terms', weightsPath: validPath);
      final authorization = await fixtureImporter.run(
        reader(manifest, {'license/terms.txt': 'terms'}),
        (_) async => true,
      );
      expect(authorization, isNotNull, reason: 'valid path accepted');
    }
    for (final badPath in [overTotal, overComponent, overDepth]) {
      await _rejectBeforeReview(
        fixtureImporter,
        reader(fullManifest('terms', weightsPath: badPath), {
          'license/terms.txt': 'terms',
        }),
        'Invalid file path',
      );
    }
  });
}
