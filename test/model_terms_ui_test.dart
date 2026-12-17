import 'dart:async';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kotoha/editor_config.dart';
import 'package:kotoha/l10n/app_localizations.dart';
import 'package:kotoha/l10n/app_localizations_en.dart';
import 'package:kotoha/main.dart';
import 'package:kotoha/model_terms_import.dart';

import 'support/synthetic_model_package.dart';

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();

  const channel = MethodChannel('org.kotoha/model_package');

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

  String hash(List<int> data) => sha256.convert(data).toString();

  Map<String, String> fixtureIdentity() {
    const path = 'license/terms.txt';
    final termsHash = hash(package[path]!);
    return {
      'modelId': 'test-model',
      'manifestDigest': hash(package['model_manifest.json']!),
      'signatureSha256': hash(package['model_manifest.sig']!),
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
          return true;
        case 'listStored':
          listRequests.add(call.arguments);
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

  Future<void> openAndroid(
    WidgetTester tester, {
    String trustedModelManifestKeysJson = fixtureTrustJson,
  }) async {
    await tester.pumpWidget(
      KotohaApp(trustedModelManifestKeysJson: trustedModelManifestKeysJson),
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
    expect(find.byKey(const ValueKey('model-binding-active')), findsNothing);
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

  testAndroid('stored terms are verified offline without recording consent', (
    tester,
  ) async {
    const terms = 'Stored synthetic license';
    installFixture(terms, select: false);
    storedIdentity = fixtureIdentity();
    await openAndroid(tester);
    expect(methods, isEmpty);
    final strings = AppLocalizationsEn();
    await openStored(tester);
    expect(find.text('test-model'), findsOneWidget);
    await tester.tap(find.text(strings.modelStoredNextPage));
    await tester.pumpAndSettle();
    expect(find.text(strings.modelStoredEnd), findsOneWidget);
    await tester.tap(find.text(strings.modelStoredFirstPage));
    await tester.pumpAndSettle();
    await tester.tap(find.text(strings.reviewStoredModel));
    await tester.pumpAndSettle();

    await inspectCoverage(tester, 'test-license', 2);
    expect(find.text(terms), findsOneWidget);
    expect(find.byKey(const ValueKey('accept-model-terms')), findsNothing);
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
    await tester.tap(find.text('Close'));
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
    await verifyModelFiles(tester);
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

  testWidgets(
    'invalid signature never opens review and releases the selection',
    (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      try {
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
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    },
  );

  testWidgets('terms review shows complete terms and session acceptance', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    try {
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

      expect(find.textContaining('session only'), findsOneWidget);
      // Session digest binding is retained in volatile state.
      expect(
        find.byKey(const ValueKey('model-session-active')),
        findsOneWidget,
      );
      // Only manifest and declared terms were read; no weight path.
      expect(requests, [...manifestRequests, 'license/terms.txt']);
      expect(requests.contains('weights.bin'), isFalse);
      expect(methods.contains('release'), isTrue);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets('review shows declared routes as unverified manifest claims', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    try {
      const terms = 'Synthetic license body';
      await installOpenReview(tester, terms, accept: false);

      await tapVisible(tester, reviewButton());
      await tester.pumpAndSettle();

      expect(find.text('Declared capabilities (unverified)'), findsOneWidget);
      expect(
        find.textContaining(
          'not verified support, availability, quality or runtime authorization',
          findRichText: true,
        ),
        findsOneWidget,
      );
      expect(
        find.text(
          AppLocalizationsEn().modelDeclaredCapability('translation.text'),
        ),
        findsOneWidget,
      );
      expect(
        find.text(AppLocalizationsEn().modelDeclaredRouteUser('de', 'ar')),
        findsOneWidget,
      );
      // Displaying declared routes does not read weights or enable runtime.
      expect(requests, [...manifestRequests, 'license/terms.txt']);
      expect(requests.contains('weights.bin'), isFalse);
      expect(find.byKey(const ValueKey('model-session-active')), findsNothing);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets(
    'review renders every declared capability and evidence without opening weights',
    (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      try {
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
        // Declared evaluation is not confused with measured support, and the
        // arbitrary evidence reference is never displayed.
        expect(
          find.text(strings.modelDeclaredCapabilitiesNote),
          findsOneWidget,
        );
        expect(find.textContaining('eval-report-1'), findsNothing);
        expect(find.textContaining('not measured'), findsOneWidget);
        // Displaying declarations does not read weights or enable runtime.
        expect(requests, [...manifestRequests, 'license/terms.txt']);
        expect(requests.contains('weights.bin'), isFalse);
        expect(
          find.byKey(const ValueKey('model-session-active')),
          findsNothing,
        );
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    },
  );

  testWidgets('review shows declared resource needs with declared basis', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    try {
      const terms = 'Synthetic license body';
      const conditionsSentinel = 'conditions-sentinel-declared-xyz';
      final manifest = fullManifest(
        terms,
        mutate: (m) {
          final resources = Map<String, Object?>.from(
            m['resources'] as Map<String, Object?>,
          );
          resources['peak_host_bytes'] = 123456;
          resources['peak_accelerator_bytes'] = 789012;
          resources['basis'] = 'declared';
          resources['conditions'] = conditionsSentinel;
          return {...m, 'resources': resources};
        },
      );
      final expectedStorage =
          (manifest['resources'] as Map<String, Object?>)['storage_bytes']
              as int;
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
        find.text(strings.modelDeclaredPeakHostBytes(123456)),
        findsOneWidget,
      );
      expect(
        find.text(strings.modelDeclaredPeakAcceleratorBytes(789012)),
        findsOneWidget,
      );
      expect(
        find.text(strings.modelDeclaredResourcesBasisDeclared),
        findsOneWidget,
      );
      expect(find.textContaining('Manifest-declared'), findsWidgets);
      expect(find.textContaining('not independently verified'), findsWidgets);
      expect(find.textContaining('do not establish device fit'), findsWidgets);
      expect(
        find.textContaining('not the full private-copy footprint'),
        findsOneWidget,
      );
      // Arbitrary conditions text is never displayed.
      expect(find.textContaining(conditionsSentinel), findsNothing);
      expect(find.textContaining('weights.bin'), findsNothing);
      // Displaying declarations does not read weights or enable runtime.
      expect(requests, [...manifestRequests, 'license/terms.txt']);
      expect(requests.contains('weights.bin'), isFalse);
      expect(find.byKey(const ValueKey('model-session-active')), findsNothing);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets('review shows declared resource needs with measured basis', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    try {
      const terms = 'Synthetic license body';
      const conditionsSentinel = 'conditions-sentinel-measured-xyz';
      final manifest = fullManifest(
        terms,
        mutate: (m) {
          final resources = Map<String, Object?>.from(
            m['resources'] as Map<String, Object?>,
          );
          resources['peak_host_bytes'] = 654321;
          resources['peak_accelerator_bytes'] = 210987;
          resources['basis'] = 'measured';
          resources['conditions'] = conditionsSentinel;
          return {...m, 'resources': resources};
        },
      );
      final expectedStorage =
          (manifest['resources'] as Map<String, Object?>)['storage_bytes']
              as int;
      installFixture(terms);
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
        find.text(strings.modelDeclaredPeakHostBytes(654321)),
        findsOneWidget,
      );
      expect(
        find.text(strings.modelDeclaredPeakAcceleratorBytes(210987)),
        findsOneWidget,
      );
      // A manifest-claimed measured basis is reported as such, with the
      // explicit caveat that Kotoha has not measured or verified it.
      expect(
        find.text(strings.modelDeclaredResourcesBasisMeasured),
        findsOneWidget,
      );
      expect(
        find.textContaining('has not measured or verified'),
        findsOneWidget,
      );
      expect(find.textContaining('not independently verified'), findsWidgets);
      expect(find.textContaining(conditionsSentinel), findsNothing);
      expect(find.textContaining('weights.bin'), findsNothing);
      expect(requests, [...manifestRequests, 'license/terms.txt']);
      expect(requests.contains('weights.bin'), isFalse);
      expect(find.byKey(const ValueKey('model-session-active')), findsNothing);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets('integrity check needs distinct consent and reports success', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    tester.view.physicalSize = const Size(800, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    try {
      const terms = 'Synthetic license body';
      await installOpenReview(tester, terms, accept: false);
      expect(find.byKey(const ValueKey('verify-model-files')), findsNothing);
      await acceptTerms(tester);

      final verifyButton = find.byKey(const ValueKey('verify-model-files'));
      expect(verifyButton, findsOneWidget);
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
        find.textContaining(
          'verifies the signed manifest and terms against this session',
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
          'model-file bytes are not copied into the app or stored',
          findRichText: true,
        ),
        findsOneWidget,
      );
      expect(
        find.textContaining('No engine is enabled', findRichText: true),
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
      expect(verifyRequests, isEmpty);

      await tester.tap(find.byKey(const ValueKey('decline-model-integrity')));
      await tester.pumpAndSettle();
      expect(verifyRequests, isEmpty);
      expect(
        find.byKey(const ValueKey('model-integrity-success')),
        findsNothing,
      );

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
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets('integrity recheck rejects changed reviewed package terms', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    try {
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
      expect(
        find.byKey(const ValueKey('model-session-active')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('model-integrity-failure')),
        findsOneWidget,
      );
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets('verified integrity records a session-only in-memory binding', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    tester.view.physicalSize = const Size(800, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    try {
      const terms = 'Synthetic license body';
      await installOpenReview(tester, terms);

      final strings = AppLocalizationsEn();
      final binding = find.byKey(const ValueKey('model-binding-active'));
      expect(binding, findsNothing);

      final verifyButton = find.byKey(const ValueKey('verify-model-files'));
      await tester.ensureVisible(verifyButton);
      await tester.tap(verifyButton);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('confirm-model-integrity')));
      await tester.pumpAndSettle();

      expect(binding, findsOneWidget);
      final text = tester.widget<Text>(binding).data;
      expect(text, strings.modelBindingActive);
      expect(text, contains('In-memory digest binding'));
      // Fixed text only: no digests, declared paths or provider labels.
      expect(text, isNot(contains('a' * 64)));
      expect(text, isNot(contains('weights.bin')));
      expect(text, isNot(contains('fixture')));

      final clearButton = find.byKey(const ValueKey('clear-model-consent'));
      await tapVisible(tester, clearButton);
      expect(binding, findsNothing);
      expect(find.text(strings.modelConsentCleared), findsOneWidget);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets(
    'scrolling source section away preserves model session and pending JSON edits',
    (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      try {
        await installOpenReview(tester, 'Synthetic license body');
        await verifyModelFiles(tester);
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
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    },
  );

  testWidgets('a failed recheck invalidates an earlier verified binding', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    tester.view.physicalSize = const Size(800, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    try {
      const terms = 'Synthetic license body';
      await installOpenReview(tester, terms);

      final binding = find.byKey(const ValueKey('model-binding-active'));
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
      expect(
        find.byKey(const ValueKey('model-integrity-success')),
        findsNothing,
      );
      expect(binding, findsNothing);
      expect(
        find.byKey(const ValueKey('model-session-active')),
        findsOneWidget,
      );
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets('a release failure after a hash match never binds', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    tester.view.physicalSize = const Size(800, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    try {
      const terms = 'Synthetic license body';
      await installOpenReview(tester, terms);

      final binding = find.byKey(const ValueKey('model-binding-active'));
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
      expect(
        find.byKey(const ValueKey('model-integrity-success')),
        findsNothing,
      );
      expect(
        find.text(AppLocalizationsEn().modelIntegritySuccess),
        findsNothing,
      );
      expect(binding, findsNothing);
      expect(
        find.byKey(const ValueKey('model-session-active')),
        findsOneWidget,
      );
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets('integrity failure and cancelled selection fail closed', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    tester.view.physicalSize = const Size(800, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    try {
      const terms = 'Synthetic license body';
      await installOpenReview(tester, terms, verify: false);
      final verifyButton = find.byKey(const ValueKey('verify-model-files'));
      await tester.ensureVisible(verifyButton);
      await tester.tap(verifyButton);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('confirm-model-integrity')));
      await tester.pumpAndSettle();
      expect(verifyRequests.length, 1);
      expect(
        find.byKey(const ValueKey('model-integrity-failure')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('model-integrity-success')),
        findsNothing,
      );
      expect(find.byKey(const ValueKey('model-binding-active')), findsNothing);
      // Acceptance stays session-only and no runtime control appears.
      expect(
        find.byKey(const ValueKey('model-session-active')),
        findsOneWidget,
      );
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets('workspace restore is disabled while file verification runs', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    tester.view.physicalSize = const Size(800, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    try {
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

      verifyGate!.complete(true);
      verifyGate = null;
      await tester.pumpAndSettle();
      expect(tester.widget<OutlinedButton>(restore).onPressed, isNotNull);
    } finally {
      verifyGate = null;
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets('integrity check without a folder selection reports failure', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    tester.view.physicalSize = const Size(800, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    try {
      const terms = 'Synthetic license body';
      await installOpenReview(tester, terms);
      // The temporary grant is released after review; a declined re-selection
      // fails closed without invoking the verifier.
      selectReplies = false;
      final verifyButton = find.byKey(const ValueKey('verify-model-files'));
      await tester.ensureVisible(verifyButton);
      await tester.tap(verifyButton);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('confirm-model-integrity')));
      await tester.pumpAndSettle();
      expect(verifyRequests, isEmpty);
      expect(
        find.byKey(const ValueKey('model-integrity-failure')),
        findsOneWidget,
      );
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets('a long model name keeps the terms reachable', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    try {
      tester.view.physicalSize = const Size(360, 1100);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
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
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets('declined review records no approval and clears session', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    try {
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
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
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

  testWidgets('localized review keeps honesty notices', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    try {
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
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });
  testWidgets('clearing session consent removes the volatile binding', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    tester.view.physicalSize = const Size(800, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    try {
      const terms = 'Synthetic license body';
      await installOpenReview(tester, terms, accept: false);
      expect(find.byKey(const ValueKey('model-session-active')), findsNothing);

      await acceptTerms(tester);
      expect(
        find.byKey(const ValueKey('model-session-active')),
        findsOneWidget,
      );
      final clearButton = find.byKey(const ValueKey('clear-model-consent'));
      expect(clearButton, findsOneWidget);
      await tester.ensureVisible(clearButton);
      final requestsAfterAccept = List<String>.from(requests);

      await tester.tap(clearButton);
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('model-session-active')), findsNothing);
      expect(clearButton, findsNothing);
      expect(
        find.text(
          'Terms accepted for this session only. Runtime is not enabled.',
        ),
        findsNothing,
      );
      expect(
        find.text('Session acceptance cleared. No approval is retained.'),
        findsOneWidget,
      );
      expect(requests, requestsAfterAccept);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets('clearing consent replaces a visible model integrity status', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    tester.view.physicalSize = const Size(800, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    try {
      const terms = 'Synthetic license body';
      await installOpenReview(tester, terms);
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

      final clearButton = find.byKey(const ValueKey('clear-model-consent'));
      await tester.ensureVisible(clearButton);
      expect(success, findsOneWidget);
      await tester.tap(clearButton);
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('model-session-active')), findsNothing);
      expect(binding, findsNothing);
      expect(find.text(strings.modelConsentCleared), findsOneWidget);
      expect(success, findsNothing);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets(
    'restarting review after integrity success removes the stale status',
    (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      tester.view.physicalSize = const Size(800, 1400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      try {
        const terms = 'Synthetic license body';
        await installOpenReview(tester, terms);
        expect(
          find.byKey(const ValueKey('model-session-active')),
          findsOneWidget,
        );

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

        expect(
          find.byKey(const ValueKey('model-session-active')),
          findsNothing,
        );
        expect(binding, findsNothing);
        expect(success, findsNothing);
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    },
  );

  testWidgets('release failure clears consent and explains why', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    tester.view.physicalSize = const Size(800, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    try {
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
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets('clearing consent supersedes a real queued workspace notice', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    tester.view.physicalSize = const Size(800, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    try {
      const terms = 'Synthetic license body';
      await installOpenReview(tester, terms);

      final verifyButton = find.byKey(const ValueKey('verify-model-files'));
      await tester.ensureVisible(verifyButton);
      await tester.tap(verifyButton);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('confirm-model-integrity')));
      await tester.pumpAndSettle();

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
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets('model status is visible on a short viewport', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    tester.view.physicalSize = const Size(800, 250);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    try {
      await installOpenReview(tester, 'Synthetic license body', accept: false);
      final strings = AppLocalizationsEn();

      // Invoke the callbacks directly: at this viewport the controls are
      // outside the rendered area, but the status must still be brought into
      // view once the accepted review reports its result.
      tester.widget<OutlinedButton>(reviewButton()).onPressed!();
      await tester.pumpAndSettle();
      tester
          .widget<FilledButton>(
            find.byKey(const ValueKey('accept-model-terms')),
          )
          .onPressed!();
      await tester.pumpAndSettle();

      final status = find.text(strings.modelConsentSessionOnly);
      expect(status, findsOneWidget);
      final rect = tester.getRect(status);
      final viewport = tester.view.physicalSize / tester.view.devicePixelRatio;
      expect(rect.top, lessThan(viewport.height));
      expect(rect.bottom, greaterThan(0.0));
      expect(tester.takeException(), isNull);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets('a new review retires a stale status but keeps other notices', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    tester.view.physicalSize = const Size(800, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    try {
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
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets('cleared consent status does not survive a cancelled restart', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    tester.view.physicalSize = const Size(800, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    try {
      await installOpenReview(tester, 'Synthetic license body');
      final strings = AppLocalizationsEn();
      final cleared = find.text(strings.modelConsentCleared);

      final clearButton = find.byKey(const ValueKey('clear-model-consent'));
      await tester.ensureVisible(clearButton);
      await tester.tap(clearButton);
      await tester.pumpAndSettle();
      expect(cleared, findsOneWidget);

      selectReplies = false;
      final review = reviewButton();
      Scrollable.of(tester.element(review)).position.jumpTo(0);
      await tester.pumpAndSettle();
      await tester.tap(review);
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('model-session-active')), findsNothing);
      expect(cleared, findsNothing);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets(
    'a cancelled review during snackbar exit does not show stale consent',
    (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      tester.view.physicalSize = const Size(800, 1400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      try {
        await installOpenReview(
          tester,
          'Synthetic license body',
          accept: false,
        );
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

        expect(
          find.byKey(const ValueKey('model-session-active')),
          findsNothing,
        );
        expect(find.text(strings.modelConsentSessionOnly), findsNothing);
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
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

  testWidgets('review action shows provider notice before folder selection', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    try {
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
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets(
    'verify confirmation discloses provider activity before selection',
    (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      try {
        await installOpenReview(tester, 'Synthetic license body');
        methods.clear();
        await tapVisible(
          tester,
          find.byKey(const ValueKey('verify-model-files')),
        );
        // The existing integrity dialog discloses provider staging before select().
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
            'verifies the signed manifest and terms against this session',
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
        expect(methods, isEmpty);
        // Cancelling still avoids any folder selection.
        await tester.tap(find.byKey(const ValueKey('decline-model-integrity')));
        await tester.pumpAndSettle();
        expect(methods, isEmpty);
        expect(verifyRequests, isEmpty);
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    },
  );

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

  testAndroid('stored listing and offline review do not show provider notice', (
    tester,
  ) async {
    installFixture('Synthetic license');
    storedIdentity = fixtureIdentity();
    await openAndroid(tester);
    await acceptTerms(tester);
    methods.clear();
    await openStored(tester);
    // App-private stored-package listing adds no SAF notice: only the static
    // background notice beside the review action is present.
    expect(
      find.byKey(const ValueKey('model-folder-provider-notice')),
      findsOneWidget,
    );
    expect(
      find.text(AppLocalizationsEn().modelFolderProviderNotice),
      findsOneWidget,
    );
    await tester.tap(find.text(AppLocalizationsEn().reviewStoredModel));
    await tester.pumpAndSettle();
    // Offline stored review does not select a folder and adds no notice.
    expect(
      find.text(AppLocalizationsEn().modelFolderProviderNotice),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: find.byType(AlertDialog).first,
        matching: find.text(AppLocalizationsEn().modelFolderProviderNotice),
      ),
      findsNothing,
    );
    expect(methods, contains('listStored'));
    expect(methods, isNot(contains('selectDirectory')));
    await tester.tap(
      find.text(
        MaterialLocalizations.of(tester.element(find.byType(AlertDialog).first))
            .closeButtonLabel,
      ),
    );
    await tester.pumpAndSettle();
  });

  testAndroid('failed deletion preserves the stored copy for retry', (
    tester,
  ) async {
    installFixture('Synthetic license');
    storedIdentity = fixtureIdentity();
    await openAndroid(tester);
    await acceptTerms(tester);
    await verifyModelFiles(tester);
    expect(find.byKey(const ValueKey('model-binding-active')), findsOneWidget);
    // An active binding cannot be reserved for deletion.
    methods.clear();
    await confirmDelete(tester);
    expect(methods, ['listStored']);
    expect(find.text(AppLocalizationsEn().modelDeleteInUse), findsOneWidget);
    // Withdraw to an inactive binding, then fail the native deletion.
    final clear = find.byKey(const ValueKey('clear-model-consent'));
    await tapVisible(tester, clear);
    // Re-establish an inactive installed binding: a second accepted review
    // keeps the first binding installed but inactive.
    deleteSucceeds = false;
    methods.clear();
    await confirmDelete(tester);
    expect(deleteRequests, hasLength(1));
    expect(find.text(AppLocalizationsEn().modelDeleteFailure), findsOneWidget);
    // The failed delete aborted the reservation: the stored copy is still
    // listed and a retry is allowed.
    await openStored(tester);
    expect(find.text('test-model'), findsOneWidget);
    deleteSucceeds = true;
    await tester.tap(find.text(AppLocalizationsEn().deleteStoredModel));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('confirm-delete-stored-model')));
    await tester.pumpAndSettle();
    expect(find.text(AppLocalizationsEn().modelDeleteSuccess), findsOneWidget);
    await openStored(tester);
    expect(find.text(AppLocalizationsEn().modelStoredEmpty), findsOneWidget);
  });

  testAndroid('deletion error preserves the stored copy', (tester) async {
    installFixture('Synthetic license');
    storedIdentity = fixtureIdentity();
    await openAndroid(tester);
    await acceptTerms(tester);
    await verifyModelFiles(tester);
    final clear = find.byKey(const ValueKey('clear-model-consent'));
    await tapVisible(tester, clear);
    deleteThrows = true;
    await confirmDelete(tester);
    expect(find.text(AppLocalizationsEn().modelDeleteFailure), findsOneWidget);
    // The error aborted the reservation without forgetting state.
    await openStored(tester);
    expect(find.text('test-model'), findsOneWidget);
  });
}
