import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:kotoha/draft_store.dart' show DraftSnapshot;
import 'package:kotoha/editor_config.dart'
    show
        resourceAcceleratorMemoryBudgetBytes,
        resourceHostMemoryBudgetBytes,
        resourceIdleSeconds,
        resourceMaxQueuedJobs,
        resourceModelRetentionBudgetBytes;
import 'package:kotoha/l10n/app_localizations.dart';
import 'package:kotoha/model_package_android.dart';
import 'package:kotoha/workspace.dart' show TextWorkspaceDraft;
import 'package:kotoha/workspace_draft_store.dart';
import 'package:path_provider/path_provider.dart';

import '../test/support/pdf_fixtures.dart';
import 'support/plamo_stored_package.dart';

typedef _Direction = ({
  String sourceLanguage,
  String sourceText,
  String targetLanguage,
});

typedef _NativeLifetime = ({
  int modelsAcquired,
  int modelsReleased,
  int contextsAcquired,
  int contextsReleased,
});

const _resourceLifecycleChannel = MethodChannel(
  'org.kotoha/local_translation_runtime',
);
const _textImportChannel = MethodChannel('org.kotoha/text_import');

const _directions = <_Direction>[
  (sourceLanguage: 'en', sourceText: 'Hello, world.', targetLanguage: 'ja'),
  (sourceLanguage: 'ja', sourceText: 'こんにちは。', targetLanguage: 'en'),
];

const _keepStoredPackageForRetentionRun = bool.fromEnvironment(
  'KOTOHA_TEST_KEEP_PACKAGE',
);
const _expectResidentModel = bool.fromEnvironment(
  'KOTOHA_TEST_EXPECT_RESIDENT_MODEL',
);
String? _storedManifestDigest;
var _previousRouteCleanupConfirmed = true;

final class _RecordingWorkspaceDraftStore implements WorkspaceDraftStore {
  int saveCalls = 0;

  @override
  Future<DraftSnapshot?> load() async => null;

  @override
  Future<DraftSnapshot?> inspectPending() async => null;

  @override
  Future<String?> pendingRevision() async => null;

  @override
  Future<bool> pendingIsEmpty() async => false;

  @override
  Future<String> save(
    TextWorkspaceDraft draft, {
    required String? expectedRevision,
  }) async {
    saveCalls++;
    return 'revision-$saveCalls';
  }

  @override
  Future<String> resumePending({
    required String pendingRevision,
    required String? expectedRevision,
  }) => throw StateError('unexpected pending draft');

  @override
  Future<void> discardPending({
    required String pendingRevision,
    required String? expectedRevision,
  }) => throw StateError('unexpected pending draft');

