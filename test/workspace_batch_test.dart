import 'dart:async';
import 'dart:convert';
import 'dart:ui' show AppExitResponse;

import 'package:file_selector_platform_interface/file_selector_platform_interface.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kotoha/draft_store.dart';
import 'package:kotoha/l10n/app_localizations.dart';
import 'package:kotoha/l10n/app_localizations_en.dart';
import 'package:kotoha/local_translation.dart';
import 'package:kotoha/main.dart';
import 'package:kotoha/workspace.dart';
import 'package:kotoha/workspace_draft_store.dart';
import 'package:kotoha/src/translation_prompting.dart';

import 'support/synthetic_model_package.dart';

class _Selector extends FileSelectorPlatform {
  final List<XFile?> documents = [];
  int _next = 0;
  FileSaveLocation? saveLocation;
  SaveDialogOptions? saveOptions;
  List<XTypeGroup>? saveTypes;
  int saveCalls = 0;

  @override
  Future<XFile?> openFile({
    List<XTypeGroup>? acceptedTypeGroups,
    String? initialDirectory,
    String? confirmButtonText,
  }) async {
    if (_next >= documents.length) return null;
    return documents[_next++];
  }

  @override
  Future<FileSaveLocation?> getSaveLocation({
    List<XTypeGroup>? acceptedTypeGroups,
    String? initialDirectory,
    SaveDialogOptions options = const SaveDialogOptions(),
  }) async {
    saveCalls++;
    saveTypes = acceptedTypeGroups;
    saveOptions = options;
    return saveLocation;
  }
}

class _File extends XFile {
  _File(this._name, this._bytes) : super('/not-stored/$_name');

  final String _name;
  final List<int> _bytes;

  @override
  String get name => _name;

  @override
  Future<int> length() async => _bytes.length;

  @override
  Future<Uint8List> readAsBytes() async => Uint8List.fromList(_bytes);

  @override
  Stream<Uint8List> openRead([int? start, int? end]) async* {
    yield Uint8List.fromList(_bytes);
  }
}

class _Writer {
  final writes = <(String, String, bool)>[];

  Future<void> write(String path, String text, bool replaceExisting) async {
    writes.add((path, text, replaceExisting));
  }
}

final class _MemoryWorkspaceDraftStore implements WorkspaceDraftStore {
  _MemoryWorkspaceDraftStore(this._draft);

  TextWorkspaceDraft _draft;
  String _revision = 'saved-1';
  TextWorkspaceDraft? lastSaved;
  int saveCalls = 0;

  @override
  Future<DraftSnapshot?> load() async => (draft: _draft, revision: _revision);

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
    if (expectedRevision != _revision) {
      throw StateError('Unexpected draft revision.');
    }
    saveCalls++;
    _draft = draft;
    lastSaved = draft;
    _revision = 'saved-${saveCalls + 1}';
    return _revision;
  }

  @override
  Future<String> resumePending({
    required String pendingRevision,
    required String? expectedRevision,
  }) async => throw StateError('No pending draft.');

  @override
  Future<void> discardPending({
    required String pendingRevision,
    required String? expectedRevision,
  }) async => throw StateError('No pending draft.');

  @override
  Future<void> preservePending({required String pendingRevision}) async =>
      throw StateError('No pending draft.');
}

