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
        resourceMaxQueuedJobs;
import 'package:kotoha/model_package_android.dart';
import 'package:kotoha/workspace.dart' show TextWorkspaceDraft;
import 'package:kotoha/workspace_draft_store.dart';
import 'package:path_provider/path_provider.dart';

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

const _directions = <_Direction>[
  (sourceLanguage: 'en', sourceText: 'Hello, world.', targetLanguage: 'ja'),
  (sourceLanguage: 'ja', sourceText: 'こんにちは。', targetLanguage: 'en'),
];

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
    'user-local PLaMo workspace releases and reloads across directions',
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
        for (final direction in _directions) {
          await _translateDirection(tester, direction);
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

Future<void> _translateDirection(
  WidgetTester tester,
  _Direction direction,
) async {
  final sourceLanguageFinder = find.byKey(
    const ValueKey<String>('source-language'),
  );
  final sourceTextFinder = find.byKey(const ValueKey<String>('source-text'));
  final targetLanguageFinder = find.byKey(
    const ValueKey<String>('target-language-0'),
  );
  final outputFinder = find.byKey(const ValueKey<String>('translation-text-0'));
  final lifetimeBefore = await _readNativeLifetime();
  if (lifetimeBefore.modelsAcquired != lifetimeBefore.modelsReleased ||
      lifetimeBefore.contextsAcquired != lifetimeBefore.contextsReleased) {
    fail(
      'A previous native model or context remained live before translation.',
    );
  }
  await tester.enterText(sourceLanguageFinder, direction.sourceLanguage);
  await tester.enterText(sourceTextFinder, direction.sourceText);
  await tester.enterText(targetLanguageFinder, direction.targetLanguage);
  await tester.enterText(outputFinder, '');
  await tester.pumpAndSettle();

  await tester.ensureVisible(outputFinder);
  final outputController = tester.widget<TextField>(outputFinder).controller!;
  final latency = Stopwatch();
  final outputReady = Completer<String>();
  void observeOutput() {
    final value = outputController.text;
    if (!outputReady.isCompleted && value.trim().isNotEmpty) {
      latency.stop();
      outputReady.complete(value);
    }
  }

  outputController.addListener(observeOutput);
  final currentBefore = ProcessInfo.currentRss;
  final peakBefore = ProcessInfo.maxRss;
  try {
    final translateButton = find.byKey(
      const ValueKey<String>('translate-on-device-0'),
    );
    await tester.ensureVisible(translateButton);
    if (tester.widget<IconButton>(translateButton).onPressed == null) {
      fail('The authorized workspace translate action is unavailable.');
    }
    latency.start();
    await tester.tap(translateButton);
    await tester.pump();
    final output = await tester.runAsync(
      () => outputReady.future.timeout(const Duration(minutes: 10)),
    );
    if (output == null) fail('Workspace translation did not complete.');
    final targetPattern = direction.targetLanguage == 'ja'
        ? RegExp(r'[\u3040-\u30ff\u3400-\u9fff]')
        : RegExp(r'[A-Za-z]{2}');
    if (!targetPattern.hasMatch(output)) {
      fail('The workspace returned no ${direction.targetLanguage} text.');
    }
    final lifetimeAfter = await _readNativeLifetime();
    if (lifetimeAfter.modelsAcquired != lifetimeBefore.modelsAcquired + 1 ||
        lifetimeAfter.modelsReleased != lifetimeBefore.modelsReleased + 1 ||
        lifetimeAfter.contextsAcquired != lifetimeBefore.contextsAcquired + 1 ||
        lifetimeAfter.contextsReleased != lifetimeBefore.contextsReleased + 1) {
      fail(
        'The translation did not acquire and release one model/context pair.',
      );
    }

    await tester.pump();
    await tester.ensureVisible(outputFinder);
    // The app applies output only after the native operation has confirmed
    // teardown. RSS is process-wide, not a model-only measurement; do not
    // require it to fall when the model resources are released.
    final currentAfter = ProcessInfo.currentRss;
    final peakAfter = ProcessInfo.maxRss;
    await tester.enterText(outputFinder, 'edited translation');
    await tester.pump();
    if (outputController.text != 'edited translation') {
      fail('The workspace translation result was not editable.');
    }
    if (currentBefore <= 0 ||
        currentAfter <= 0 ||
        peakBefore <= 0 ||
        peakAfter < peakBefore) {
      fail('Android process RSS unavailable or inconsistent.');
    }
    final support = await getApplicationSupportDirectory();
    await File('${support.path}/plamo-workspace-metrics').writeAsString(
      '${direction.sourceLanguage},${direction.targetLanguage},'
      '$currentBefore,$peakBefore,$currentAfter,$peakAfter,'
      '$resourceHostMemoryBudgetBytes,$resourceAcceleratorMemoryBudgetBytes,'
      '$resourceMaxQueuedJobs,$resourceIdleSeconds,'
      '${latency.elapsedMilliseconds},'
      '${lifetimeAfter.modelsAcquired - lifetimeBefore.modelsAcquired},'
      '${lifetimeAfter.modelsReleased - lifetimeBefore.modelsReleased},'
      '${lifetimeAfter.contextsAcquired - lifetimeBefore.contextsAcquired},'
      '${lifetimeAfter.contextsReleased - lifetimeBefore.contextsReleased},'
      '${lifetimeAfter.modelsAcquired - lifetimeAfter.modelsReleased},'
      '${lifetimeAfter.contextsAcquired - lifetimeAfter.contextsReleased}\n',
      mode: FileMode.append,
    );
  } finally {
    outputController.removeListener(observeOutput);
  }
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