  @override
  Future<void> preservePending({required String pendingRevision}) =>
      throw StateError('unexpected pending draft');
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'user-local PLaMo workspace follows the native retention budget',
    (tester) async {
      if (!Platform.isAndroid) fail('This evidence test requires Android.');
      if (!_previousRouteCleanupConfirmed) {
        fail('A previous route did not confirm cleanup; refusing model work.');
      }

      final storedIdentity = await uniqueStoredUserLocalPlamoIdentity();
      final draftStore = _RecordingWorkspaceDraftStore();
      _storedManifestDigest = storedIdentity.manifestDigest;
      try {
        await activateStoredPlamo(
          tester,
          storedIdentity,
          draftStore: draftStore,
        );
        final retainModel = _expectResidentModel;
        for (var index = 0; index < _directions.length; index++) {
          await _translateDirection(
            tester,
            _directions[index],
            expectResidentModelBefore: retainModel && index != 0,
            expectResidentModelAfter: retainModel,
          );
        }
        await _translateImportedPdf(tester, retainModel: retainModel);
        if (retainModel) {
          await expectLater(
            AndroidPackageReader.deleteStored(storedIdentity.manifestDigest),
            throwsA(
              isA<PlatformException>().having(
                (error) => error.code,
                'code',
                'busy',
              ),
            ),
          );
          final beforeBackground = await _readNativeLifetime();
          final afterBackground = await _driveAndroidBackgroundLifecycle(
            tester,
            beforeBackground,
          );
          await _translateDirection(
            tester,
            _directions.first,
            expectResidentModelAfter: true,
            recordMetrics: false,
          );

          await tester.pump(Duration(seconds: resourceIdleSeconds + 1));
          final afterIdleRelease = await _waitForNativeLifetime(
            tester,
            (lifetime) =>
                lifetime.modelsAcquired == afterBackground.modelsAcquired + 1 &&
                lifetime.modelsReleased == afterBackground.modelsReleased + 1 &&
                lifetime.contextsAcquired ==
                    afterBackground.contextsAcquired + 1 &&
                lifetime.contextsReleased ==
                    afterBackground.contextsReleased + 1,
            failureMessage:
                'The configured idle timer did not release the model.',
          );
          await _translateDirection(
            tester,
            _directions.first,
            expectResidentModelAfter: true,
            recordMetrics: false,
          );
          final afterIdleReacquisition = await _waitForNativeLifetime(
            tester,
            (lifetime) =>
                lifetime.modelsAcquired ==
                    afterIdleRelease.modelsAcquired + 1 &&
                lifetime.modelsReleased == afterIdleRelease.modelsReleased &&
                lifetime.contextsAcquired ==
                    afterIdleRelease.contextsAcquired + 1 &&
                lifetime.contextsReleased ==
                    afterIdleRelease.contextsReleased + 1,
            failureMessage:
                'The next job did not reacquire after idle release.',
          );
          tester.binding.handleMemoryPressure();
          final afterMemoryPressureRelease = await _waitForNativeLifetime(
            tester,
            (lifetime) =>
                lifetime.modelsAcquired ==
                    afterIdleReacquisition.modelsAcquired &&
                lifetime.modelsReleased ==
                    afterIdleReacquisition.modelsReleased + 1 &&
                lifetime.contextsAcquired ==
                    afterIdleReacquisition.contextsAcquired &&
                lifetime.contextsReleased ==
                    afterIdleReacquisition.contextsReleased,
            failureMessage:
                'The memory-pressure callback did not release the model.',
          );
          await _translateDirection(
            tester,
            _directions.first,
            expectResidentModelAfter: true,
            recordMetrics: false,
          );
          await _waitForNativeLifetime(
            tester,
            (lifetime) =>
                lifetime.modelsAcquired ==
                    afterMemoryPressureRelease.modelsAcquired + 1 &&
                lifetime.modelsReleased ==
                    afterMemoryPressureRelease.modelsReleased &&
                lifetime.contextsAcquired ==
                    afterMemoryPressureRelease.contextsAcquired + 1 &&
                lifetime.contextsReleased ==
                    afterMemoryPressureRelease.contextsReleased + 1,
            failureMessage:
                'The next job did not reacquire after memory-pressure release.',
          );
        }
        expect(
          draftStore.saveCalls,
          0,
          reason:
              'Translation output stays unsaved until the user chooses Save.',
        );
      } finally {
        _previousRouteCleanupConfirmed = await _cancelActiveTranslationIfNeeded(
          tester,
        );
        await tester.pumpWidget(const SizedBox.shrink());
        try {
          await _resourceLifecycleChannel.invokeMethod<void>(
            'releaseResidentModel',
          );
          final lifetime = await _readNativeLifetime();
          _previousRouteCleanupConfirmed =
              _previousRouteCleanupConfirmed &&
              lifetime.modelsAcquired == lifetime.modelsReleased &&
              lifetime.contextsAcquired == lifetime.contextsReleased;
        } on Exception {
          _previousRouteCleanupConfirmed = false;
        }
        if (!_previousRouteCleanupConfirmed) {
          fail('The workspace did not confirm translation cleanup.');
        }
      }
    },
    timeout: const Timeout(Duration(minutes: 25)),
  );

  testWidgets(
    'removes the temporary user-local PLaMo package after route checks',
    (tester) async {
      if (_keepStoredPackageForRetentionRun) return;
      final manifestDigest = _storedManifestDigest;
      if (manifestDigest == null) return;
      if (!_previousRouteCleanupConfirmed) {
        fail('The package remains because route cleanup was not confirmed.');
      }
      if (!await AndroidPackageReader.deleteStored(manifestDigest)) {
        fail('The temporary local test package was not removed.');
      }
    },
  );
}