final class _Call {
  _Call(this.sourceTexts, this.segments);
  final List<String> sourceTexts;
  final List<Map<Object?, Object?>> segments;
  final completer = Completer<List<Object?>>();
}

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  const runtimeChannel = MethodChannel('org.kotoha/local_translation_runtime');

  Map<String, Object?> normalResourceObservation() => const {
    'systemLowMemory': false,
    'powerSaveMode': false,
    'thermalStatus': 'nominal',
  };
  const modelPackageChannel = MethodChannel('org.kotoha/model_package');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  late FileSelectorPlatform originalSelector;
  late _Selector selector;
  late List<_Call> calls;
  late int cancelCalls;

  setUp(() {
    originalSelector = FileSelectorPlatform.instance;
    selector = _Selector();
    FileSelectorPlatform.instance = selector;
    calls = [];
    cancelCalls = 0;
    binding.platformDispatcher.localesTestValue = const [Locale('en')];
    messenger.setMockMethodCallHandler(modelPackageChannel, (call) async {
      return switch (call.method) {
        'listStored' => {'items': <Object?>[], 'hasMore': false},
        _ => null,
      };
    });
    messenger.setMockMethodCallHandler(runtimeChannel, (call) async {
      if (call.method == 'releaseResidentModel') return null;
      if (call.method == 'resourceObservation') {
        return normalResourceObservation();
      }
      if (call.method == 'cancel') {
        cancelCalls++;
        return true;
      }
      final segments = (call.arguments['segments'] as List)
          .cast<Map<Object?, Object?>>();
      final record = _Call([
        for (final segment in segments) segment['sourceText'] as String,
      ], segments);
      calls.add(record);
      return record.completer.future;
    });
  });

  tearDown(() {
    messenger.setMockMethodCallHandler(runtimeChannel, null);
    messenger.setMockMethodCallHandler(modelPackageChannel, null);
    FileSelectorPlatform.instance = originalSelector;
    binding.platformDispatcher.clearLocalesTestValue();
  });

  Future<({ModelSession session, _Writer writer})> pumpBatch(
    WidgetTester tester, {
    bool deployTranslationRoute = true,
    WorkspaceDraftStore? draftStore,
  }) async {
    tester.view.physicalSize = const Size(1200, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final authorization = await acceptSyntheticModel();
    final session = ModelSession()
      ..authorization = authorization
      ..registry.install(authorization)
      ..registry.activate(authorization.manifestDigest);
    session.grantRuntimeTranslationUse(DateTime.utc(2026, 1, 1));
    final writer = _Writer();
    final PromptPolicy promptPolicy = deployTranslationRoute
        ? {
            (
              authorization.provenance,
              authorization.manifestDigest,
              'de',
              'ar',
            ): const PlamoPrompting(),
          }
        : const {};
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        locale: const Locale('en'),
        home: TextWorkspacePage(
          onLocaleChanged: (_) {},
          trustedModelManifestKeysJson: '',
          modelSession: session,
          draftStore: draftStore,
          exportText: writer.write,
          promptPolicy: promptPolicy,
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('source-language')), 'de');
    await tester.enterText(
      find.byKey(const ValueKey('target-language-0')),
      'ar',
    );
    await tester.pumpAndSettle();
    return (session: session, writer: writer);
  }

  testWidgets(
    'batch controls stay hidden without a deployed local translation route',
    (tester) async {
      await pumpBatch(tester, deployTranslationRoute: false);

      expect(find.byKey(const ValueKey('add-batch-document')), findsNothing);
      expect(find.byKey(const ValueKey('batch-progress')), findsNothing);
    },
    variant: const TargetPlatformVariant({TargetPlatform.windows}),
  );

  Future<void> waitFor(
    WidgetTester tester,
    bool Function() condition, {
    String? reason,
  }) async {
    for (var i = 0; i < 100; i++) {
      if (condition()) return;
      await tester.pump(const Duration(milliseconds: 10));
    }
    expect(condition(), isTrue, reason: reason);
  }

  Future<void> tapKey(WidgetTester tester, String key) async {
    var target = find.byKey(ValueKey(key));
    if (target.evaluate().isEmpty) {
      await tester.scrollUntilVisible(
        target,
        250,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      target = find.byKey(ValueKey(key));
    }
    await tester.ensureVisible(target);
    await tester.pump();
    await tester.tap(target);
    await tester.pump();
  }

  Future<void> addDocument(WidgetTester tester, String text) async {
    selector.documents.add(_File('document.txt', utf8.encode(text)));
    await tapKey(tester, 'add-batch-document');
    await tester.pumpAndSettle();
  }

  void completeCall(_Call call, List<String> outputs) {
    call.completer.complete([
      for (final output in outputs) Uint8List.fromList(utf8.encode(output)),
    ]);
  }

  testWidgets(
    'batch runs sequentially, stops and resumes the current document, and exports reviewed output',
    (tester) async {
      final setup = await pumpBatch(tester);
      await addDocument(tester, 'Hallo eins.');
      await addDocument(tester, 'Hallo zwei.');
      await addDocument(tester, 'Hallo drei.');
      expect(find.text('Completed 0 of 3'), findsOneWidget);

      await tapKey(tester, 'start-batch');
      await waitFor(tester, () => calls.length == 1);
      expect(calls.single.sourceTexts, ['Hallo eins.']);
      expect(calls.single.segments.single['sourceLanguage'], 'de');
      expect(calls.single.segments.single['targetLanguage'], 'ar');

      completeCall(calls[0], ['ERSTE']);
      await waitFor(tester, () => calls.length == 2);
      expect(
        tester
            .widget<TextField>(find.byKey(const ValueKey('batch-output-0')))
            .controller!
            .text,
        'ERSTE',
      );
      expect(
        tester.widget<Text>(find.byKey(const ValueKey('batch-status-0'))).data,
        'Completed',
      );
      expect(
        tester.widget<Text>(find.byKey(const ValueKey('batch-status-1'))).data,
        'Translating',
      );

      await tapKey(tester, 'stop-batch');
      await waitFor(tester, () => cancelCalls == 1);
      completeCall(calls[1], ['PARTIAL']);
      await waitFor(
        tester,
        () => find.byKey(const ValueKey('resume-batch')).evaluate().isNotEmpty,
      );
      expect(
        tester.widget<Text>(find.byKey(const ValueKey('batch-status-1'))).data,
        'Stopped',
      );
      expect(find.byKey(const ValueKey('batch-output-1')), findsNothing);
      expect(
        tester
            .widget<TextField>(find.byKey(const ValueKey('batch-output-0')))
            .controller!
            .text,
        'ERSTE',
      );
      expect(calls, hasLength(2));

      // Changing the settings blocks resume without discarding completed work.
      await tester.enterText(
        find.byKey(const ValueKey('target-language-0')),
        'en',
      );
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<OutlinedButton>(find.byKey(const ValueKey('resume-batch')))
            .onPressed,
        isNull,
      );
      expect(
        find.text(
          'Source language, target language, glossary or model changed. '
          'Restore them to resume this batch, or clear the batch to start again.',
        ),
        findsOneWidget,
      );
      expect(calls, hasLength(2));
      expect(find.byKey(const ValueKey('batch-output-0')), findsOneWidget);

      await tester.enterText(
        find.byKey(const ValueKey('target-language-0')),
        'ar',
      );
      await tester.pumpAndSettle();

      // Revoking runtime consent is rechecked on resume as well.
      setup.session.revokeRuntimeTranslationUse();
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<OutlinedButton>(find.byKey(const ValueKey('resume-batch')))
            .onPressed,
        isNull,
      );
      expect(
        find.text('On-device translation is unavailable.'),
        findsOneWidget,
      );
      expect(calls, hasLength(2));
      setup.session.grantRuntimeTranslationUse(DateTime.utc(2026, 1, 2));
      await tester.pumpAndSettle();

      // Resume restarts the paused document from scratch, then continues.
      await tapKey(tester, 'resume-batch');
      await waitFor(tester, () => calls.length == 3);
      expect(calls[2].sourceTexts, ['Hallo zwei.']);
      completeCall(calls[2], ['ZWEITE']);
      await waitFor(tester, () => calls.length == 4);
      expect(calls[3].sourceTexts, ['Hallo drei.']);
      completeCall(calls[3], ['DRITTE']);
      await tester.pumpAndSettle();
      expect(find.text('Completed 3 of 3'), findsOneWidget);
      expect(
        tester
            .widget<TextField>(find.byKey(const ValueKey('batch-output-1')))
            .controller!
            .text,
        'ZWEITE',
      );
      expect(
        tester
            .widget<TextField>(find.byKey(const ValueKey('batch-output-2')))
            .controller!
            .text,
        'DRITTE',
      );

      await tester.tap(find.byKey(const ValueKey('batch-source-toggle-0')));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<SelectableText>(
              find.byKey(const ValueKey('batch-source-0')),
            )
            .data,
        'Hallo eins.',
      );

      final output = find.byKey(const ValueKey('batch-output-0'));
      await tester.enterText(output, 'ERSTE corrected');
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('batch-review-0')), findsOneWidget);
      await tapKey(tester, 'batch-mark-reviewed-0');
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('batch-review-0')), findsNothing);

      selector.saveLocation = FileSaveLocation('/user/chosen/output.txt');
      await tester.enterText(output, '');
      await tester.pumpAndSettle();
      await tapKey(tester, 'batch-export-0');
      await tester.pumpAndSettle();
      expect(find.text('Enter a translation to export.'), findsOneWidget);
      expect(setup.writer.writes, isEmpty);
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();

      await tester.enterText(output, 'ERSTE corrected again');
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('batch-review-0')), findsOneWidget);
      expect(calls.expand((call) => call.sourceTexts).toList(), [
        'Hallo eins.',
        'Hallo zwei.',
        'Hallo zwei.',
        'Hallo drei.',
      ]);

      await tapKey(tester, 'batch-export-0');
      await tester.pumpAndSettle();
      expect(selector.saveOptions!.suggestedName, 'translation-1.txt');
      expect(
        find.byKey(const ValueKey('decline-unreviewed-output')),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const ValueKey('decline-unreviewed-output')));
      await tester.pumpAndSettle();
      expect(setup.writer.writes, isEmpty);

      await tapKey(tester, 'batch-mark-reviewed-0');
      expect(find.byKey(const ValueKey('batch-mark-reviewed-0')), findsNothing);
      await tapKey(tester, 'batch-export-0');
      await tester.pumpAndSettle();
      expect(setup.writer.writes, [
        ('/user/chosen/output.txt', 'ERSTE corrected again', false),
      ]);
      expect(find.text('Document output exported.'), findsOneWidget);

      await tapKey(tester, 'clear-batch');
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('clear-batch-confirm')), findsOneWidget);
      expect(
        find.text(AppLocalizationsEn().clearEditedBatchQuestion),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const ValueKey('clear-batch-cancel')));
      await tester.pumpAndSettle();
      expect(
        tester.widget<TextField>(output).controller!.text,
        'ERSTE corrected again',
      );
      expect(find.byKey(const ValueKey('batch-document-0')), findsOneWidget);

      await tapKey(tester, 'clear-batch');
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('clear-batch-confirm')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('batch-document-0')), findsNothing);
      expect(find.byKey(const ValueKey('batch-progress')), findsNothing);
    },
    variant: const TargetPlatformVariant({TargetPlatform.windows}),
  );

  testWidgets('clearing an unedited batch result needs no confirmation', (
    tester,
  ) async {
    await pumpBatch(tester);
    await addDocument(tester, 'Hallo eins.');
    await tapKey(tester, 'start-batch');
    await waitFor(tester, () => calls.length == 1);
    completeCall(calls.single, ['ERSTE']);
    await waitFor(
      tester,
      () => find.text('Completed 1 of 1').evaluate().isNotEmpty,
    );

    await tapKey(tester, 'clear-batch');
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('clear-batch-confirm')), findsNothing);
    expect(find.byKey(const ValueKey('batch-document-0')), findsNothing);
  }, variant: const TargetPlatformVariant({TargetPlatform.windows}));

  testWidgets(
    'edited batch output requires explicit discard even when the workspace is saved',
    (tester) async {
      final store = _MemoryWorkspaceDraftStore(
        TextWorkspaceDraft(
          sourceLanguage: 'de',
          sourceText: '',
          translations: [
            ManualTranslationDraft(targetLanguage: 'ar', text: ''),
          ],
        ),
      );
      await pumpBatch(tester, draftStore: store);
      await addDocument(tester, 'Hallo eins.');
      await tapKey(tester, 'start-batch');
      await waitFor(tester, () => calls.length == 1);
      completeCall(calls.single, ['ERSTE']);
      await waitFor(
        tester,
        () => find.text('Completed 1 of 1').evaluate().isNotEmpty,
      );

      final output = find.byKey(const ValueKey('batch-output-0'));
      await tester.ensureVisible(output);
      await tester.enterText(output, 'ERSTE corrected');
      await tester.pumpAndSettle();
      await tapKey(tester, 'batch-mark-reviewed-0');
      expect(find.byKey(const ValueKey('batch-review-0')), findsNothing);

      final cleanDraftExit = tester.binding.handleRequestAppExit();
      await tester.pumpAndSettle();
      expect(
        find.text(AppLocalizationsEn().batchOutputExitQuestion),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('unsaved-workspace-save')),
        findsNothing,
      );
      expect(find.byKey(const ValueKey('batch-discard-exit')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('unsaved-workspace-cancel')));
      await tester.pumpAndSettle();
      expect(await cleanDraftExit, AppExitResponse.cancel);
      expect(
        tester.widget<TextField>(output).controller!.text,
        'ERSTE corrected',
      );
      expect(store.saveCalls, 0);

      final source = find.byKey(const ValueKey('source-text'));
      await tester.ensureVisible(source);
      await tester.enterText(source, 'ordinary edit');
      await tester.pumpAndSettle();
      final dirtyDraftExit = tester.binding.handleRequestAppExit();
      await tester.pumpAndSettle();
      expect(
        find.textContaining(AppLocalizationsEn().batchOutputExitQuestion),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('unsaved-workspace-save-and-discard-batch')),
        findsOneWidget,
      );
      await tester.tap(
        find.byKey(const ValueKey('unsaved-workspace-save-and-discard-batch')),
      );
      await tester.pumpAndSettle();
      expect(await dirtyDraftExit, AppExitResponse.exit);
      expect(store.saveCalls, 1);
      expect(store.lastSaved?.sourceText, 'ordinary edit');
      expect(store.lastSaved?.translations.single.text, '');
    },
    variant: const TargetPlatformVariant({TargetPlatform.windows}),
  );

  testWidgets('disposing the workspace cancels an active batch safely', (
    tester,
  ) async {
    await pumpBatch(tester);
    await addDocument(tester, 'Hallo eins.');
    await tapKey(tester, 'start-batch');
    await waitFor(tester, () => calls.length == 1);

    await tester.pumpWidget(const SizedBox.shrink());
    expect(cancelCalls, 1);
    completeCall(calls.single, ['late output']);
    await tester.pump();
    await tester.pump();
  }, variant: const TargetPlatformVariant({TargetPlatform.windows}));

  testWidgets(
    'background pauses between documents and resume rechecks resource eligibility',
    (tester) async {
      await pumpBatch(tester);
      await addDocument(tester, 'Hallo eins.');
      await addDocument(tester, 'Hallo zwei.');
      await addDocument(tester, 'Hallo drei.');

      await tapKey(tester, 'start-batch');
      await waitFor(tester, () => calls.length == 1);
      completeCall(calls[0], ['ERSTE']);
      await waitFor(tester, () => calls.length == 2);
      expect(calls[1].sourceTexts, ['Hallo zwei.']);

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      completeCall(calls[1], ['ZWEITE']);
      await waitFor(
        tester,
        () => find.byKey(const ValueKey('resume-batch')).evaluate().isNotEmpty,
      );
      expect(calls, hasLength(2));
      expect(
        tester
            .widget<TextField>(find.byKey(const ValueKey('batch-output-0')))
            .controller!
            .text,
        'ERSTE',
      );
      expect(
        tester
            .widget<TextField>(find.byKey(const ValueKey('batch-output-1')))
            .controller!
            .text,
        'ZWEITE',
      );
      expect(
        tester.widget<Text>(find.byKey(const ValueKey('batch-status-2'))).data,
        'Stopped',
      );
      expect(find.textContaining('Translation stopped when'), findsOneWidget);

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('resume-batch')), findsOneWidget);

      await tapKey(tester, 'resume-batch');
      await waitFor(tester, () => calls.length == 3);
      expect(calls[2].sourceTexts, ['Hallo drei.']);
      completeCall(calls[2], ['DRITTE']);
      await tester.pumpAndSettle();
      expect(find.text('Completed 3 of 3'), findsOneWidget);
      expect(
        tester
            .widget<TextField>(find.byKey(const ValueKey('batch-output-2')))
            .controller!
            .text,
        'DRITTE',
      );
    },
    variant: const TargetPlatformVariant({TargetPlatform.windows}),
  );

  testWidgets(
    'transient background release stops a batch document before dispatch',
    (tester) async {
      final gate = Completer<Object?>();
      var resourceObservations = 0;
      messenger.setMockMethodCallHandler(runtimeChannel, (call) async {
        if (call.method == 'releaseResidentModel') return null;
        if (call.method == 'resourceObservation') {
          resourceObservations++;
          if (resourceObservations == 2) return gate.future;
          return normalResourceObservation();
        }
        if (call.method == 'cancel') {
          cancelCalls++;
          return true;
        }
        final segments = (call.arguments['segments'] as List)
            .cast<Map<Object?, Object?>>();
        final record = _Call([
          for (final segment in segments) segment['sourceText'] as String,
        ], segments);
        calls.add(record);
        return record.completer.future;
      });
      await pumpBatch(tester);
      await addDocument(tester, 'Hallo eins.');
      await tapKey(tester, 'start-batch');
      await waitFor(tester, () => resourceObservations == 2);
      expect(calls, isEmpty);

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      gate.complete(normalResourceObservation());
      await waitFor(
        tester,
        () => find.byKey(const ValueKey('resume-batch')).evaluate().isNotEmpty,
      );
      expect(
        calls,
        isEmpty,
        reason: 'The old admission must not dispatch after resuming',
      );
      expect(find.byKey(const ValueKey('batch-output-0')), findsNothing);
      expect(
        tester.widget<Text>(find.byKey(const ValueKey('batch-status-0'))).data,
        'Stopped',
      );

      await tapKey(tester, 'resume-batch');
      await waitFor(tester, () => calls.length == 1);
      expect(calls.single.sourceTexts, ['Hallo eins.']);
      completeCall(calls.single, ['FRESH']);
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<TextField>(find.byKey(const ValueKey('batch-output-0')))
            .controller!
            .text,
        'FRESH',
      );
    },
    variant: const TargetPlatformVariant({TargetPlatform.windows}),
  );
}
