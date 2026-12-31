import 'dart:async';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kotoha/android_local_translation.dart';
import 'package:kotoha/editor_config.dart';
import 'package:kotoha/l10n/app_localizations.dart';
import 'package:kotoha/l10n/app_localizations_en.dart';
import 'package:kotoha/local_translation.dart';
import 'package:kotoha/main.dart';
import 'package:kotoha/model_terms_import.dart';
import 'package:kotoha/src/translation_prompting.dart';

import 'support/synthetic_model_package.dart';

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();

  const channel = MethodChannel('org.kotoha/model_package');

  test(
    'Android root exposes PLaMo only when the native route is supported',
    () {
      expect(
        appPromptPolicyForPlatform(isWeb: false, isAndroid: true),
        isEmpty,
      );
      final android = appPromptPolicyForPlatform(
        isWeb: false,
        isAndroid: true,
        androidLocalTranslationSupported: true,
      );
      expect(android, equals(userLocalPlamoPrompts));
      expect(
        android.keys,
        unorderedEquals([
          (
            ModelPackageProvenance.userLocal,
            userLocalPlamoManifestDigest,
            'en',
            'ja',
          ),
          (
            ModelPackageProvenance.userLocal,
            userLocalPlamoManifestDigest,
            'ja',
            'en',
          ),
        ]),
      );
      expect(
        appPromptPolicyForPlatform(isWeb: false, isAndroid: false),
        isEmpty,
      );
      expect(
        appPromptPolicyForPlatform(
          isWeb: true,
          isAndroid: true,
          androidLocalTranslationSupported: true,
        ),
        isEmpty,
      );
    },
  );

  test(
    'native translation capability probe accepts only literal true',
    () async {
      const runtimeChannel = MethodChannel(
        'org.kotoha/local_translation_runtime',
      );
      Future<void> check(Object? response, bool expected) async {
        binding.defaultBinaryMessenger.setMockMethodCallHandler(
          runtimeChannel,
          (call) async => call.method == 'isSupported' ? response : null,
        );
        expect(await AndroidLocalTranslation.isSupported(), expected);
      }

      try {
        await check(true, true);
        await check(false, false);
        await check('true', false);
        await check(null, false);
      } finally {
        binding.defaultBinaryMessenger.setMockMethodCallHandler(
          runtimeChannel,
          null,
        );
      }
    },
  );

  late Map<String, Uint8List> package;
  late List<String> requests;
  late List<String> methods;
  late bool verifyReplies;
  late bool selectReplies;
  late bool releaseThrows;
  late List<Map<String, Object?>> verifyRequests;
  Completer<Object?>? verifyGate;
  late List<Map<Object?, Object?>> storeRequests, deleteRequests;
  late List<Object?> listRequests;
  Map<String, String>? storedIdentity;
  late List<Map<String, String>> additionalStoredIdentities;
  late bool deleteSucceeds;
  late bool deleteThrows;
  String? storedListFailureCode;
  String? storeFailureCode;

  String hash(List<int> data) => sha256.convert(data).toString();

  Map<String, String> fixtureIdentity() {
    const path = 'license/terms.txt';
    final termsHash = hash(package[path]!);
    return {
      'modelId': 'test-model',
      'manifestDigest': hash(package['model_manifest.json']!),
      'signatureSha256': hash(package['model_manifest.sig']!),
      'provenance': 'deployment_signed',
      'termsDigest': hash(bytes('$path:$termsHash:$termsHash')),
    };
  }

  Future<void> tapVisible(WidgetTester tester, Finder finder) async {
    await tester.ensureVisible(finder);
    await tester.pumpAndSettle();
    final pageList = find.byType(ListView).first;
    final target = tester.getRect(finder);
    final viewport = tester.getRect(pageList);
    if (target.top < viewport.top || target.bottom > viewport.bottom) {
      final adjustment = target.top < viewport.top
          ? viewport.top - target.top + 4
          : viewport.bottom - target.bottom - 4;
      await tester.drag(pageList, Offset(0, adjustment));
      await tester.pumpAndSettle();
    }
    await tester.tap(finder);
    await tester.pumpAndSettle();
  }

  void setTestViewport(WidgetTester tester, Size size) {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
  }

  void installFixture(
    String terms, {
    String displayName = 'Test model',
    bool verify = true,
    bool select = true,
    bool releaseFails = false,
  }) {
    verifyReplies = verify;
    selectReplies = select;
    releaseThrows = releaseFails;
    verifyRequests = [];
    storeRequests = [];
    listRequests = [];
    deleteRequests = [];
    storedIdentity = null;
    additionalStoredIdentities = [];
    deleteSucceeds = true;
    deleteThrows = false;
    storedListFailureCode = null;
    storeFailureCode = null;
    final manifest = fullManifest(
      terms,
      mutate: (m) => {...m, 'display_name': displayName},
    );
    package = reader(manifest, {'license/terms.txt': terms}).files;
    requests = [];
    methods = [];
    binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
      MethodCall call,
    ) async {
      methods.add(call.method);
      switch (call.method) {
        case 'selectDirectory':
          return selectReplies;
        case 'verifyFiles':
          verifyRequests.add((call.arguments as Map).cast<String, Object?>());
          final gate = verifyGate;
          if (gate != null) return gate.future;
          return verifyReplies;
        case 'storePackage':
          storeRequests.add(call.arguments as Map<Object?, Object?>);
          if (storeFailureCode != null) {
            throw PlatformException(
              code: storeFailureCode!,
              message: 'synthetic failure',
            );
          }
          return true;
        case 'listStored':
          listRequests.add(call.arguments);
          if (storedListFailureCode != null) {
            throw PlatformException(
              code: storedListFailureCode!,
              message: 'synthetic failure',
            );
          }
          final items =
              <Map<Object?, Object?>>[
                if (call.arguments == null && storedIdentity != null)
                  storedIdentity!,
                if (call.arguments == null) ...additionalStoredIdentities,
              ]..sort(
                (left, right) => (left['manifestDigest']! as String).compareTo(
                  right['manifestDigest']! as String,
                ),
              );
          return {'items': items, 'hasMore': items.isNotEmpty};
        case 'deleteStored':
          deleteRequests.add(call.arguments as Map<Object?, Object?>);
          if (deleteThrows) {
            throw PlatformException(
              code: 'delete-failed',
              message: 'synthetic failure',
            );
          }
          if (!deleteSucceeds) return false;
          final digest =
              (call.arguments as Map<Object?, Object?>)['manifestDigest'];
          if (storedIdentity?['manifestDigest'] == digest) {
            storedIdentity = null;
          }
          additionalStoredIdentities.removeWhere(
            (identity) => identity['manifestDigest'] == digest,
          );
          return true;
        case 'readStoredFile':
        case 'readFile':
        case 'readSelectedFile':
          final args = (call.arguments as Map).cast<String, Object?>();
          if (call.method == 'readStoredFile') {
            expect(args['manifestDigest'], storedIdentity!['manifestDigest']);
          }
          final path = args['path'] as String;
          requests.add(path);
          return package[path];
        case 'release':
          if (releaseThrows) {
            throw PlatformException(
              code: 'release-failed',
              message: 'synthetic failure',
            );
          }
          return null;
      }
      return null;
    });
  }

  setUp(() {
    binding.platformDispatcher.localesTestValue = [const Locale('en')];
  });

  tearDown(() {
    binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, null);
    binding.platformDispatcher.clearLocalesTestValue();
    debugDefaultTargetPlatformOverride = null;
  });

  Future<void> verifyModelFiles(WidgetTester tester) async {
    final button = find.byKey(const ValueKey('verify-model-files'));
    await tapVisible(tester, button);
    await tester.tap(find.byKey(const ValueKey('confirm-model-integrity')));
    await tester.pumpAndSettle();
  }

  Future<void> grantRuntimeUse(WidgetTester tester, String route) async {
    final directions = AppLocalizationsEn().modelTranslationDirections(route);
    expect(find.text(directions), findsOneWidget);
    await tapVisible(
      tester,
      find.byKey(const ValueKey('allow-model-runtime-use')),
    );
    expect(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.textContaining(directions),
      ),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const ValueKey('confirm-model-runtime-use')));
    await tester.pumpAndSettle();
    expect(find.text(directions), findsOneWidget);
    expect(
      find.byKey(const ValueKey('model-runtime-use-active')),
      findsOneWidget,
    );
  }

  Future<void> openAndroid(
    WidgetTester tester, {
    String trustedModelManifestKeysJson = fixtureTrustJson,
    PromptPolicy promptPolicy = const {},
  }) async {
    await tester.pumpWidget(
      KotohaApp(
        trustedModelManifestKeysJson: trustedModelManifestKeysJson,
        promptPolicy: promptPolicy,
      ),
    );
    await tester.pumpAndSettle();
  }

  Finder reviewButton() => find.byKey(const ValueKey('review-model-terms'));

  Future<void> acceptTerms(WidgetTester tester) async {
    await tapVisible(tester, reviewButton());
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('accept-model-terms')));
    await tester.pumpAndSettle();
  }

  Future<void> confirmCopy(WidgetTester tester) async {
    await tapVisible(tester, find.byKey(const ValueKey('copy-model-package')));
    await tester.tap(find.byKey(const ValueKey('confirm-model-copy-consent')));
    await tester.pumpAndSettle();
  }

  Future<void> openStored(WidgetTester tester) =>
      tapVisible(tester, find.byKey(const ValueKey('stored-model-packages')));

  Future<void> confirmDelete(WidgetTester tester) async {
    await openStored(tester);
    await tester.tap(find.text(AppLocalizationsEn().deleteStoredModel));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('confirm-delete-stored-model')));
    await tester.pumpAndSettle();
  }

  Future<void> installOpenReview(
    WidgetTester tester,
    String terms, {
    bool verify = true,
    bool select = true,
    bool releaseFails = false,
    bool accept = true,
  }) async {
    installFixture(
      terms,
      verify: verify,
      select: select,
      releaseFails: releaseFails,
    );
    await openAndroid(tester);
    if (accept) await acceptTerms(tester);
  }

  void testAndroid(String description, WidgetTesterCallback test) =>
      testWidgets(
        description,
        test,
        variant: const TargetPlatformVariant({TargetPlatform.android}),
      );

  testAndroid('unconfigured trust stops before package selection', (
    tester,
  ) async {
    installFixture('Synthetic license');
    await openAndroid(tester, trustedModelManifestKeysJson: '[]');
    methods.clear();

    await tapVisible(tester, reviewButton());
    await tester.pumpAndSettle();

    expect(methods, isEmpty);
    expect(
      find.text(AppLocalizationsEn().modelTrustUnavailable),
      findsOneWidget,
    );
  });

  testWidgets(
    'PLaMo selected-folder import reviews, activates, and requests exact copy',
    (tester) async {
      setTestViewport(tester, const Size(800, 1000));
      // Widget tests use fake async; these small fixture reads must be sync.
      final fixtureDirectory = Directory(
        Platform.environment['KOTOHA_PLAMO_FIXTURE_DIR']!,
      );
      final manifestBytes = File(
        Platform.environment['KOTOHA_PLAMO_LOCAL_MANIFEST_OUTPUT']!,
      ).readAsBytesSync();
      final englishTerms = File(
        '${fixtureDirectory.path}/0a91796807d0f1641a0543f2ace9a973190d3acd71a6336251988af410d6c2f7',
      ).readAsBytesSync();
      final japaneseTerms = File(
        '${fixtureDirectory.path}/835e967f5a744c4a337e474f9f23a4cb879a6ac442fcc3e3a557df07d561c68a',
      ).readAsBytesSync();

      // The adjacent real-byte Android test exercises the native hash/copy
      // path. This widget test checks explicit consent before any model-file
      // read, then drives review, runtime binding, and copy with exact files.
      installFixture('temporary synthetic terms');
      package = {
        'model_manifest.json': manifestBytes,
        'LICENSE/en': englishTerms,
        'LICENSE/ja': japaneseTerms,
      };
      await openAndroid(
        tester,
        trustedModelManifestKeysJson: '[]',
        promptPolicy: userLocalPlamoPrompts,
      );
      methods.clear();
      requests.clear();
      verifyRequests.clear();

      final importButton = find.byKey(const ValueKey('import-local-plamo'));
      final strings = AppLocalizationsEn();
      await tapVisible(tester, importButton);
      expect(
        find.textContaining(
          'Before displaying the terms, Kotoha asks permission to read and hash the model file',
          findRichText: true,
        ),
        findsOneWidget,
      );
      final consentDialog = find.byKey(
        const ValueKey('model-integrity-consent-dialog'),
      );
      expect(consentDialog, findsOneWidget);
      expect(find.byKey(const ValueKey('accept-model-terms')), findsNothing);
      expect(
        find.textContaining(
          'streams the declared model files in place',
          findRichText: true,
        ),
        findsOneWidget,
      );
      expect(methods, isEmpty);
      expect(requests, isEmpty);
      expect(verifyRequests, isEmpty);
      expect(
        find.descendant(
          of: consentDialog,
          matching: find.text(strings.modelFolderProviderNotice),
        ),
        findsOneWidget,
      );

      // Declining leaves the selection unopened and performs no package or
      // model-file reads. The user can start again and explicitly confirm.
      await tester.tap(find.byKey(const ValueKey('decline-model-integrity')));
      await tester.pumpAndSettle();
      expect(methods, isEmpty);
      expect(requests, isEmpty);
      expect(verifyRequests, isEmpty);
      expect(find.byKey(const ValueKey('accept-model-terms')), findsNothing);

      await tapVisible(tester, importButton);
      expect(consentDialog, findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('confirm-model-integrity')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('accept-model-terms')), findsOneWidget);
      expect(find.text(strings.modelUserLocalProvenance), findsOneWidget);
      expect(find.text(strings.modelIntegrityOnly), findsNothing);
      expect(find.text(strings.modelLocalResourceLimitations), findsOneWidget);
      expect(find.text(strings.modelDeclaredPeakHostBytes(0)), findsNothing);
      expect(
        find.text(strings.modelDeclaredPeakAcceleratorBytes(0)),
        findsNothing,
      );
      expect(verifyRequests, hasLength(1));
      final modelFile = {
        'path': 'plamo-3-translate-0.8b-Q4_K_M.gguf',
        'sizeBytes': 573126848,
        'sha256':
            '70891ec70dc7ab4205745a38307867c2881b99239f20327927633abfe4bc9ec6',
      };
      expect(verifyRequests.single['files'], [modelFile]);
      await tester.tap(find.byKey(const ValueKey('accept-model-terms')));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('model-session-active')),
        findsOneWidget,
      );

      await verifyModelFiles(tester);
      expect(
        find.byKey(const ValueKey('allow-model-runtime-use')),
        findsNothing,
      );
      await confirmCopy(tester);
      expect(
        find.byKey(const ValueKey('model-binding-active')),
        findsOneWidget,
      );
      await grantRuntimeUse(tester, 'en → ja, ja → en');

      expect(storeRequests, hasLength(1));
      final stored = storeRequests.single;
      final manifestDigest = sha256.convert(manifestBytes).toString();
      expect(stored['manifestDigest'], manifestDigest);
      expect(stored['provenance'], 'user_local');
      expect(stored['signatureSha256'], isNull);
      expect(stored['manifestBytes'], orderedEquals(manifestBytes));
      expect(stored['files'], [
        modelFile,
        {
          'path': 'LICENSE/en',
          'sizeBytes': 14585,
          'sha256': '0a91796807d0f1641a0543f2ace9a973190d3acd71a6336251988af410d6c2f7',
        },
        {
          'path': 'LICENSE/ja',
          'sizeBytes': 15669,
          'sha256': '835e967f5a744c4a337e474f9f23a4cb879a6ac442fcc3e3a557df07d561c68a',
        },
      ]);
      expect(find.text(AppLocalizationsEn().modelCopySuccess), findsOneWidget);
      expect(requests, hasLength(6));
      expect(requests.toSet(), {'LICENSE/en', 'LICENSE/ja'});
      expect(
        methods.where((method) => method == 'selectDirectory'),
        hasLength(3),
      );
      expect(
        methods.where((method) => method == 'readSelectedFile'),
        hasLength(6),
      );
      expect(methods.where((method) => method == 'verifyFiles'), hasLength(2));
      expect(methods.where((method) => method == 'storePackage'), hasLength(1));
    },
    variant: const TargetPlatformVariant({TargetPlatform.android}),
    skip:
        Platform.environment['KOTOHA_PLAMO_FIXTURE_DIR'] == null ||
        Platform.environment['KOTOHA_PLAMO_LOCAL_MANIFEST_OUTPUT'] == null,
  );

  testAndroid(
    'local PLaMo import does not require signing keys or accept mismatched terms',
    (tester) async {
      installFixture('Synthetic license');
      await openAndroid(tester, trustedModelManifestKeysJson: '[]');
      methods.clear();
      requests.clear();

      final localImport = find.byKey(const ValueKey('import-local-plamo'));
      expect(localImport, findsOneWidget);
      await tapVisible(tester, localImport);
      expect(
        find.byKey(const ValueKey('model-integrity-consent-dialog')),
        findsOneWidget,
      );
      expect(methods, isEmpty);
      expect(requests, isEmpty);
      await tester.tap(find.byKey(const ValueKey('confirm-model-integrity')));
      await tester.pumpAndSettle();

      expect(methods, ['selectDirectory', 'readSelectedFile', 'release']);
      expect(requests, ['LICENSE/en']);
      expect(find.byKey(const ValueKey('accept-model-terms')), findsNothing);
      expect(find.byKey(const ValueKey('model-session-active')), findsNothing);
      expect(
        find.text(AppLocalizationsEn().modelPackageFailure),
        findsOneWidget,
      );
    },
  );

  testAndroid('unconfigured trust message is localized before selection', (
    tester,
  ) async {
    binding.platformDispatcher.localesTestValue = [const Locale('ja')];
    installFixture('Synthetic license');
    await openAndroid(tester, trustedModelManifestKeysJson: '[]');
    methods.clear();

    await tapVisible(tester, reviewButton());
    await tester.pumpAndSettle();

    expect(
      find.text('このビルドには有効な信頼済みモデルmanifest署名鍵がないため、パッケージを確認できません。'),
      findsOneWidget,
    );
    expect(methods, isEmpty);
  });

  testAndroid('copy consent denial does not select, read, or store', (
    tester,
  ) async {
    installFixture('Synthetic license');
    final expectedStorage =
        (fullManifest('Synthetic license')['resources']
                as Map<String, Object?>)['storage_bytes']
            as int;
    await openAndroid(tester);
    expect(find.byKey(const ValueKey('copy-model-package')), findsNothing);
    await acceptTerms(tester);
    methods.clear();

    await tapVisible(tester, find.byKey(const ValueKey('copy-model-package')));
    // The copy dialog reuses the provider notice before any selection.
    expect(
      find.text(
        '${AppLocalizationsEn().modelFolderProviderNotice}\n\n${AppLocalizationsEn().modelCopyConsent(expectedStorage)}',
      ),
      findsOneWidget,
    );
    expect(methods, isEmpty);
    await tester.tap(find.byKey(const ValueKey('decline-model-copy-consent')));
    await tester.pumpAndSettle();
    expect(methods, isEmpty);
    expect(find.byKey(const ValueKey('model-session-active')), findsOneWidget);
  });

  testAndroid('copy rejects over-limit files before consent or selection', (
    tester,
  ) async {
    const terms = 'Synthetic license';
    installFixture(terms);
    final manifest = fullManifest(
      terms,
      mutate: (m) {
        final files = (m['files'] as List)
            .map((file) => Map<String, Object?>.from(file as Map))
            .toList();
        files[0]['size_bytes'] = modelVerificationMaxFileBytes + 1;
        final total = files.fold<int>(
          0,
          (sum, file) => sum + (file['size_bytes'] as int),
        );
        final resources = Map<String, Object?>.from(
          m['resources'] as Map<String, Object?>,
        );
        return {
          ...m,
          'files': files,
          'resources': {...resources, 'storage_bytes': total},
        };
      },
    );
    package = reader(manifest, {'license/terms.txt': terms}).files;
    await openAndroid(tester);
    await acceptTerms(tester);
    methods.clear();
    requests.clear();

    await tapVisible(tester, find.byKey(const ValueKey('copy-model-package')));

    expect(
      find.text(AppLocalizationsEn().modelCopyPolicyUnavailable),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('confirm-model-copy-consent')),
      findsNothing,
    );
    expect(methods, isEmpty);
    expect(requests, isEmpty);
    expect(storeRequests, isEmpty);
  });

  testAndroid('copy refuses a different, validly signed folder', (
    tester,
  ) async {
    await installOpenReview(tester, 'Synthetic license');
    package = reader(fullManifest('Different license'), {
      'license/terms.txt': 'Different license',
    }).files;
    methods.clear();

    await confirmCopy(tester);

    expect(methods, [
      'selectDirectory',
      'readFile',
      'readFile',
      'readFile',
      'release',
    ]);
    expect(find.text(AppLocalizationsEn().modelCopyChanged), findsOneWidget);
    expect(find.byKey(const ValueKey('accept-model-terms')), findsNothing);
    expect(find.byKey(const ValueKey('model-session-active')), findsOneWidget);
  });

  testAndroid('copy sends all signed declarations and configured limits', (
    tester,
  ) async {
    const terms = 'Synthetic license';
    await installOpenReview(tester, terms);
    methods.clear();
    requests.clear();

    await confirmCopy(tester);

    expect(methods, [
      'selectDirectory',
      'readFile',
      'readFile',
      'readFile',
      'storePackage',
      'release',
    ]);
    expect(requests, [...manifestRequests, 'license/terms.txt']);
    expect(storeRequests, [
      {
        ...fixtureIdentity(),
        'files': [
          {'path': 'weights.bin', 'sizeBytes': 8, 'sha256': 'a' * 64},
          {
            'path': 'license/terms.txt',
            'sizeBytes': bytes(terms).length,
            'sha256': hash(bytes(terms)),
          },
        ],
        'maxFiles': modelVerificationMaxFiles,
        'maxFileBytes': modelVerificationMaxFileBytes,
        'maxTotalBytes': modelVerificationMaxTotalBytes,
      },
    ]);
    expect(find.text(AppLocalizationsEn().modelCopySuccess), findsOneWidget);
    expect(find.byKey(const ValueKey('model-binding-active')), findsOneWidget);
    expect(find.byKey(const ValueKey('allow-model-runtime-use')), findsNothing);
    expect(
      find.text(AppLocalizationsEn().translateOnDeviceUnavailable),
      findsOneWidget,
    );
  });

  Future<void> inspectCoverage(
    WidgetTester tester,
    String id,
    int count,
  ) async {
    final strings = AppLocalizationsEn();
    final button = find.text(strings.modelCoveredFiles(id, count));
    await tester.ensureVisible(button);
    await tester.pumpAndSettle();
    await tester.tap(button);
    await tester.pumpAndSettle();
    expect(find.text(strings.modelCoveredFilesTitle(id)), findsOneWidget);
    expect(find.text('"license/terms.txt"'), findsOneWidget);
    expect(
      find.text('"weights.bin"'),
      count == 2 ? findsOneWidget : findsNothing,
    );
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
  }

  testAndroid('entries sharing terms text retain distinct coverage', (
    tester,
  ) async {
    const terms = 'Shared license';
    installFixture(terms);
    final manifest = fullManifest(terms);
    final entries = manifest['terms'] as List;
    entries.add({
      ...entries.single as Map<String, Object>,
      'id': 'notice',
      'covered_files': ['license/terms.txt'],
    });
    package = reader(manifest, {'license/terms.txt': terms}).files;
    await openAndroid(tester);
    await tapVisible(tester, reviewButton());
    await tester.pumpAndSettle();
    await inspectCoverage(tester, 'notice', 1);
    await inspectCoverage(tester, 'test-license', 2);
    expect(requests, [...manifestRequests, 'license/terms.txt']);
    expect(find.byKey(const ValueKey('accept-model-terms')), findsOneWidget);
  });

  testAndroid(
    'unsupported stored packages explain the non-destructive refusal',
    (tester) async {
      installFixture('Stored synthetic license', select: false);
      storedListFailureCode = 'unsupported_store_format';
      await openAndroid(tester);
      await openStored(tester);

      final strings = AppLocalizationsEn();
      expect(find.text(strings.modelStoredUnsupportedFormat), findsOneWidget);
      expect(find.text(strings.modelStoredListFailure), findsNothing);
    },
  );

  testAndroid('unsupported package storage is reported during copy', (
    tester,
  ) async {
    installFixture('Synthetic license');
    storeFailureCode = 'unsupported_store_format';
    await openAndroid(tester);
    await acceptTerms(tester);
    await confirmCopy(tester);

    final strings = AppLocalizationsEn();
    expect(find.text(strings.modelStoredUnsupportedFormat), findsOneWidget);
    expect(find.text(strings.modelCopyFailure), findsNothing);
  });

  testAndroid('declining stored terms leaves the model inactive', (
    tester,
  ) async {
    const terms = 'Stored synthetic license';
    installFixture(terms, select: false);
    storedIdentity = fixtureIdentity();
    await openAndroid(tester);
    expect(methods, isEmpty);
    final strings = AppLocalizationsEn();
    await openStored(tester);
    // App-private listing adds no SAF notice: only the static background
    // notice beside the review action is present.
    expect(
      find.byKey(const ValueKey('model-folder-provider-notice')),
      findsOneWidget,
    );
    expect(find.text(strings.modelFolderProviderNotice), findsOneWidget);
    expect(find.text('test-model'), findsOneWidget);
    await tester.tap(find.text(strings.modelStoredNextPage));
    await tester.pumpAndSettle();
    expect(find.text(strings.modelStoredEnd), findsOneWidget);
    await tester.tap(find.text(strings.modelStoredFirstPage));
    await tester.pumpAndSettle();
    await tester.tap(find.text(strings.reviewStoredModel));
    await tester.pumpAndSettle();

    // Offline stored review does not select a folder and adds no notice.
    expect(find.text(strings.modelFolderProviderNotice), findsOneWidget);
    expect(
      find.descendant(
        of: find.byType(AlertDialog).first,
        matching: find.text(strings.modelFolderProviderNotice),
      ),
      findsNothing,
    );

    await inspectCoverage(tester, 'test-license', 2);
    expect(find.text(terms), findsOneWidget);
    expect(find.byKey(const ValueKey('accept-model-terms')), findsOneWidget);
    expect(listRequests, [
      null,
      {'afterManifestDigest': storedIdentity!['manifestDigest']},
      null,
    ]);
    expect(methods, [
      'listStored',
      'listStored',
      'listStored',
      'readStoredFile',
      'readStoredFile',
      'readStoredFile',
    ]);
    expect(requests, [...manifestRequests, 'license/terms.txt']);
    await tester.tap(find.byKey(const ValueKey('decline-model-terms')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('model-session-active')), findsNothing);
    expect(find.byKey(const ValueKey('model-binding-active')), findsNothing);
  });

  testAndroid('same-ID stored packages show digest identity before deletion', (
    tester,
  ) async {
    const terms = 'Stored synthetic license';
    installFixture(terms, select: false);
    final first = fixtureIdentity();
    final secondFiles = reader(
      fullManifest(
        terms,
        mutate: (manifest) => {...manifest, 'display_name': 'Another copy'},
      ),
      {'license/terms.txt': terms},
    ).files;
    final second = {
      ...first,
      'manifestDigest': hash(secondFiles['model_manifest.json']!),
      'signatureSha256': hash(secondFiles['model_manifest.sig']!),
    };
    expect(first['modelId'], second['modelId']);
    expect(first['manifestDigest'], isNot(second['manifestDigest']));
    final ordered = [first, second]
      ..sort(
        (left, right) =>
            left['manifestDigest']!.compareTo(right['manifestDigest']!),
      );
    storedIdentity = ordered.first;
    additionalStoredIdentities = [ordered.last];
    final selected = ordered.last;

    await openAndroid(tester);
    await openStored(tester);

    final strings = AppLocalizationsEn();
    expect(find.text('test-model'), findsNWidgets(2));
    expect(
      find.text(strings.modelManifestDigest(ordered.first['manifestDigest']!)),
      findsOneWidget,
    );
    expect(
      find.text(strings.modelManifestDigest(ordered.last['manifestDigest']!)),
      findsOneWidget,
    );
    await tapVisible(tester, find.text(strings.deleteStoredModel).last);
    expect(
      find.text(
        strings.modelDeleteConfirmation(
          'test-model',
          selected['manifestDigest']!,
        ),
      ),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const ValueKey('confirm-delete-stored-model')));
    await tester.pumpAndSettle();
    expect(deleteRequests, [
      {'manifestDigest': selected['manifestDigest']},
    ]);
  });

  testAndroid('deletion refuses active digest and sends only unused digest', (
    tester,
  ) async {
    installFixture('Synthetic license');
    storedIdentity = fixtureIdentity();
    await openAndroid(tester);
    await acceptTerms(tester);
    await confirmCopy(tester);
    final active = find.byKey(const ValueKey('model-binding-active'));
    expect(active, findsOneWidget);
    methods.clear();
    final strings = AppLocalizationsEn();

    await confirmDelete(tester);

    expect(methods, ['listStored']);
    expect(find.text(strings.modelDeleteInUse), findsOneWidget);
    expect(active, findsOneWidget);
    final clear = find.byKey(const ValueKey('clear-model-consent'));
    await tapVisible(tester, clear);
    await confirmDelete(tester);

    expect(methods, ['listStored', 'listStored', 'deleteStored']);
    expect(deleteRequests, [
      {'manifestDigest': fixtureIdentity()['manifestDigest']},
    ]);
    expect(find.text(strings.modelDeleteSuccess), findsOneWidget);
    await openStored(tester);
    expect(find.text(strings.modelStoredEmpty), findsOneWidget);
  });

  testAndroid(
    'invalid signature never opens review and releases the selection',
    (tester) async {
      installFixture('Synthetic license');
      package['model_manifest.sig'] = Uint8List(64);
      await openAndroid(tester);
      await tapVisible(tester, reviewButton());
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('accept-model-terms')), findsNothing);
      expect(
        find.text(AppLocalizationsEn().modelPackageFailure),
        findsOneWidget,
      );
      expect(requests, manifestRequests);
      expect(methods, ['selectDirectory', 'readFile', 'readFile', 'release']);
    },
  );

  testAndroid('terms review shows complete terms and session acceptance', (
    tester,
  ) async {
    const terms = 'Synthetic license body';
    await installOpenReview(tester, terms, accept: false);
    expect(reviewButton(), findsOneWidget);
    expect(find.byKey(const ValueKey('model-session-active')), findsNothing);

    await tapVisible(tester, reviewButton());
    await tester.pumpAndSettle();

    // Complete review is explicit: title, runtime-disabled, integrity-only,
    // verified count, full text, usage and attributions.
    expect(find.text('Terms for Test model'), findsOneWidget);
    expect(find.text('Package ID: test-model'), findsOneWidget);
    expect(
      find.text(
        'Manifest publisher claim (matches deployment-trusted key configuration): fixture',
      ),
      findsOneWidget,
    );
    expect(
      find.textContaining(
        'does not install a model or enable runtime use',
        findRichText: true,
      ),
      findsOneWidget,
    );
    expect(
      find.textContaining(
        'does not verify the publisher\'s legal identity, license approval, usage rights, runtime readiness, or model quality',
        findRichText: true,
      ),
      findsOneWidget,
    );
    expect(
      find.textContaining(
        'Declared terms files verified before review: 1',
        findRichText: true,
      ),
      findsOneWidget,
    );
    expect(find.text(terms), findsOneWidget);
    expect(find.textContaining('Use locally'), findsOneWidget);
    expect(find.textContaining('Attribution X'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('accept-model-terms')));
    await tester.pumpAndSettle();

    expect(
      find.text(AppLocalizationsEn().modelConsentSessionOnly),
      findsOneWidget,
    );
    // Session digest binding is retained in volatile state.
    expect(find.byKey(const ValueKey('model-session-active')), findsOneWidget);
    // Only manifest and declared terms were read; no weight path.
    expect(requests, [...manifestRequests, 'license/terms.txt']);
    expect(requests.contains('weights.bin'), isFalse);
    expect(methods.contains('release'), isTrue);
  });

  testAndroid(
    'review renders every declared capability and evidence without opening weights',
    (tester) async {
      const terms = 'Synthetic license body';
      installFixture(terms);
      package = reader(
        fullManifest(
          terms,
          mutate: (m) => {
            ...m,
            'executor': {
              'engine_id': 'local.engine',
              'adapter_id': 'local.adapter',
              'required_capabilities': ['translation.text', 'ocr.text'],
            },
            'tasks': [
              {
                'capability': 'translation.text',
                'input_types': ['text'],
                'output_types': ['translations'],
                'languages': {
                  'source': ['de', 'en'],
                  'target': ['ar', 'fr'],
                  'routes': [
                    {'source': 'de', 'target': 'ar', 'evidence': 'provider'},
                    {
                      'source': 'en',
                      'target': 'fr',
                      'evidence': 'evaluation',
                      'evidence_ref': 'eval-report-1',
                    },
                    {'source': 'de', 'target': 'fr', 'evidence': 'user'},
                  ],
                  'scripts': ['Latn'],
                },
              },
              {
                'capability': 'ocr.text',
                'input_types': ['images'],
                'output_types': ['text'],
                'languages': {
                  'source': <String>[],
                  'target': <String>[],
                  'routes': <Map<String, String>>[],
                  'scripts': <String>[],
                },
              },
            ],
          },
        ),
        {'license/terms.txt': terms},
      ).files;
      await openAndroid(tester);

      await tapVisible(tester, reviewButton());
      await tester.pumpAndSettle();

      final strings = AppLocalizationsEn();
      expect(find.text('Declared capabilities (unverified)'), findsOneWidget);
      // Every task ID renders as a manifest-declared, unverified
      // capability, including the task with an empty route list.
      expect(
        find.text(strings.modelDeclaredCapability('translation.text')),
        findsOneWidget,
      );
      expect(
        find.text(strings.modelDeclaredCapability('ocr.text')),
        findsOneWidget,
      );
      // Each route renders its evidence enum as a localized, explicitly
      // unverified manifest label.
      expect(
        find.text(strings.modelDeclaredRouteProvider('de', 'ar')),
        findsOneWidget,
      );
      expect(
        find.text(strings.modelDeclaredRouteEvaluation('en', 'fr')),
        findsOneWidget,
      );
      expect(
        find.text(strings.modelDeclaredRouteUser('de', 'fr')),
        findsOneWidget,
      );
      // Declared types, language membership and scripts render under the
      // task they belong to; the OCR task's empty language and script lists
      // add no line.
      expect(
        find.text(strings.modelDeclaredTaskTypes('text', 'translations')),
        findsOneWidget,
      );
      expect(
        find.text(strings.modelDeclaredTaskLanguages('de, en', 'ar, fr')),
        findsOneWidget,
      );
      expect(
        find.text(strings.modelDeclaredTaskScripts('Latn')),
        findsOneWidget,
      );
      expect(
        find.text(strings.modelDeclaredTaskTypes('images', 'text')),
        findsOneWidget,
      );
      expect(
        find.textContaining('Declared languages (unverified'),
        findsOneWidget,
      );
      expect(
        find.textContaining('Declared scripts (unverified'),
        findsOneWidget,
      );
      expect(
        find.text(
          strings.modelDeclaredExecutor('local.engine', 'local.adapter'),
        ),
        findsOneWidget,
      );
      // Declared evaluation is not confused with measured support, and the
      // arbitrary evidence reference is never displayed.
      expect(find.text(strings.modelDeclaredCapabilitiesNote), findsOneWidget);
      expect(find.textContaining('eval-report-1'), findsNothing);
      expect(find.textContaining('not measured'), findsOneWidget);
      // Displaying declarations does not read weights or enable runtime.
      expect(requests, [...manifestRequests, 'license/terms.txt']);
      expect(requests.contains('weights.bin'), isFalse);
      expect(find.byKey(const ValueKey('model-session-active')), findsNothing);
    },
  );

  Future<void> expectDeclaredResources(
    WidgetTester tester, {
    required String basis,
    required int peakHostBytes,
    required int peakAcceleratorBytes,
  }) async {
    const terms = 'Synthetic license body';
    final conditionsSentinel = 'conditions-sentinel-$basis-xyz';
    final manifest = fullManifest(
      terms,
      mutate: (m) {
        final resources = Map<String, Object?>.from(
          m['resources'] as Map<String, Object?>,
        );
        resources['peak_host_bytes'] = peakHostBytes;
        resources['peak_accelerator_bytes'] = peakAcceleratorBytes;
        resources['basis'] = basis;
        resources['conditions'] = conditionsSentinel;
        return {...m, 'resources': resources};
      },
    );
    final expectedStorage =
        (manifest['resources'] as Map<String, Object?>)['storage_bytes'] as int;
    installFixture(terms);
    // Replace the default package with the customized resources while
    // keeping the mocked channel that installFixture configures.
    package = reader(manifest, {'license/terms.txt': terms}).files;
    await openAndroid(tester);

    await tapVisible(tester, reviewButton());
    await tester.pumpAndSettle();

    final strings = AppLocalizationsEn();
    expect(find.text(strings.modelDeclaredResourcesTitle), findsOneWidget);
    expect(find.text(strings.modelDeclaredResourcesNote), findsOneWidget);
    expect(
      find.text(strings.modelDeclaredStorageBytes(expectedStorage)),
      findsOneWidget,
    );
    expect(
      find.text(strings.modelDeclaredPeakHostBytes(peakHostBytes)),
      findsOneWidget,
    );
    expect(
      find.text(
        strings.modelDeclaredPeakAcceleratorBytes(peakAcceleratorBytes),
      ),
      findsOneWidget,
    );
    expect(
      find.text(
        basis == 'measured'
            ? strings.modelDeclaredResourcesBasisMeasured
            : strings.modelDeclaredResourcesBasisDeclared,
      ),
      findsOneWidget,
    );
    expect(find.textContaining('not independently verified'), findsWidgets);
    // Arbitrary conditions text is never displayed.
    expect(find.textContaining(conditionsSentinel), findsNothing);
    expect(find.textContaining('weights.bin'), findsNothing);
    // Displaying declarations does not read weights or enable runtime.
    expect(requests, [...manifestRequests, 'license/terms.txt']);
    expect(requests.contains('weights.bin'), isFalse);
    expect(find.byKey(const ValueKey('model-session-active')), findsNothing);
  }

  testAndroid('review shows declared resource needs with declared basis', (
    tester,
  ) async {
    await expectDeclaredResources(
      tester,
      basis: 'declared',
      peakHostBytes: 123456,
      peakAcceleratorBytes: 789012,
    );
    expect(find.textContaining('Manifest-declared'), findsWidgets);
    expect(find.textContaining('do not establish device fit'), findsWidgets);
    expect(
      find.textContaining('not the full private-copy footprint'),
      findsOneWidget,
    );
  });

  testAndroid('review shows declared resource needs with measured basis', (
    tester,
  ) async {
    await expectDeclaredResources(
      tester,
      basis: 'measured',
      peakHostBytes: 654321,
      peakAcceleratorBytes: 210987,
    );
    // A manifest-claimed measured basis is reported as such, with the
    // explicit caveat that Kotoha has not measured or verified it.
    expect(find.textContaining('has not measured or verified'), findsOneWidget);
  });

  testAndroid('integrity check needs distinct consent and reports success', (
    tester,
  ) async {
    setTestViewport(tester, const Size(800, 1000));
    const terms = 'Synthetic license body';
    await installOpenReview(tester, terms, accept: false);
    expect(find.byKey(const ValueKey('verify-model-files')), findsNothing);
    await acceptTerms(tester);

    final verifyButton = find.byKey(const ValueKey('verify-model-files'));
    expect(verifyButton, findsOneWidget);
    methods.clear();
    await tester.ensureVisible(verifyButton);
    await tester.tap(verifyButton);
    await tester.pumpAndSettle();

    // Separate, session-only consent explains revalidation without showing
    // the terms content or recording approval.
    expect(
      find.byKey(const ValueKey('model-integrity-consent-dialog')),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('model-integrity-consent-dialog')),
        matching: find.text(AppLocalizationsEn().modelFolderProviderNotice),
      ),
      findsOneWidget,
    );
    expect(
      find.textContaining(
        'verifies the manifest and terms against this session',
        findRichText: true,
      ),
      findsOneWidget,
    );
    expect(
      find.textContaining(
        'streams the declared model files in place',
        findRichText: true,
      ),
      findsOneWidget,
    );
    expect(
      find.textContaining(
        'Model-file bytes are not copied into the app or stored',
        findRichText: true,
      ),
      findsOneWidget,
    );
    expect(
      find.textContaining(
        'This does not grant translation permission',
        findRichText: true,
      ),
      findsOneWidget,
    );
    expect(
      find.textContaining(
        'do not prove origin, authenticity',
        findRichText: true,
      ),
      findsOneWidget,
    );
    expect(find.text(terms), findsNothing);
    expect(methods, isEmpty);
    expect(verifyRequests, isEmpty);

    await tester.tap(find.byKey(const ValueKey('decline-model-integrity')));
    await tester.pumpAndSettle();
    expect(methods, isEmpty);
    expect(verifyRequests, isEmpty);
    expect(find.byKey(const ValueKey('model-integrity-success')), findsNothing);

    await tester.ensureVisible(verifyButton);
    await tester.tap(verifyButton);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('confirm-model-integrity')));
    await tester.pumpAndSettle();

    expect(verifyRequests.length, 1);
    const expectedFiles = int.fromEnvironment(
      'KOTOHA_TEST_EXPECT_MODEL_VERIFY_MAX_FILES',
    );
    const expectedFileBytes = int.fromEnvironment(
      'KOTOHA_TEST_EXPECT_MODEL_VERIFY_MAX_FILE_BYTES',
    );
    const expectedTotalBytes = int.fromEnvironment(
      'KOTOHA_TEST_EXPECT_MODEL_VERIFY_MAX_TOTAL_BYTES',
    );
    if (expectedFiles != 0 ||
        expectedFileBytes != 0 ||
        expectedTotalBytes != 0) {
      expect(expectedFiles, greaterThan(0));
      expect(expectedFileBytes, greaterThan(0));
      expect(expectedTotalBytes, greaterThan(0));
      expect(modelVerificationMaxFiles, expectedFiles);
      expect(modelVerificationMaxFileBytes, expectedFileBytes);
      expect(modelVerificationMaxTotalBytes, expectedTotalBytes);
    }
    final declared = (verifyRequests.single['files'] as List).single;
    expect(declared, {
      'path': 'weights.bin',
      'sizeBytes': 8,
      'sha256': 'a' * 64,
    });
    expect(verifyRequests.single['maxFiles'], modelVerificationMaxFiles);
    expect(
      verifyRequests.single['maxFileBytes'],
      modelVerificationMaxFileBytes,
    );
    expect(
      verifyRequests.single['maxTotalBytes'],
      modelVerificationMaxTotalBytes,
    );
    expect(
      find.byKey(const ValueKey('model-integrity-success')),
      findsOneWidget,
    );
    expect(
      find.textContaining('Declared model files matched', findRichText: true),
      findsOneWidget,
    );
    // Initial review and integrity recheck read only signed metadata and
    // terms; weight bytes never crossed into Dart.
    expect(requests, [
      ...manifestRequests,
      'license/terms.txt',
      ...manifestRequests,
      'license/terms.txt',
    ]);
    expect(methods.where((method) => method == 'verifyFiles').length, 1);
  });

  testAndroid('integrity recheck rejects changed reviewed package terms', (
    tester,
  ) async {
    await installOpenReview(tester, 'Accepted synthetic license');

    // The selected folder now contains a different, validly signed package
    // with the same declared model-file metadata but different reviewed terms.
    package = reader(fullManifest('Changed synthetic license'), {
      'license/terms.txt': 'Changed synthetic license',
    }).files;
    methods.clear();
    requests.clear();
    verifyRequests.clear();

    await verifyModelFiles(tester);

    expect(methods, [
      'selectDirectory',
      'readFile',
      'readFile',
      'readFile',
      'release',
    ]);
    expect(requests, [...manifestRequests, 'license/terms.txt']);
    expect(verifyRequests, isEmpty);
    expect(find.byKey(const ValueKey('model-binding-active')), findsNothing);
    expect(find.byKey(const ValueKey('model-session-active')), findsOneWidget);
    expect(
      find.byKey(const ValueKey('model-integrity-failure')),
      findsOneWidget,
    );
  });

  testAndroid('copy records a session-only in-memory binding', (tester) async {
    setTestViewport(tester, const Size(800, 1400));
    const terms = 'Synthetic license body';
    await installOpenReview(tester, terms);

    final strings = AppLocalizationsEn();
    final binding = find.byKey(const ValueKey('model-binding-active'));
    expect(binding, findsNothing);

    await confirmCopy(tester);

    expect(binding, findsOneWidget);
    final text = tester.widget<Text>(binding).data;
    expect(text, strings.modelBindingActive);
    // Fixed text only: no digests, declared paths or provider labels.
    expect(text, isNot(contains('a' * 64)));
    expect(text, isNot(contains('weights.bin')));
    expect(text, isNot(contains('fixture')));

    final clearButton = find.byKey(const ValueKey('clear-model-consent'));
    await tapVisible(tester, clearButton);
    expect(binding, findsNothing);
    expect(find.text(strings.modelConsentCleared), findsOneWidget);
  });

  testAndroid(
    'scrolling source section away preserves model session and pending JSON edits',
    (tester) async {
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await installOpenReview(tester, 'Synthetic license body');
      await confirmCopy(tester);
      expect(
        find.byKey(const ValueKey('model-session-active')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('model-binding-active')),
        findsOneWidget,
      );

      final sourceField = find.byKey(const ValueKey('source-text'));
      await tapVisible(tester, sourceField);
      await tester.enterText(sourceField, '{"title":"hello"}');
      await tester.pumpAndSettle();
      await tapVisible(
        tester,
        find.byKey(const ValueKey('structured-json-panel')),
      );
      final jsonField = find.byKey(
        const ValueKey<String>('structured-json-field-0'),
      );
      await tapVisible(tester, jsonField);
      await tester.enterText(jsonField, 'pending edit');
      await tester.pumpAndSettle();
      expect(
        tester.widget<TextField>(jsonField).controller!.text,
        'pending edit',
      );

      tester.view.physicalSize = const Size(800, 200);
      tester.view.devicePixelRatio = 1;
      await tester.pumpAndSettle();
      final pageList = find.byType(ListView).first;
      for (var index = 1; index < 6; index++) {
        final addTranslation = find.text('Add translation');
        await tester.dragUntilVisible(
          addTranslation,
          pageList,
          const Offset(0, -400),
        );
        await tester.pumpAndSettle();
        await tester.tap(addTranslation);
        await tester.pumpAndSettle();
      }
      final position = tester
          .state<ScrollableState>(find.byType(Scrollable).first)
          .position;
      position.jumpTo(position.maxScrollExtent);
      await tester.pumpAndSettle();
      position.jumpTo(0);
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey('model-session-active')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('model-binding-active')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey<String>('structured-json-field-0')),
        findsOneWidget,
      );
      expect(
        tester.widget<TextField>(jsonField).controller!.text,
        'pending edit',
      );
    },
  );

  testAndroid('a failed recheck invalidates an earlier verified binding', (
    tester,
  ) async {
    setTestViewport(tester, const Size(800, 1400));
    const terms = 'Synthetic license body';
    await installOpenReview(tester, terms);

    final binding = find.byKey(const ValueKey('model-binding-active'));
    await confirmCopy(tester);
    await verifyModelFiles(tester);
    expect(binding, findsOneWidget);
    expect(
      find.byKey(const ValueKey('model-integrity-success')),
      findsOneWidget,
    );

    // The same session consent is rechecked, but the files no longer match.
    verifyReplies = false;
    await verifyModelFiles(tester);

    expect(
      find.byKey(const ValueKey('model-integrity-failure')),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('model-integrity-success')), findsNothing);
    expect(binding, findsNothing);
    expect(find.byKey(const ValueKey('model-session-active')), findsOneWidget);
  });

  testAndroid('a release failure after a hash match never binds', (
    tester,
  ) async {
    setTestViewport(tester, const Size(800, 1400));
    const terms = 'Synthetic license body';
    await installOpenReview(tester, terms);

    final binding = find.byKey(const ValueKey('model-binding-active'));
    await confirmCopy(tester);
    await verifyModelFiles(tester);
    expect(binding, findsOneWidget);
    expect(
      find.byKey(const ValueKey('model-integrity-success')),
      findsOneWidget,
    );

    // A matching hash is not enough: the temporary grant must also be
    // released before the earlier binding can be replaced.
    releaseThrows = true;
    await verifyModelFiles(tester);

    expect(verifyRequests.length, 2);
    expect(
      find.byKey(const ValueKey('model-integrity-failure')),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('model-integrity-success')), findsNothing);
    expect(find.text(AppLocalizationsEn().modelIntegritySuccess), findsNothing);
    expect(binding, findsNothing);
    expect(find.byKey(const ValueKey('model-session-active')), findsOneWidget);
  });

  testAndroid('integrity failure and cancelled selection fail closed', (
    tester,
  ) async {
    setTestViewport(tester, const Size(800, 1000));
    const terms = 'Synthetic license body';
    await installOpenReview(tester, terms, verify: false);
    await verifyModelFiles(tester);
    expect(verifyRequests.length, 1);
    expect(
      find.byKey(const ValueKey('model-integrity-failure')),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('model-integrity-success')), findsNothing);
    expect(find.byKey(const ValueKey('model-binding-active')), findsNothing);
    // Acceptance stays session-only and no runtime control appears.
    expect(find.byKey(const ValueKey('model-session-active')), findsOneWidget);
  });

  testAndroid(
    'cancelling verification keeps the workspace locked until reply',
    (tester) async {
      setTestViewport(tester, const Size(800, 1000));
      installFixture('Synthetic license body');
      verifyGate = Completer<Object?>();
      await openAndroid(tester);
      await acceptTerms(tester);

      final restore = find.byKey(const ValueKey('restore-workspace'));
      await tester.ensureVisible(restore);
      expect(tester.widget<OutlinedButton>(restore).onPressed, isNotNull);

      final verifyButton = find.byKey(const ValueKey('verify-model-files'));
      await tester.ensureVisible(verifyButton);
      await tester.tap(verifyButton);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('confirm-model-integrity')));
      await tester.pump();

      expect(verifyRequests.length, 1);
      expect(tester.widget<OutlinedButton>(restore).onPressed, isNull);
      expect(
        tester
            .widget<OutlinedButton>(
              find.byKey(const ValueKey('review-model-terms')),
            )
            .onPressed,
        isNull,
      );

      await tester.pumpAndSettle();
      final cancel = find.byKey(const ValueKey('cancel-model-transfer'));
      await tapVisible(tester, cancel);
      expect(methods.last, 'release');
      expect(tester.widget<OutlinedButton>(restore).onPressed, isNull);
      // Even if the native check completed just before release, do not
      // report success after the user requested cancellation.
      verifyGate!.complete(true);
      verifyGate = null;
      await tester.pumpAndSettle();
      expect(cancel, findsNothing);
      expect(
        find.text(AppLocalizationsEn().modelIntegrityFailure),
        findsOneWidget,
      );
      expect(tester.widget<OutlinedButton>(restore).onPressed, isNotNull);
    },
  );

  testAndroid('integrity check without a folder selection reports failure', (
    tester,
  ) async {
    setTestViewport(tester, const Size(800, 1000));
    const terms = 'Synthetic license body';
    await installOpenReview(tester, terms);
    // The temporary grant is released after review; a declined re-selection
    // fails closed without invoking the verifier.
    selectReplies = false;
    await verifyModelFiles(tester);
    expect(verifyRequests, isEmpty);
    expect(
      find.byKey(const ValueKey('model-integrity-failure')),
      findsOneWidget,
    );
  });

  testAndroid('a long model name keeps the terms reachable', (tester) async {
    setTestViewport(tester, const Size(360, 1100));
    installFixture(
      'Synthetic license body',
      displayName: 'Multilingual Model Edition ' * 40,
    );
    await openAndroid(tester);
    await tester.ensureVisible(reviewButton());
    await tapVisible(tester, reviewButton());
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    final termsBody = find.text('Synthetic license body');
    expect(termsBody, findsOneWidget);
    await tester.ensureVisible(termsBody);
    await tester.pumpAndSettle();
    final termsRect = tester.getRect(termsBody);
    final view = tester.view.physicalSize / tester.view.devicePixelRatio;
    expect(termsRect.top, greaterThanOrEqualTo(0));
    expect(termsRect.bottom, lessThanOrEqualTo(view.height));
    expect(tester.takeException(), isNull);
    await tester.tap(find.byKey(const ValueKey('decline-model-terms')));
    await tester.pumpAndSettle();
  });

  testAndroid('declined review records no approval and clears session', (
    tester,
  ) async {
    const terms = 'Synthetic license body';
    await installOpenReview(tester, terms, accept: false);

    await tapVisible(tester, reviewButton());
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('decline-model-terms')));
    await tester.pumpAndSettle();

    expect(find.textContaining('declined'), findsOneWidget);
    expect(find.byKey(const ValueKey('model-session-active')), findsNothing);
    expect(requests, [...manifestRequests, 'license/terms.txt']);
    expect(requests.contains('weights.bin'), isFalse);
  });

  test('English terms-verification status uses count-neutral wording', () {
    final strings = AppLocalizationsEn();
    expect(
      strings.modelAllTermsVerified(1),
      'Declared terms files verified before review: 1.',
    );
    expect(
      strings.modelAllTermsVerified(2),
      'Declared terms files verified before review: 2.',
    );
  });

  testAndroid('localized review keeps honesty notices', (tester) async {
    binding.platformDispatcher.localesTestValue = [const Locale('ja')];
    const terms = '合成ライセンス本文';
    await installOpenReview(tester, terms, accept: false);
    await tapVisible(tester, reviewButton());
    await tester.pumpAndSettle();
    final strings = AppLocalizations.of(
      tester.element(find.byType(Scaffold).first),
    )!;
    expect(find.text(strings.modelFolderProviderNotice), findsOneWidget);
    expect(
      find.text(strings.modelDeclaredPublisher('fixture')),
      findsOneWidget,
    );
    expect(find.text(strings.modelIntegrityOnly), findsOneWidget);
    expect(find.text(strings.modelAllTermsVerified(1)), findsOneWidget);
    expect(find.text(terms), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('decline-model-terms')));
    await tester.pumpAndSettle();
  });
  testAndroid('clearing session consent removes the volatile binding', (
    tester,
  ) async {
    setTestViewport(tester, const Size(800, 1000));
    const terms = 'Synthetic license body';
    await installOpenReview(tester, terms, accept: false);
    expect(find.byKey(const ValueKey('model-session-active')), findsNothing);

    await acceptTerms(tester);
    expect(find.byKey(const ValueKey('model-session-active')), findsOneWidget);
    final clearButton = find.byKey(const ValueKey('clear-model-consent'));
    expect(clearButton, findsOneWidget);
    final requestsAfterAccept = List<String>.from(requests);

    await tapVisible(tester, clearButton);

    expect(find.byKey(const ValueKey('model-session-active')), findsNothing);
    expect(clearButton, findsNothing);
    expect(
      find.text(
        'Terms accepted for this session only. Translation requires separate permission.',
      ),
      findsNothing,
    );
    expect(
      find.text('Session acceptance cleared. No approval is retained.'),
      findsOneWidget,
    );
    expect(requests, requestsAfterAccept);
  });

  testAndroid('clearing consent replaces a visible model integrity status', (
    tester,
  ) async {
    setTestViewport(tester, const Size(800, 1400));
    const terms = 'Synthetic license body';
    await installOpenReview(tester, terms);
    await confirmCopy(tester);
    await verifyModelFiles(tester);

    final strings = AppLocalizationsEn();
    final success = find.text(strings.modelIntegritySuccess);
    expect(success, findsOneWidget);
    final binding = find.byKey(const ValueKey('model-binding-active'));
    expect(binding, findsOneWidget);

    await tapVisible(tester, find.byKey(const ValueKey('clear-model-consent')));

    expect(find.byKey(const ValueKey('model-session-active')), findsNothing);
    expect(binding, findsNothing);
    expect(find.text(strings.modelConsentCleared), findsOneWidget);
    expect(success, findsNothing);
  });

  testAndroid(
    'restarting review after integrity success removes the stale status',
    (tester) async {
      setTestViewport(tester, const Size(800, 1400));
      const terms = 'Synthetic license body';
      await installOpenReview(tester, terms);
      expect(
        find.byKey(const ValueKey('model-session-active')),
        findsOneWidget,
      );

      await confirmCopy(tester);
      final verifyButton = find.byKey(const ValueKey('verify-model-files'));
      await tester.ensureVisible(verifyButton);
      await tester.tap(verifyButton);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('confirm-model-integrity')));
      await tester.pumpAndSettle();

      final strings = AppLocalizationsEn();
      final success = find.text(strings.modelIntegritySuccess);
      expect(success, findsOneWidget);
      final binding = find.byKey(const ValueKey('model-binding-active'));
      expect(binding, findsOneWidget);

      // Cancelling the new folder selection issues no review notice, so the
      // invalidated binding must not leave its old status on screen.
      selectReplies = false;
      final review = reviewButton();
      Scrollable.of(tester.element(review)).position.jumpTo(0);
      await tester.pumpAndSettle();
      await tester.tap(review);
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('model-session-active')), findsNothing);
      expect(binding, findsNothing);
      expect(success, findsNothing);
    },
  );

  testAndroid('release failure clears consent and explains why', (
    tester,
  ) async {
    setTestViewport(tester, const Size(800, 1000));
    const terms = 'Synthetic license body';
    await installOpenReview(tester, terms, releaseFails: true, accept: false);

    await tapVisible(tester, reviewButton());
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('accept-model-terms')));
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('model-session-active')), findsNothing);
    expect(find.byKey(const ValueKey('verify-model-files')), findsNothing);
    expect(
      find.text(
        'Temporary folder access could not be released. '
        'Session acceptance was cleared.',
      ),
      findsOneWidget,
    );
  });

  testAndroid('clearing consent supersedes a real queued workspace notice', (
    tester,
  ) async {
    setTestViewport(tester, const Size(800, 1400));
    const terms = 'Synthetic license body';
    await installOpenReview(tester, terms);

    await verifyModelFiles(tester);

    final strings = AppLocalizationsEn();
    final success = find.text(strings.modelIntegritySuccess);
    expect(success, findsOneWidget);

    // A real ordinary notice queues behind the visible integrity result.
    final copyButton = find.byKey(const ValueKey('copy-workspace'));
    await tester.ensureVisible(copyButton);
    await tester.tap(copyButton);
    await tester.pumpAndSettle();

    final clearButton = find.byKey(const ValueKey('clear-model-consent'));
    await tapVisible(tester, clearButton);

    expect(find.text(strings.modelConsentCleared), findsOneWidget);
    expect(success, findsNothing);
    // Withdrawal retires only its own status; the queued copy notice stays.
    expect(find.text(strings.emptyWorkspaceCopyNotice), findsOneWidget);
  });

  testAndroid('model status is visible on a short viewport', (tester) async {
    setTestViewport(tester, const Size(800, 250));
    await installOpenReview(tester, 'Synthetic license body', accept: false);
    final strings = AppLocalizationsEn();

    // Invoke the callbacks directly: at this viewport the controls are
    // outside the rendered area, but the status must still be brought into
    // view once the accepted review reports its result.
    tester.widget<OutlinedButton>(reviewButton()).onPressed!();
    await tester.pumpAndSettle();
    tester
        .widget<FilledButton>(find.byKey(const ValueKey('accept-model-terms')))
        .onPressed!();
    await tester.pumpAndSettle();

    final status = find.text(strings.modelConsentSessionOnly);
    expect(status, findsOneWidget);
    final rect = tester.getRect(status);
    final viewport = tester.view.physicalSize / tester.view.devicePixelRatio;
    expect(rect.top, lessThan(viewport.height));
    expect(rect.bottom, greaterThan(0.0));
    expect(tester.takeException(), isNull);
  });

  testAndroid('a new review retires a stale status but keeps other notices', (
    tester,
  ) async {
    setTestViewport(tester, const Size(800, 1400));
    const terms = 'Synthetic license body';
    await installOpenReview(tester, terms);

    final strings = AppLocalizationsEn();
    final consentStatus = find.text(strings.modelConsentSessionOnly);
    expect(consentStatus, findsOneWidget);

    // An ordinary notice stays in the shared queue; model status is owned
    // by the screen and never displaces it.
    final copyButton = find.byKey(const ValueKey('copy-workspace'));
    final position = Scrollable.of(tester.element(copyButton)).position;
    position.jumpTo(position.maxScrollExtent);
    await tester.pumpAndSettle();
    await tester.tap(copyButton);
    await tester.pumpAndSettle();
    expect(find.text(strings.emptyWorkspaceCopyNotice), findsOneWidget);

    // Cancel the new selection: no review notice replaces the old status.
    selectReplies = false;
    final review = reviewButton();
    Scrollable.of(tester.element(review)).position.jumpTo(0);
    await tester.pumpAndSettle();
    await tester.tap(review);
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('model-session-active')), findsNothing);
    expect(consentStatus, findsNothing);
    // Cancelling the review does not clear unrelated workspace notices.
    expect(find.text(strings.emptyWorkspaceCopyNotice), findsOneWidget);
  });

  testAndroid('cleared consent status does not survive a cancelled restart', (
    tester,
  ) async {
    setTestViewport(tester, const Size(800, 1400));
    await installOpenReview(tester, 'Synthetic license body');
    final strings = AppLocalizationsEn();
    final cleared = find.text(strings.modelConsentCleared);

    final clearButton = find.byKey(const ValueKey('clear-model-consent'));
    await tapVisible(tester, clearButton);
    expect(cleared, findsOneWidget);

    selectReplies = false;
    final review = reviewButton();
    Scrollable.of(tester.element(review)).position.jumpTo(0);
    await tester.pumpAndSettle();
    await tester.tap(review);
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('model-session-active')), findsNothing);
    expect(cleared, findsNothing);
  });

  testAndroid(
    'a cancelled review during snackbar exit does not show stale consent',
    (tester) async {
      setTestViewport(tester, const Size(800, 1400));
      await installOpenReview(tester, 'Synthetic license body', accept: false);
      final strings = AppLocalizationsEn();

      // An ordinary notice is visible before the consent notice is queued.
      final copyButton = find.byKey(const ValueKey('copy-workspace'));
      final copyPosition = Scrollable.of(tester.element(copyButton)).position;
      copyPosition.jumpTo(copyPosition.maxScrollExtent);
      await tester.pumpAndSettle();
      await tester.tap(copyButton);
      await tester.pumpAndSettle();
      expect(find.text(strings.emptyWorkspaceCopyNotice), findsOneWidget);

      final review = reviewButton();
      Scrollable.of(tester.element(review)).position.jumpTo(0);
      await tester.pumpAndSettle();
      await tester.tap(review);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('accept-model-terms')));
      // Leave the notice exit animation in flight: the short pump is
      // essential to catch stale text after the binding is invalidated.
      await tester.pump(const Duration(milliseconds: 200));

      selectReplies = false;
      await tester.tap(review);
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('model-session-active')), findsNothing);
      expect(find.text(strings.modelConsentSessionOnly), findsNothing);
    },
  );

  test(
    'store seals acceptance: a verified review is not an authorization',
    () async {
      final manifest = fullManifest(
        'Synthetic license',
        mutate: (m) => {...m, 'display_name': 'Test model'},
      );
      final files = reader(manifest, {
        'license/terms.txt': 'Synthetic license',
      }).files;
      final verified = await fixtureImporter.verify(MemoryReader(files));
      // A merely verified review carries no acceptance and is not the
      // sealed authorization type the wrapper requires.
      expect(verified, isA<VerifiedTerms>());
      expect(verified, isNot(isA<EphemeralModelAuthorization>()));
      final accepted = await fixtureImporter.run(
        MemoryReader(files),
        (_) async => true,
      );
      expect(accepted, isNotNull);
      expect(accepted!.identity, verified.identity);
      expect(accepted.manifestDigest, verified.manifestDigest);
      expect(accepted.termsDigest, verified.termsDigest);
      // Fixed diagnostics only: no paths or digests are exposed.
      expect(accepted.modelId, 'test-model');
    },
  );

  testAndroid('review action shows provider notice before folder selection', (
    tester,
  ) async {
    await installOpenReview(
      tester,
      'Synthetic license body',
      select: false,
      accept: false,
    );
    final strings = AppLocalizationsEn();
    final notice = find.byKey(const ValueKey('model-folder-provider-notice'));
    expect(notice, findsOneWidget);
    expect(find.text(strings.modelFolderProviderNotice), findsOneWidget);
    // The notice is reachable in the scroll order before the action.
    await tester.ensureVisible(notice);
    await tester.pumpAndSettle();
    final noticeRect = tester.getRect(notice);
    final reviewRect = tester.getRect(reviewButton());
    final listRect = tester.getRect(find.byType(ListView).first);
    expect(noticeRect.bottom, lessThanOrEqualTo(reviewRect.top));
    expect(noticeRect.top, greaterThanOrEqualTo(listRect.top));
    expect(noticeRect.bottom, lessThanOrEqualTo(listRect.bottom));
    expect(methods, isEmpty);
    // Review continues directly to the picker (no new confirmation gate);
    // cancelling there still avoids any package reads or terms dialog.
    await tapVisible(tester, reviewButton());
    await tester.pumpAndSettle();
    expect(methods, ['selectDirectory', 'release']);
    expect(requests, isEmpty);
    expect(find.byKey(const ValueKey('accept-model-terms')), findsNothing);
  });

  testAndroid(
    'copy confirmation discloses provider activity before selection',
    (tester) async {
      await installOpenReview(tester, 'Synthetic license');
      methods.clear();
      await tapVisible(
        tester,
        find.byKey(const ValueKey('copy-model-package')),
      );
      expect(
        find.textContaining(
          AppLocalizationsEn().modelFolderProviderNotice.substring(0, 20),
          findRichText: true,
        ),
        findsNWidgets(2),
      );
      expect(
        find.textContaining('Select the same folder again', findRichText: true),
        findsOneWidget,
      );
      expect(methods, isEmpty);
      await tester.tap(
        find.byKey(const ValueKey('decline-model-copy-consent')),
      );
      await tester.pumpAndSettle();
      expect(methods, isEmpty);
      expect(storeRequests, isEmpty);
      expect(requests, [...manifestRequests, 'license/terms.txt']);
    },
  );

  testAndroid('failed deletion preserves the stored copy for retry', (
    tester,
  ) async {
    installFixture('Synthetic license');
    storedIdentity = fixtureIdentity();
    await openAndroid(tester);
    await acceptTerms(tester);
    await confirmCopy(tester);
    expect(find.byKey(const ValueKey('model-binding-active')), findsOneWidget);
    // An active binding cannot be reserved for deletion.
    methods.clear();
    await confirmDelete(tester);
    expect(methods, ['listStored']);
    expect(find.text(AppLocalizationsEn().modelDeleteInUse), findsOneWidget);
    // Withdraw to an inactive binding before attempting deletion.
    final clear = find.byKey(const ValueKey('clear-model-consent'));
    await tapVisible(tester, clear);

    final strings = AppLocalizationsEn();
    // A native refusal and a native error both abort the reservation: the
    // stored copy stays listed and a retry is allowed.
    await openStored(tester);
    for (final mode in ['refused', 'thrown']) {
      deleteSucceeds = mode != 'refused';
      deleteThrows = mode == 'thrown';
      deleteRequests = [];
      await tester.tap(find.text(strings.deleteStoredModel));
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey('confirm-delete-stored-model')),
      );
      await tester.pumpAndSettle();
      expect(deleteRequests, hasLength(1));
      expect(find.text(strings.modelDeleteFailure), findsOneWidget);
      // The failed delete aborted the reservation: the stored copy is still
      // listed and a retry is allowed.
      await openStored(tester);
      expect(find.text('test-model'), findsOneWidget);
    }

    deleteThrows = false;
    deleteSucceeds = true;
    await tester.tap(find.text(strings.deleteStoredModel));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('confirm-delete-stored-model')));
    await tester.pumpAndSettle();
    expect(find.text(strings.modelDeleteSuccess), findsOneWidget);
    await openStored(tester);
    expect(find.text(strings.modelStoredEmpty), findsOneWidget);
  });

  testAndroid('runtime-use consent grants and revokes distinctly', (
    tester,
  ) async {
    setTestViewport(tester, const Size(800, 1000));
    installFixture('Synthetic model terms');
    await openAndroid(
      tester,
      promptPolicy: {
        (
          ModelPackageProvenance.deploymentSigned,
          hash(package['model_manifest.json']!),
          'de',
          'ar',
        ): const PlamoPrompting(),
      },
    );
    await acceptTerms(tester);
    expect(find.byKey(const ValueKey('model-session-active')), findsOneWidget);
    expect(
      find.byKey(const ValueKey('model-runtime-use-active')),
      findsNothing,
    );

    expect(find.byKey(const ValueKey('allow-model-runtime-use')), findsNothing);
    await tapVisible(tester, find.byKey(const ValueKey('verify-model-files')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('confirm-model-integrity')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('allow-model-runtime-use')), findsNothing);
    await confirmCopy(tester);
    expect(find.byKey(const ValueKey('model-binding-active')), findsOneWidget);

    await grantRuntimeUse(tester, 'de → ar');
    expect(
      find.byKey(const ValueKey('revoke-model-runtime-use')),
      findsOneWidget,
    );

    await tapVisible(
      tester,
      find.byKey(const ValueKey('revoke-model-runtime-use')),
    );
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('model-runtime-use-active')),
      findsNothing,
    );
    expect(
      find.byKey(const ValueKey('allow-model-runtime-use')),
      findsOneWidget,
    );
  });
}