Future<void> _translateImportedPdf(
  WidgetTester tester, {
  required bool retainModel,
}) async {
  final pdfBytes = pdfWithContents([
    'BT /F1 18 Tf 72 720 Td (Hello world.) Tj ET',
    'BT /F1 18 Tf 72 720 Td (How are you?) Tj ET',
  ]);
  var importCalls = 0;
  final messenger = tester.binding.defaultBinaryMessenger;
  messenger.setMockMethodCallHandler(_textImportChannel, (call) async {
    if (call.method == 'takeSharedText') return null;
    if (call.method == 'audioTextEnabled') return false;
    if (call.method != 'open') {
      fail('Unexpected text-import method ${call.method}.');
    }
    importCalls++;
    return {'name': 'sample.pdf', 'bytes': pdfBytes};
  });

  try {
    final sourceTextFinder = find.byKey(const ValueKey<String>('source-text'));
    await tester.enterText(sourceTextFinder, '');
    final importButton = find.byKey(const ValueKey<String>('import-source'));
    await tester.ensureVisible(importButton);
    await tester.tap(importButton);
    final usePdfOrder = find.byKey(
      const ValueKey<String>('pdf-reading-order-use'),
    );
    for (var attempt = 0; attempt < 100; attempt++) {
      await tester.pump(const Duration(milliseconds: 50));
      if (usePdfOrder.evaluate().isNotEmpty ||
          tester
              .widget<TextField>(sourceTextFinder)
              .controller!
              .text
              .isNotEmpty) {
        break;
      }
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
    }
    if (usePdfOrder.evaluate().isNotEmpty) {
      await tester.tap(usePdfOrder);
      await tester.pumpAndSettle();
    }
    final importedText = tester
        .widget<TextField>(sourceTextFinder)
        .controller!
        .text;
    if (importCalls != 1 ||
        !importedText.contains('# Page 1') ||
        !importedText.contains('# Page 2') ||
        !importedText.contains('Hello world.') ||
        !importedText.contains('How are you?')) {
      fail('The generated text-layer PDF did not import in page order.');
    }

    await _translateDirection(
      tester,
      (sourceLanguage: 'en', sourceText: '', targetLanguage: 'ja'),
      expectResidentModelBefore: retainModel,
      expectResidentModelAfter: retainModel,
      recordMetrics: false,
      preserveSourceText: true,
    );
    final translatedText = tester
        .widget<TextField>(
          find.byKey(const ValueKey<String>('translation-text-0')),
        )
        .controller!
        .text;
    if (!translatedText.contains('# Page 1') ||
        !translatedText.contains('# Page 2')) {
      fail('PLaMo output did not retain both PDF page labels.');
    }
  } finally {
    messenger.setMockMethodCallHandler(_textImportChannel, null);
  }
}

Future<void> _translateDirection(
  WidgetTester tester,
  _Direction direction, {
  bool expectResidentModelBefore = false,
  bool expectResidentModelAfter = false,
  bool recordMetrics = true,
  bool preserveSourceText = false,
}) async {
  final sourceLanguageFinder = find.byKey(
    const ValueKey<String>('source-language'),
  );
  final sourceTextFinder = find.byKey(const ValueKey<String>('source-text'));
  final targetLanguageFinder = find.byKey(
    const ValueKey<String>('target-language-0'),
  );
  final outputFinder = find.byKey(const ValueKey<String>('translation-text-0'));
  final lifetimeBefore = await _readNativeLifetime();
  final expectedLiveModels = expectResidentModelBefore ? 1 : 0;
  if (lifetimeBefore.modelsAcquired - lifetimeBefore.modelsReleased !=
          expectedLiveModels ||
      lifetimeBefore.contextsAcquired != lifetimeBefore.contextsReleased) {
    fail('Unexpected native model or context lifetime before translation.');
  }
  await tester.enterText(sourceLanguageFinder, direction.sourceLanguage);
  if (preserveSourceText) {
    if (tester.widget<TextField>(sourceTextFinder).controller!.text.isEmpty) {
      fail('The imported source text was lost before translation.');
    }
  } else {
    await tester.enterText(sourceTextFinder, direction.sourceText);
  }
  await tester.enterText(targetLanguageFinder, direction.targetLanguage);
  await tester.enterText(outputFinder, '');
  await tester.pumpAndSettle();

  await tester.ensureVisible(outputFinder);
  final outputController = tester.widget<TextField>(outputFinder).controller!;
  if (outputController.text.isNotEmpty) {
    fail('The translation field did not clear before dispatch.');
  }
  final latency = Stopwatch();
  final outputReady = Completer<String>();
  void observeOutput() {
    final value = outputController.text;
    if (!outputReady.isCompleted && value.trim().isNotEmpty) {
      latency.stop();
      outputReady.complete(value);
    }
  }

  final currentBefore = ProcessInfo.currentRss;
  final peakBefore = ProcessInfo.maxRss;
  var activeAfterTap = 'unknown';
  Future<Never> failMissingOutput(Finder translateButton) async {
    _NativeLifetime? lifetime;
    try {
      lifetime = await _readNativeLifetime();
    } on Exception {
      // The stage remains useful when the opt-in native counter channel is
      // unavailable; unknown values are not inferred as zero.
    }
    String count(int? value) => value?.toString() ?? 'unknown';
    int? delta(int? after, int before) =>
        after == null || after < before ? null : after - before;
    final active = _safeTranslationActive(tester, translateButton);
    final confirmationDialog = _safeConfirmationDialog(tester);
    final buttonEnabled = _safeTranslateButtonEnabled(tester, translateButton);
    final notice = _safeTranslationFailureNotice(tester, translateButton);
    final lifecycle = WidgetsBinding.instance.lifecycleState?.name ?? 'unknown';
    // This bounded marker is parsed by android_gradle; no text or raw output.
    // ignore: avoid_print
    print(
      'KOTOHA_ROUTE_OUTPUT_MISSING '
      '${direction.sourceLanguage}-${direction.targetLanguage} '
      '${count(lifetime?.modelsAcquired)} '
      '${count(lifetime?.modelsReleased)} '
      '${count(lifetime?.contextsAcquired)} '
      '${count(lifetime?.contextsReleased)} '
      '${count(delta(lifetime?.modelsAcquired, lifetimeBefore.modelsAcquired))} '
      '${count(delta(lifetime?.modelsReleased, lifetimeBefore.modelsReleased))} '
      '${count(delta(lifetime?.contextsAcquired, lifetimeBefore.contextsAcquired))} '
      '${count(delta(lifetime?.contextsReleased, lifetimeBefore.contextsReleased))} '
      '$activeAfterTap $active $confirmationDialog $buttonEnabled $notice '
      '$lifecycle',
    );
    fail('Workspace translation did not complete.');
  }

  try {
    final translateButton = find.byKey(
      const ValueKey<String>('translate-on-device-0'),
    );
    // The test binding's visibility flag is only the text-input stub state;
    // the single UI tap and ensuing workspace state establish delivery.
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pumpAndSettle();
    await tester.ensureVisible(translateButton);
    if (translateButton.hitTestable().evaluate().length != 1) {
      fail('The single translation tap has no unobscured hit-test target.');
    }
    if (tester.widget<IconButton>(translateButton).onPressed == null) {
      fail('The authorized workspace translate action is unavailable.');
    }
    outputController.addListener(observeOutput);
    latency.start();
    await tester.tap(translateButton);
    await tester.pump();
    activeAfterTap = _safeTranslationActive(tester, translateButton);
    // The workspace marks a submitted job active before async admission. Let
    // that local observation settle, then catch a silent pre-native return
    // instead of spending the long inference-output timeout.
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(seconds: 1)),
    );
    await tester.pumpAndSettle();
    if (!outputReady.isCompleted &&
        outputController.text.trim().isEmpty &&
        _safeTranslationActive(tester, translateButton) != 'active') {
      await failMissingOutput(translateButton);
    }
    var output = await tester.runAsync(
      () => outputReady.future.timeout(const Duration(minutes: 10)),
    );
    if (output == null && outputReady.isCompleted) {
      await tester.pump();
      final currentOutput = outputController.text;
      if (currentOutput.trim().isNotEmpty) output = currentOutput;
    }
    if (output == null) await failMissingOutput(translateButton);
    final targetPattern = direction.targetLanguage == 'ja'
        ? RegExp(r'[\u3040-\u30ff\u3400-\u9fff]')
        : RegExp(r'[A-Za-z]{2}');
    if (!targetPattern.hasMatch(output)) {
      fail('The workspace returned no ${direction.targetLanguage} text.');
    }
    final lifetimeAfter = await _readNativeLifetime();
    final expectedModelAcquisitions = expectResidentModelBefore ? 0 : 1;
    final expectedModelReleases = expectResidentModelAfter ? 0 : 1;
    int? counterDelta(int after, int before) =>
        after < before ? null : after - before;
    String safeCounter(int? value) =>
        value == null || value < 0 || value > 1000000000
        ? 'unknown'
        : value.toString();
    final modelAcquisitionDelta = counterDelta(
      lifetimeAfter.modelsAcquired,
      lifetimeBefore.modelsAcquired,
    );
    final modelReleaseDelta = counterDelta(
      lifetimeAfter.modelsReleased,
      lifetimeBefore.modelsReleased,
    );
    final contextAcquisitionDelta = counterDelta(
      lifetimeAfter.contextsAcquired,
      lifetimeBefore.contextsAcquired,
    );
    final contextReleaseDelta = counterDelta(
      lifetimeAfter.contextsReleased,
      lifetimeBefore.contextsReleased,
    );
    final modelsLiveAfter =
        lifetimeAfter.modelsAcquired >= lifetimeAfter.modelsReleased
        ? lifetimeAfter.modelsAcquired - lifetimeAfter.modelsReleased
        : null;
    if (modelAcquisitionDelta != expectedModelAcquisitions ||
        modelReleaseDelta != expectedModelReleases ||
        contextAcquisitionDelta != 1 ||
        contextReleaseDelta != 1 ||
        modelsLiveAfter != (expectResidentModelAfter ? 1 : 0)) {
      // Keep only fixed direction and bounded native counters. No generated
      // text, paths, pointers, or raw logs enter the failure artifact.
      // ignore: avoid_print
      print(
        'KOTOHA_ROUTE_LIFETIME_MISMATCH '
        '${direction.sourceLanguage}-${direction.targetLanguage} '
        '$expectedModelAcquisitions $expectedModelReleases 1 1 '
        '${safeCounter(modelAcquisitionDelta)} '
        '${safeCounter(modelReleaseDelta)} '
        '${safeCounter(contextAcquisitionDelta)} '
        '${safeCounter(contextReleaseDelta)} '
        '${safeCounter(modelsLiveAfter)}',
      );
      fail('The translation violated its model/context retention policy.');
    }

    await tester.pump();
    await tester.ensureVisible(outputFinder);
    // The app applies output only after the native operation has confirmed
    // teardown. RSS is process-wide, not a model-only measurement; do not
    // require it to fall when the model resources are released.
    final currentAfter = ProcessInfo.currentRss;
    final peakAfter = ProcessInfo.maxRss;
    if (currentBefore <= 0 ||
        currentAfter <= 0 ||
        peakBefore <= 0 ||
        peakAfter < peakBefore) {
      fail('Android process RSS unavailable or inconsistent.');
    }
    if (!recordMetrics) return;
    final support = await getApplicationSupportDirectory();
    await File(
      '${support.path}/plamo-workspace-metrics-$resourceModelRetentionBudgetBytes',
    ).writeAsString(
      '${direction.sourceLanguage},${direction.targetLanguage},'
      '$currentBefore,$peakBefore,$currentAfter,$peakAfter,'
      '$resourceHostMemoryBudgetBytes,$resourceModelRetentionBudgetBytes,'
      '$resourceAcceleratorMemoryBudgetBytes,$resourceMaxQueuedJobs,'
      '$resourceIdleSeconds,'
      '${latency.elapsedMilliseconds},'
      '${lifetimeAfter.modelsAcquired - lifetimeBefore.modelsAcquired},'
      '${lifetimeAfter.modelsReleased - lifetimeBefore.modelsReleased},'
      '${lifetimeAfter.contextsAcquired - lifetimeBefore.contextsAcquired},'
      '${lifetimeAfter.contextsReleased - lifetimeBefore.contextsReleased},'
      '${lifetimeAfter.modelsAcquired - lifetimeAfter.modelsReleased},'
      '${lifetimeAfter.contextsAcquired - lifetimeAfter.contextsReleased}\n',
      mode: direction == _directions.first ? FileMode.write : FileMode.append,
    );
  } finally {
    outputController.removeListener(observeOutput);
  }
}

String _safeTranslationActive(WidgetTester tester, Finder action) {
  if (action.evaluate().isEmpty) return 'unknown';
  final icon = tester.widget<IconButton>(action).icon;
  return icon is Icon && icon.icon == Icons.stop ? 'active' : 'inactive';
}

String _safeConfirmationDialog(WidgetTester tester) =>
    find.byType(AlertDialog).evaluate().isEmpty ? 'absent' : 'present';

String _safeTranslateButtonEnabled(WidgetTester tester, Finder action) {
  if (action.evaluate().isEmpty) return 'unknown';
  return tester.widget<IconButton>(action).onPressed == null
      ? 'disabled'
      : 'enabled';
}

String _safeTranslationFailureNotice(WidgetTester tester, Finder action) {
  if (action.evaluate().isEmpty) return 'unknown';
  final context = tester.element(action);
  final strings = AppLocalizations.of(context)!;
  final snackBar = find.byType(SnackBar);
  if (snackBar.evaluate().isEmpty) return 'none';
  final knownNotices = <String, String>{
    strings.translateResourcesExhausted: 'resource_exhausted',
    strings.translateOnDeviceUnavailable: 'translation_unavailable',
    strings.translateOnDeviceFailed: 'translation_failed',
    strings.translateOutputIncomplete: 'output_incomplete',
    strings.translateInterrupted: 'interrupted',
    strings.modelReleaseFailed: 'release_failed',
  };
  for (final entry in knownNotices.entries) {
    if (find
        .descendant(of: snackBar, matching: find.text(entry.key))
        .evaluate()
        .isNotEmpty) {
      return entry.value;
    }
  }
  return 'other';
}

final class _BackgroundLifecycleObserver with WidgetsBindingObserver {
  final Completer<void> _paused = Completer<void>();
  final Completer<void> _resumed = Completer<void>();

  Future<void> waitForPaused() =>
      _paused.future.timeout(const Duration(seconds: 60));

  Future<void> waitForResumed() =>
      _resumed.future.timeout(const Duration(seconds: 60));

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused && !_paused.isCompleted) {
      _paused.complete();
    } else if (state == AppLifecycleState.resumed && !_resumed.isCompleted) {
      _resumed.complete();
    }
  }
}

Future<_NativeLifetime> _driveAndroidBackgroundLifecycle(
  WidgetTester tester,
  _NativeLifetime beforeBackground,
) async {
  if (WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed) {
    fail('The Android lifecycle test must start in the resumed state.');
  }

  final support = await getApplicationSupportDirectory();
  const prefix = 'plamo-workspace-lifecycle';
  final ready = File('${support.path}/$prefix-ready');
  final released = File('${support.path}/$prefix-released');
  final resumed = File('${support.path}/$prefix-resumed');
  final resumedAcknowledged = File('${support.path}/$prefix-resumed-ack');
  final markers = [ready, released, resumed, resumedAcknowledged];
  for (final marker in markers) {
    if (await marker.exists()) await marker.delete();
  }

  // The CI driver waits for these sentinels before sending HOME and later
  // foregrounding MainActivity; the lifecycle callbacks must come from it.
  final observer = _BackgroundLifecycleObserver();
  WidgetsBinding.instance.addObserver(observer);
  try {
    await ready.writeAsString('ready', flush: true);
    final paused = await tester.runAsync(() async {
      await observer.waitForPaused();
      return true;
    });
    if (paused != true) fail('The Android background event was not observed.');
    final afterBackground = await _waitForNativeLifetime(
      tester,
      (lifetime) =>
          lifetime.modelsAcquired == beforeBackground.modelsAcquired &&
          lifetime.modelsReleased == beforeBackground.modelsReleased + 1 &&
          lifetime.contextsAcquired == beforeBackground.contextsAcquired &&
          lifetime.contextsReleased == beforeBackground.contextsReleased,
      failureMessage:
          'The Android background transition did not release the model.',
    );
    await released.writeAsString('released', flush: true);
    final foreground = await tester.runAsync(() async {
      await observer.waitForResumed();
      return true;
    });
    if (foreground != true) {
      fail('The Android foreground event was not observed.');
    }
    await resumed.writeAsString('resumed', flush: true);
    final driverAcknowledged = await tester.runAsync(() async {
      final deadline = DateTime.now().add(const Duration(seconds: 60));
      while (!await resumedAcknowledged.exists() &&
          DateTime.now().isBefore(deadline)) {
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
      return resumedAcknowledged.exists();
    });
    if (driverAcknowledged != true) {
      fail('The CI driver did not acknowledge the Android resume marker.');
    }
    return afterBackground;
  } finally {
    WidgetsBinding.instance.removeObserver(observer);
    for (final marker in markers) {
      if (await marker.exists()) await marker.delete();
    }
  }
}

Future<_NativeLifetime> _waitForNativeLifetime(
  WidgetTester tester,
  bool Function(_NativeLifetime lifetime) matches, {
  required String failureMessage,
}) async {
  final observed = await tester.runAsync(() async {
    var lifetime = await _readNativeLifetime();
    final deadline = DateTime.now().add(const Duration(seconds: 30));
    while (!matches(lifetime) && DateTime.now().isBefore(deadline)) {
      await Future<void>.delayed(const Duration(milliseconds: 100));
      lifetime = await _readNativeLifetime();
    }
    return lifetime;
  });
  if (observed == null || !matches(observed)) fail(failureMessage);
  return observed;
}

Future<_NativeLifetime> _readNativeLifetime() async {
  final raw = await _resourceLifecycleChannel.invokeMethod<Object?>(
    'resourceLifecycleSnapshot',
  );
  if (raw is! Map) {
    throw StateError('Native lifecycle snapshot is unavailable.');
  }
  final values = Map<Object?, Object?>.from(raw);
  int count(String key) {
    final value = values[key];
    if (value is! int || value < 0) {
      throw StateError('Native lifecycle snapshot has an invalid $key count.');
    }
    return value;
  }

  return (
    modelsAcquired: count('modelsAcquired'),
    modelsReleased: count('modelsReleased'),
    contextsAcquired: count('contextsAcquired'),
    contextsReleased: count('contextsReleased'),
  );
}

Future<bool> _cancelActiveTranslationIfNeeded(WidgetTester tester) async {
  final translateButton = find.byKey(
    const ValueKey<String>('translate-on-device-0'),
  );
  if (translateButton.evaluate().isEmpty) return true;

  bool isTranslating() {
    final icon = tester.widget<IconButton>(translateButton).icon;
    return icon is Icon && icon.icon == Icons.stop;
  }

  if (!isTranslating()) return true;
  await tester.tap(translateButton);
  await tester.pump();
  for (var second = 0; second < 600; second++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(seconds: 1)),
    );
    await tester.pump();
    if (translateButton.evaluate().isEmpty || !isTranslating()) return true;
  }
  return false;
}
