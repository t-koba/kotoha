import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter/semantics.dart' show SemanticsAction;
import 'package:flutter_test/flutter_test.dart';
import 'package:kotoha/draft_store.dart' show DraftSnapshot;
import 'package:kotoha/l10n/app_localizations.dart';
import 'package:kotoha/main.dart';
import 'package:kotoha/pdf_document.dart';
import 'package:kotoha/src/translation_prompting.dart';
import 'package:kotoha/workspace.dart' show TextWorkspaceDraft;
import 'package:kotoha/workspace_draft_store.dart';

import 'support/pdf_fixtures.dart';
import 'support/synthetic_model_package.dart';

class _CountingWorkspaceDraftStore implements WorkspaceDraftStore {
  int saveCalls = 0;
  TextWorkspaceDraft? savedDraft;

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
    savedDraft = draft;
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
  final binding = TestWidgetsFlutterBinding.ensureInitialized();

  const runtimeChannel = MethodChannel('org.kotoha/local_translation_runtime');
  const modelPackageChannel = MethodChannel('org.kotoha/model_package');
  const textImportChannel = MethodChannel('org.kotoha/text_import');

  Map<String, Object?> normalResourceObservation() => const {
    'systemLowMemory': false,
    'powerSaveMode': false,
    'thermalStatus': 'nominal',
  };
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  setUp(() {
    binding.platformDispatcher.localesTestValue = [const Locale('en')];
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
      if (call.method == 'cancel') return true;
      final segments = call.arguments['segments'] as List;
      return List.filled(
        segments.length,
        Uint8List.fromList(utf8.encode('translated output')),
      );
    });
  });

  tearDown(() {
    messenger.setMockMethodCallHandler(runtimeChannel, null);
    messenger.setMockMethodCallHandler(modelPackageChannel, null);
    messenger.setMockMethodCallHandler(textImportChannel, null);
    binding.platformDispatcher.clearLocalesTestValue();
  });

  Future<void> pumpWorkspace(
    WidgetTester tester, {
    required ModelSession session,
    TranslationPrompting? prompting = const PlamoPrompting(),
    WorkspaceDraftStore? draftStore,
  }) async {
    final package = session.authorization;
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
          promptPolicy: {
            if (prompting != null && package != null)
              (package.provenance, package.manifestDigest, 'de', 'ar'):
                  prompting,
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> fillCard(WidgetTester tester) async {
    await tester.enterText(find.byKey(const ValueKey('source-language')), 'de');
    await tester.enterText(
      find.byKey(const ValueKey('source-text')),
      'Hallo Welt.',
    );
    await tester.enterText(
      find.byKey(const ValueKey('target-language-0')),
      'ar',
    );
    await tester.pumpAndSettle();
  }

  Finder translateButton() =>
      find.byKey(const ValueKey('translate-on-device-0'));

  void expectTranslationActionSemantics(
    WidgetTester tester, {
    required String label,
    required bool enabled,
  }) {
    final data = tester.getSemantics(translateButton()).getSemanticsData();
    expect(data.tooltip, label);
    expect(data.flagsCollection.isButton, isTrue);
    final enabledState = data.flagsCollection.isEnabled.toBoolOrNull();
    expect(enabledState, isNotNull);
    expect(enabledState, enabled);
    expect(data.hasAction(SemanticsAction.tap), enabled);
  }

  testWidgets('translation replaces edits only after confirmation', (
    tester,
  ) async {
    final authorization = await acceptSyntheticModel();
    final session = ModelSession()
      ..authorization = authorization
      ..registry.install(authorization)
      ..registry.activate(authorization.manifestDigest);
    session.grantRuntimeTranslationUse(DateTime.utc(2026, 1, 1));

    await pumpWorkspace(tester, session: session);
    await fillCard(tester);

    final button = tester.widget<IconButton>(translateButton());
    expect(button.onPressed, isNotNull);
    await tester.ensureVisible(translateButton());
    await tester.tap(translateButton());
    await tester.pumpAndSettle();

    final field = tester.widget<TextField>(
      find.byKey(const ValueKey('translation-text-0')),
    );
    expect(field.controller!.text, 'translated output');

    final review = find.byKey(const ValueKey('mark-reviewed-0'));
    expect(review, findsOneWidget);
    final copy = find.byKey(const ValueKey('copy-translation-0'));
    await tester.ensureVisible(copy);
    await tester.pump();
    await tester.tap(copy);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('decline-unreviewed-output')));
    await tester.pumpAndSettle();

    field.controller!.text = 'Manual revision';
    await tester.pumpAndSettle();
    await tester.ensureVisible(review);
    await tester.pump();
    await tester.tap(review);
    await tester.pumpAndSettle();
    for (final action in ['decline', 'confirm']) {
      await tester.ensureVisible(translateButton());
      await tester.tap(translateButton());
      await tester.pumpAndSettle();
      expect(field.controller!.text, 'Manual revision');
      await tester.tap(find.byKey(ValueKey('$action-replace-translation')));
      await tester.pumpAndSettle();
      expect(review, action == 'decline' ? findsNothing : findsOneWidget);
      expect(
        field.controller!.text,
        action == 'decline' ? 'Manual revision' : 'translated output',
      );
    }

    messenger.setMockMethodCallHandler(runtimeChannel, (call) async {
      if (call.method == 'releaseResidentModel') return null;
      if (call.method == 'resourceObservation') {
        return normalResourceObservation();
      }
      return [utf8.encode('   ')];
    });
    await tester.ensureVisible(translateButton());
    await tester.tap(translateButton());
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('confirm-replace-translation')));
    await tester.pumpAndSettle();
    expect(find.textContaining('incomplete or invalid text'), findsOneWidget);
    expect(field.controller!.text, 'translated output');
  }, variant: const TargetPlatformVariant({TargetPlatform.android}));

  testWidgets('pressure rechecked before dispatch blocks and can be retried', (
    tester,
  ) async {
    var observationCalls = 0;
    var translationCalls = 0;
    messenger.setMockMethodCallHandler(runtimeChannel, (call) async {
      if (call.method == 'releaseResidentModel') return null;
      if (call.method == 'resourceObservation') {
        observationCalls++;
        return {
          'systemLowMemory': false,
          'powerSaveMode': false,
          'thermalStatus': observationCalls == 2 ? 'critical' : 'nominal',
        };
      }
      if (call.method == 'translate') {
        translationCalls++;
        final segments = call.arguments['segments'] as List;
        return List.filled(
          segments.length,
          Uint8List.fromList(utf8.encode('translated output')),
        );
      }
      if (call.method == 'cancel') return true;
      return null;
    });

    final authorization = await acceptSyntheticModel();
    final session = ModelSession()
      ..authorization = authorization
      ..registry.install(authorization)
      ..registry.activate(authorization.manifestDigest);
    session.grantRuntimeTranslationUse(DateTime.utc(2026, 1, 1));
    await pumpWorkspace(tester, session: session);
    await fillCard(tester);

    await tester.ensureVisible(translateButton());
    await tester.tap(translateButton());
    await tester.pumpAndSettle();
    expect(observationCalls, 2);
    expect(translationCalls, 0);
    expect(
      tester
          .widget<TextField>(find.byKey(const ValueKey('translation-text-0')))
          .controller!
          .text,
      isEmpty,
    );

    await tester.ensureVisible(translateButton());
    await tester.tap(translateButton());
    await tester.pumpAndSettle();
    expect(observationCalls, 4);
    expect(translationCalls, 1);
    expect(
      tester
          .widget<TextField>(find.byKey(const ValueKey('translation-text-0')))
          .controller!
          .text,
      'translated output',
    );
  }, variant: const TargetPlatformVariant({TargetPlatform.android}));

  testWidgets('Battery Saver policy blocks new calls and can be retried', (
    tester,
  ) async {
    var translationCalls = 0;
    messenger.setMockMethodCallHandler(runtimeChannel, (call) async {
      if (call.method == 'releaseResidentModel') return null;
      if (call.method == 'resourceObservation') {
        return const {
          'systemLowMemory': false,
          'powerSaveMode': true,
          'thermalStatus': 'nominal',
        };
      }
      if (call.method == 'cancel') return true;
      if (call.method == 'translate') {
        translationCalls++;
        final segments = call.arguments['segments'] as List;
        return List.filled(
          segments.length,
          Uint8List.fromList(utf8.encode('translated output')),
        );
      }
      return null;
    });

    final authorization = await acceptSyntheticModel();
    final session = ModelSession()
      ..authorization = authorization
      ..registry.install(authorization)
      ..registry.activate(authorization.manifestDigest);
    session.grantRuntimeTranslationUse(DateTime.utc(2026, 1, 1));
    await pumpWorkspace(tester, session: session);
    await fillCard(tester);

    final policy = find.byKey(
      const ValueKey('battery-saver-translation-policy'),
    );
    await tester.ensureVisible(policy);
    await tester.pumpAndSettle();
    expect(tester.widget<SwitchListTile>(policy).value, isFalse);
    await tester.tap(policy);
    await tester.pumpAndSettle();
    expect(tester.widget<SwitchListTile>(policy).value, isTrue);

    await tester.ensureVisible(translateButton());
    await tester.pumpAndSettle();
    await tester.tap(translateButton());
    await tester.pumpAndSettle();
    expect(translationCalls, 0);
    expect(
      find.text(
        AppLocalizations.of(tester.element(policy))!
            .batterySaverTranslationPausedNotice,
      ),
      findsOneWidget,
    );

    await tester.ensureVisible(policy);
    await tester.pumpAndSettle();
    await tester.tap(policy);
    await tester.pumpAndSettle();
    expect(tester.widget<SwitchListTile>(policy).value, isFalse);
    await tester.ensureVisible(translateButton());
    await tester.pumpAndSettle();
    await tester.tap(translateButton());
    await tester.pumpAndSettle();
    expect(translationCalls, 1);
    await tester.ensureVisible(
      find.byKey(const ValueKey('translation-text-0')),
    );
    expect(
      tester
          .widget<TextField>(find.byKey(const ValueKey('translation-text-0')))
          .controller!
          .text,
      'translated output',
    );
  }, variant: const TargetPlatformVariant({TargetPlatform.android}));

  testWidgets('memory pressure releases the native resident model', (
    tester,
  ) async {
    var releases = 0;
    messenger.setMockMethodCallHandler(runtimeChannel, (call) async {
      if (call.method == 'resourceObservation') {
        return normalResourceObservation();
      }
      if (call.method == 'releaseResidentModel') {
        releases++;
        return null;
      }
      final segments = call.arguments['segments'] as List;
      return List.filled(
        segments.length,
        Uint8List.fromList(utf8.encode('translated output')),
      );
    });
    final authorization = await acceptSyntheticModel();
    final session = ModelSession()
      ..authorization = authorization
      ..registry.install(authorization)
      ..registry.activate(authorization.manifestDigest);
    session.grantRuntimeTranslationUse(DateTime.utc(2026, 1, 1));

    await pumpWorkspace(tester, session: session);
    await fillCard(tester);
    await tester.ensureVisible(translateButton());
    await tester.tap(translateButton());
    await tester.pumpAndSettle();
    expect(releases, 0);

    tester.binding.handleMemoryPressure();
    await tester.pumpAndSettle();
    expect(releases, 1);
  }, variant: const TargetPlatformVariant({TargetPlatform.android}));

  testWidgets('revoking runtime use releases the native resident model', (
    tester,
  ) async {
    var releases = 0;
    messenger.setMockMethodCallHandler(runtimeChannel, (call) async {
      if (call.method == 'resourceObservation') {
        return normalResourceObservation();
      }
      if (call.method == 'releaseResidentModel') {
        releases++;
        return null;
      }
      final segments = call.arguments['segments'] as List;
      return List.filled(
        segments.length,
        Uint8List.fromList(utf8.encode('translated output')),
      );
    });
    final authorization = await acceptSyntheticModel();
    final session = ModelSession()
      ..authorization = authorization
      ..registry.install(authorization)
      ..registry.activate(authorization.manifestDigest);
    session.grantRuntimeTranslationUse(DateTime.utc(2026, 1, 1));

    await pumpWorkspace(tester, session: session);
    await fillCard(tester);
    await tester.ensureVisible(translateButton());
    await tester.tap(translateButton());
    await tester.pumpAndSettle();
    expect(releases, 0);

    session.revokeRuntimeTranslationUse();
    await tester.pumpAndSettle();
    expect(releases, 1);
    expect(tester.widget<IconButton>(translateButton()).onPressed, isNull);
  }, variant: const TargetPlatformVariant({TargetPlatform.android}));

  testWidgets('translation stays unsaved until the user saves the workspace', (
    tester,
  ) async {
    final store = _CountingWorkspaceDraftStore();
    final authorization = await acceptSyntheticModel();
    final session = ModelSession()
      ..authorization = authorization
      ..registry.install(authorization)
      ..registry.activate(authorization.manifestDigest);
    session.grantRuntimeTranslationUse(DateTime.utc(2026, 1, 1));

    await pumpWorkspace(tester, session: session, draftStore: store);
    await fillCard(tester);
    await tester.ensureVisible(translateButton());
    await tester.tap(translateButton());
    await tester.pumpAndSettle();

    final field = tester.widget<TextField>(
      find.byKey(const ValueKey('translation-text-0')),
    );
    expect(field.controller!.text, 'translated output');
    expect(store.saveCalls, 0);

    final saveButton = find.byKey(const ValueKey('save-workspace'));
    await tester.ensureVisible(saveButton);
    await tester.pumpAndSettle();
    await tester.tap(saveButton);
    await tester.pumpAndSettle();
    expect(store.saveCalls, 1);
    expect(store.savedDraft?.translations.single.text, 'translated output');
  }, variant: const TargetPlatformVariant({TargetPlatform.android}));

  testWidgets(
    'translate action stays disabled when prompting is not deployed',
    (tester) async {
      final authorization = await acceptSyntheticModel();
      final session = ModelSession()
        ..authorization = authorization
        ..registry.install(authorization)
        ..registry.activate(authorization.manifestDigest);
      session.grantRuntimeTranslationUse(DateTime.utc(2026, 1, 1));

      final semantics = tester.ensureSemantics();
      try {
        await pumpWorkspace(tester, session: session, prompting: null);
        await fillCard(tester);
        await tester.ensureVisible(translateButton());

        expect(tester.widget<IconButton>(translateButton()).onPressed, isNull);
        expectTranslationActionSemantics(
          tester,
          label: 'Translate on device',
          enabled: false,
        );
      } finally {
        semantics.dispose();
      }
    },
    variant: const TargetPlatformVariant({TargetPlatform.android}),
  );

  testWidgets('batch import is disabled while a card translation is active', (
    tester,
  ) async {
    final gate = Completer<Object?>();
    var dispatches = 0;
    messenger.setMockMethodCallHandler(runtimeChannel, (call) async {
      if (call.method == 'releaseResidentModel') return null;
      if (call.method == 'resourceObservation') {
        return normalResourceObservation();
      }
      dispatches++;
      return gate.future;
    });
    final authorization = await acceptSyntheticModel();
    final session = ModelSession()
      ..authorization = authorization
      ..registry.install(authorization)
      ..registry.activate(authorization.manifestDigest);
    session.grantRuntimeTranslationUse(DateTime.utc(2026, 1, 1));

    final semantics = tester.ensureSemantics();
    try {
      await pumpWorkspace(tester, session: session);
      await fillCard(tester);
      final addBatch = find.byKey(const ValueKey('add-batch-document'));
      await tester.scrollUntilVisible(
        addBatch,
        250,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      expect(tester.widget<OutlinedButton>(addBatch).onPressed, isNotNull);

      await tester.ensureVisible(translateButton());
      expectTranslationActionSemantics(
        tester,
        label: 'Translate on device',
        enabled: true,
      );
      await tester.tap(translateButton());
      await tester.pump();
      await tester.pump();
      expect(dispatches, 1);
      expectTranslationActionSemantics(
        tester,
        label: 'Cancel translation',
        enabled: true,
      );
      await tester.ensureVisible(addBatch);
      expect(tester.widget<OutlinedButton>(addBatch).onPressed, isNull);

      gate.complete([Uint8List.fromList(utf8.encode('translated output'))]);
      await tester.pumpAndSettle();
      await tester.ensureVisible(addBatch);
      expect(tester.widget<OutlinedButton>(addBatch).onPressed, isNotNull);
      await tester.ensureVisible(translateButton());
      expectTranslationActionSemantics(
        tester,
        label: 'Translate on device',
        enabled: true,
      );
    } finally {
      semantics.dispose();
    }
  }, variant: const TargetPlatformVariant({TargetPlatform.android}));

  for (final truncated in [false, true]) {
    testWidgets(
      truncated
          ? 'background stops retries without applying partial text'
          : 'admitted batch can finish in the background',
      (tester) async {
        final gate = Completer<Object?>();
        var calls = 0;
        var releaseCalls = 0;
        messenger.setMockMethodCallHandler(runtimeChannel, (call) async {
          if (call.method == 'resourceObservation') {
            return normalResourceObservation();
          }
          if (call.method == 'releaseResidentModel') {
            releaseCalls++;
            return null;
          }
          calls++;
          return gate.future;
        });
        final authorization = await acceptSyntheticModel();
        final session = ModelSession()
          ..authorization = authorization
          ..registry.install(authorization)
          ..registry.activate(authorization.manifestDigest);
        session.grantRuntimeTranslationUse(DateTime.utc(2026, 1, 1));

        await pumpWorkspace(tester, session: session);
        await fillCard(tester);
        final second = find.byKey(const ValueKey('translate-on-device-1'));
        if (!truncated) {
          final add = find.text('Add translation');
          await tester.scrollUntilVisible(
            add,
            250,
            scrollable: find.byType(Scrollable).first,
          );
          await tester.pump();
          await tester.tap(add);
          await tester.pumpAndSettle();
          await tester.enterText(
            find.byKey(const ValueKey('target-language-1')),
            'ar',
          );
          await tester.pumpAndSettle();
          expect(tester.widget<IconButton>(second).onPressed, isNotNull);
        }
        await tester.ensureVisible(translateButton());
        await tester.pump();
        await tester.tap(translateButton());
        await tester.pump();

        if (!truncated) {
          expect(tester.widget<IconButton>(second).onPressed, isNull);
        }
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.inactive,
        );
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
        gate.complete([truncated ? null : utf8.encode('late output')]);
        await tester.pumpAndSettle();

        final field = tester.widget<TextField>(
          find.byKey(const ValueKey('translation-text-0')),
        );
        expect(calls, 1);
        expect(releaseCalls, greaterThan(0));
        expect(field.controller!.text, truncated ? '' : 'late output');
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.inactive,
        );
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
        await tester.pumpAndSettle();
        expect(
          find.textContaining('Translation stopped when'),
          truncated ? findsOneWidget : findsNothing,
        );
        if (truncated) {
          messenger.setMockMethodCallHandler(runtimeChannel, (call) async {
            if (call.method == 'releaseResidentModel') return null;
            if (call.method == 'resourceObservation') {
              return normalResourceObservation();
            }
            if (call.method == 'cancel') return true;
            calls++;
            final segments = call.arguments['segments'] as List;
            return List.filled(
              segments.length,
              Uint8List.fromList(utf8.encode('resumed output')),
            );
          });
          await tester.ensureVisible(translateButton());
          await tester.tap(translateButton());
          await tester.pumpAndSettle();
          expect(calls, 2);
          expect(field.controller!.text, 'resumed output');
        }
      },
      variant: const TargetPlatformVariant({TargetPlatform.android}),
    );
  }

  testWidgets(
    'transient background release stops pending dispatch until fresh admission',
    (tester) async {
      final gate = Completer<Object?>();
      var resourceObservations = 0;
      var calls = 0;
      messenger.setMockMethodCallHandler(runtimeChannel, (call) async {
        if (call.method == 'releaseResidentModel') return null;
        if (call.method == 'resourceObservation') {
          resourceObservations++;
          if (resourceObservations == 2) return gate.future;
          return normalResourceObservation();
        }
        if (call.method == 'cancel') return true;
        calls++;
        final segments = call.arguments['segments'] as List;
        return List.filled(
          segments.length,
          Uint8List.fromList(utf8.encode('fresh output')),
        );
      });
      final authorization = await acceptSyntheticModel();
      final session = ModelSession()
        ..authorization = authorization
        ..registry.install(authorization)
        ..registry.activate(authorization.manifestDigest);
      session.grantRuntimeTranslationUse(DateTime.utc(2026, 1, 1));

      await pumpWorkspace(tester, session: session);
      await fillCard(tester);
      await tester.ensureVisible(translateButton());
      await tester.tap(translateButton());
      await tester.pump();
      expect(resourceObservations, 2);
      expect(calls, 0);

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      gate.complete(normalResourceObservation());
      await tester.pumpAndSettle();

      final field = tester.widget<TextField>(
        find.byKey(const ValueKey('translation-text-0')),
      );
      expect(
        calls,
        0,
        reason: 'The old admission must not dispatch after resuming',
      );
      expect(
        field.controller!.text,
        '',
        reason: 'A stopped job must not apply partial text',
      );

      await tester.ensureVisible(translateButton());
      await tester.tap(translateButton());
      await tester.pumpAndSettle();
      expect(
        calls,
        1,
        reason: 'A fresh admission may attempt a new native load',
      );
      expect(field.controller!.text, 'fresh output');
    },
    variant: const TargetPlatformVariant({TargetPlatform.android}),
  );

  for (final (code, message) in [
    (null, 'incomplete or invalid text'),
    ('invalid_asset_reference', 'clear session consent, delete the copy'),
    ('resource_exhausted', 'Not enough device resources'),
    ('request_too_large', 'exceed the translation limit'),
  ]) {
    testWidgets(
      'translation explains ${code ?? 'unsplittable output'} and preserves the card',
      (tester) async {
        messenger.setMockMethodCallHandler(runtimeChannel, (call) async {
          if (call.method == 'releaseResidentModel') return null;
          if (call.method == 'resourceObservation') {
            return normalResourceObservation();
          }
          if (code != null) throw PlatformException(code: code);
          final segments = call.arguments['segments'] as List;
          return List<Uint8List?>.filled(segments.length, null);
        });
        final authorization = await acceptSyntheticModel();
        final session = ModelSession()
          ..authorization = authorization
          ..registry.install(authorization)
          ..registry.activate(authorization.manifestDigest);
        session.grantRuntimeTranslationUse(DateTime.utc(2026, 1, 1));

        await pumpWorkspace(tester, session: session);
        await fillCard(tester);
        await tester.ensureVisible(translateButton());
        await tester.tap(translateButton());
        await tester.pumpAndSettle();

        expect(find.textContaining(message), findsOneWidget);
        final field = tester.widget<TextField>(
          find.byKey(const ValueKey('translation-text-0')),
        );
        expect(field.controller!.text, isEmpty);
      },
      variant: const TargetPlatformVariant({TargetPlatform.android}),
    );
  }

  testWidgets('long source translates chunk by chunk in one dispatch', (
    tester,
  ) async {
    var calls = 0;
    var segmentCount = 0;
    messenger.setMockMethodCallHandler(runtimeChannel, (call) async {
      if (call.method == 'releaseResidentModel') return null;
      if (call.method == 'resourceObservation') {
        return normalResourceObservation();
      }
      if (call.method == 'translate') {
        calls++;
        final segments = call.arguments['segments'] as List;
        segmentCount = segments.length;
        return List.filled(
          segments.length,
          Uint8List.fromList(utf8.encode('translated output')),
        );
      }
      return null;
    });
    final authorization = await acceptSyntheticModel();
    final session = ModelSession()
      ..authorization = authorization
      ..registry.install(authorization)
      ..registry.activate(authorization.manifestDigest);
    session.grantRuntimeTranslationUse(DateTime.utc(2026, 1, 1));

    await pumpWorkspace(tester, session: session);
    await fillCard(tester);
    await tester.enterText(
      find.byKey(const ValueKey('source-text')),
      '${'\u3000' * 310}\t${'Hallo Welt. ' * 60}\r\n',
    );
    await tester.pumpAndSettle();
    final button = tester.widget<IconButton>(translateButton());
    expect(button.onPressed, isNotNull);
    // The tall source pushes the button out of the test viewport, where a
    // tap would miss; invoke the enabled action directly.
    button.onPressed!();
    await tester.pumpAndSettle();

    expect(calls, 1);
    expect(segmentCount, 3);
    final field = tester.widget<TextField>(
      find.byKey(const ValueKey('translation-text-0')),
    );
    expect(
      field.controller!.text,
      '${'\u3000' * 310}\t${List.filled(3, 'translated output').join(' ')} \r\n',
    );
  }, variant: const TargetPlatformVariant({TargetPlatform.android}));

  testWidgets('truncated chunks retry together and preserve separators', (
    tester,
  ) async {
    final sizes = <int>[];
    messenger.setMockMethodCallHandler(runtimeChannel, (call) async {
      if (call.method == 'releaseResidentModel') return null;
      if (call.method == 'resourceObservation') {
        return normalResourceObservation();
      }
      final segments = call.arguments['segments'] as List;
      sizes.add(segments.length);
      if (sizes.length == 1) {
        return List<Uint8List?>.filled(segments.length, null);
      }
      return [for (var i = 0; i < segments.length; i++) utf8.encode('part$i')];
    });
    final authorization = await acceptSyntheticModel();
    final session = ModelSession()
      ..authorization = authorization
      ..registry.install(authorization)
      ..registry.activate(authorization.manifestDigest);
    session.grantRuntimeTranslationUse(DateTime.utc(2026, 1, 1));

    await pumpWorkspace(tester, session: session);
    await fillCard(tester);
    final paragraph = '${'A' * 100} ${'B' * 100}';
    await tester.enterText(
      find.byKey(const ValueKey('source-text')),
      '$paragraph\n\n$paragraph',
    );
    await tester.pumpAndSettle();
    tester.widget<IconButton>(translateButton()).onPressed!();
    await tester.pumpAndSettle();

    expect(sizes, [2, 4]);
    final field = tester.widget<TextField>(
      find.byKey(const ValueKey('translation-text-0')),
    );
    expect(field.controller!.text, 'part0 part1\n\npart2 part3');
  }, variant: const TargetPlatformVariant({TargetPlatform.android}));

  testWidgets(
    'escaped prompts cross batches and retry only the truncated chunk',
    (tester) async {
      final paragraphs = [
        for (final letter in ['A', 'B', 'C']) letter * 200,
      ];
      final sources = <String>[];
      final batchSizes = <int>[];
      Uint8List? translate(String source) {
        sources.add(source);
        if (source == paragraphs[1]) return null;
        return utf8.encode('part-${sources.length}');
      }

      messenger.setMockMethodCallHandler(runtimeChannel, (call) async {
        if (call.method == 'releaseResidentModel') return null;
        if (call.method == 'resourceObservation') {
          return normalResourceObservation();
        }
        final segments = call.arguments['segments'] as List;
        batchSizes.add(segments.length);
        return [
          for (final segment in segments)
            translate(segment['sourceText'] as String),
        ];
      });
      final authorization = await acceptSyntheticModel();
      final session = ModelSession()
        ..authorization = authorization
        ..registry.install(authorization)
        ..registry.activate(authorization.manifestDigest);
      session.grantRuntimeTranslationUse(DateTime.utc(2026, 1, 1));

      await pumpWorkspace(
        tester,
        session: session,
        prompting: _LargePrompting(),
      );
      await fillCard(tester);
      await tester.enterText(
        find.byKey(const ValueKey('source-text')),
        paragraphs.join('\n\n'),
      );
      await tester.pumpAndSettle();
      tester.widget<IconButton>(translateButton()).onPressed!();
      await tester.pumpAndSettle();

      expect(batchSizes, [2, 2, 1]);
      expect(sources, [
        paragraphs.first,
        paragraphs[1],
        'B' * 100,
        'B' * 100,
        paragraphs.last,
      ]);
      final output = tester
          .widget<TextField>(find.byKey(const ValueKey('translation-text-0')))
          .controller!
          .text;
      expect(output, 'part-1\n\npart-3part-4\n\npart-5');
    },
    variant: const TargetPlatformVariant({TargetPlatform.android}),
  );

  testWidgets('button enables when the source language is filled last', (
    tester,
  ) async {
    final authorization = await acceptSyntheticModel();
    final session = ModelSession()
      ..authorization = authorization
      ..registry.install(authorization)
      ..registry.activate(authorization.manifestDigest);
    session.grantRuntimeTranslationUse(DateTime.utc(2026, 1, 1));

    await pumpWorkspace(tester, session: session);
    await tester.enterText(
      find.byKey(const ValueKey('source-text')),
      'Hallo Welt.',
    );
    await tester.enterText(
      find.byKey(const ValueKey('target-language-0')),
      'ar',
    );
    await tester.pumpAndSettle();
    expect(tester.widget<IconButton>(translateButton()).onPressed, isNull);

    final source = find.byKey(const ValueKey('source-language'));
    for (final unavailable in ['not a tag', 'en']) {
      await tester.enterText(source, unavailable);
      await tester.pumpAndSettle();
      expect(tester.widget<IconButton>(translateButton()).onPressed, isNull);
    }
    await tester.enterText(source, 'DE');
    await tester.pumpAndSettle();
    expect(tester.widget<IconButton>(translateButton()).onPressed, isNotNull);
  }, variant: const TargetPlatformVariant({TargetPlatform.android}));

  testWidgets(
    'translation becomes available when deployment policy updates after mount',
    (tester) async {
      final authorization = await acceptSyntheticModel();
      final session = ModelSession()
        ..authorization = authorization
        ..registry.install(authorization)
        ..registry.activate(authorization.manifestDigest);
      session.grantRuntimeTranslationUse(DateTime.utc(2026, 1, 1));

      await pumpWorkspace(tester, session: session, prompting: null);
      await fillCard(tester);
      expect(tester.widget<IconButton>(translateButton()).onPressed, isNull);

      await pumpWorkspace(
        tester,
        session: session,
        prompting: _LargePrompting(),
      );
      await tester.ensureVisible(translateButton());
      expect(tester.widget<IconButton>(translateButton()).onPressed, isNotNull);
      await tester.tap(translateButton());
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<TextField>(find.byKey(const ValueKey('translation-text-0')))
            .controller!
            .text,
        'translated output',
      );
    },
    variant: const TargetPlatformVariant({TargetPlatform.android}),
  );

  testWidgets('translate action stays disabled without session consent', (
    tester,
  ) async {
    final authorization = await acceptSyntheticModel();
    final session = ModelSession()
      ..authorization = authorization
      ..registry.install(authorization)
      ..registry.activate(authorization.manifestDigest);
    await pumpWorkspace(tester, session: session);
    await fillCard(tester);

    final button = tester.widget<IconButton>(translateButton());
    expect(button.onPressed, isNull);
  }, variant: const TargetPlatformVariant({TargetPlatform.android}));

  for (final failedRelease in [false, true]) {
    testWidgets(
      failedRelease
          ? 'failed native release overrides Stop and prevents reuse'
          : 'stop button cancels the running translation',
      (tester) async {
        final gate = Completer<Object?>();
        var cancelled = false;
        messenger.setMockMethodCallHandler(runtimeChannel, (call) async {
          if (call.method == 'releaseResidentModel') return null;
          if (call.method == 'resourceObservation') {
            return normalResourceObservation();
          }
          if (call.method == 'cancel') {
            cancelled = true;
            if (!gate.isCompleted) {
              gate.completeError(
                PlatformException(
                  code: failedRelease ? 'native_teardown_failed' : 'cancelled',
                ),
              );
            }
            return true;
          }
          return gate.future;
        });
        final authorization = await acceptSyntheticModel();
        final session = ModelSession()
          ..authorization = authorization
          ..registry.install(authorization)
          ..registry.activate(authorization.manifestDigest);
        session.grantRuntimeTranslationUse(DateTime.utc(2026, 1, 1));

        await pumpWorkspace(tester, session: session);
        await fillCard(tester);
        await tester.ensureVisible(translateButton());
        await tester.tap(translateButton());
        await tester.pump();
        expect(find.widgetWithIcon(IconButton, Icons.stop), findsOneWidget);

        await tester.tap(translateButton());
        await tester.pumpAndSettle();

        expect(cancelled, isTrue);
        expect(
          session.registry.leaseCount(authorization.manifestDigest),
          failedRelease ? 1 : 0,
        );
        if (failedRelease) {
          session.grantRuntimeTranslationUse(DateTime.now().toUtc());
          expect(session.runtimeTranslationAllowed, isFalse);
          expect(
            find.byKey(const ValueKey('allow-model-runtime-use')),
            findsNothing,
          );
          final strings = AppLocalizations.of(
            tester.element(find.byType(TextWorkspacePage)),
          )!;
          expect(find.text(strings.modelReleaseFailed), findsWidgets);
        }
        expect(
          tester.widget<IconButton>(translateButton()).onPressed,
          failedRelease ? isNull : isNotNull,
        );
        final field = tester.widget<TextField>(
          find.byKey(const ValueKey('translation-text-0')),
        );
        expect(field.controller!.text, isEmpty);
        expect(find.widgetWithIcon(IconButton, Icons.stop), findsNothing);
      },
      variant: const TargetPlatformVariant({TargetPlatform.android}),
    );
  }

  for (final edit in ['source-text', 'translation-text-0', 'glossary']) {
    testWidgets('editing $edit cancels and never applies the stale result', (
      tester,
    ) async {
      final gate = Completer<Object?>();
      var cancelled = false;
      messenger.setMockMethodCallHandler(runtimeChannel, (call) async {
        if (call.method == 'releaseResidentModel') return null;
        if (call.method == 'resourceObservation') {
          return normalResourceObservation();
        }
        if (call.method == 'cancel') {
          cancelled = true;
          if (!gate.isCompleted) {
            gate.complete([Uint8List.fromList(utf8.encode('stale output'))]);
          }
          return true;
        }
        return gate.future;
      });
      final authorization = await acceptSyntheticModel();
      final session = ModelSession()
        ..authorization = authorization
        ..registry.install(authorization)
        ..registry.activate(authorization.manifestDigest);
      session.grantRuntimeTranslationUse(DateTime.utc(2026, 1, 1));

      await pumpWorkspace(tester, session: session);
      await fillCard(tester);
      await tester.ensureVisible(translateButton());
      await tester.tap(translateButton());
      await tester.pump();

      if (edit == 'glossary') {
        final add = find.byKey(const ValueKey('glossary-add'));
        await tester.ensureVisible(add);
        await tester.pump();
        await tester.tap(add);
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const ValueKey('glossary-term-input')),
          'Hallo',
        );
        await tester.enterText(
          find.byKey(const ValueKey('glossary-rendering-input')),
          'مرحبا',
        );
        expect(cancelled, isFalse);
        await tester.tap(find.byKey(const ValueKey('glossary-dialog-save')));
      } else {
        final controller = tester
            .widget<TextField>(find.byKey(ValueKey(edit)))
            .controller!;
        final original = controller.text;
        controller.selection = const TextSelection.collapsed(offset: 0);
        await tester.pump();
        expect(cancelled, isFalse);
        controller.text = 'Manual edit';
        controller.text = original;
      }
      await tester.pumpAndSettle();

      expect(cancelled, isTrue);
      final field = tester.widget<TextField>(
        find.byKey(const ValueKey('translation-text-0')),
      );
      expect(field.controller!.text, isEmpty);
    }, variant: const TargetPlatformVariant({TargetPlatform.android}));
  }

  testWidgets('revoking runtime consent cancels and suppresses the result', (
    tester,
  ) async {
    final gate = Completer<Object?>();
    var cancelled = false;
    messenger.setMockMethodCallHandler(runtimeChannel, (call) async {
      if (call.method == 'releaseResidentModel') return null;
      if (call.method == 'resourceObservation') {
        return normalResourceObservation();
      }
      if (call.method == 'cancel') {
        cancelled = true;
        return true;
      }
      return gate.future;
    });
    final authorization = await acceptSyntheticModel();
    final session = ModelSession()
      ..authorization = authorization
      ..registry.install(authorization)
      ..registry.activate(authorization.manifestDigest);
    session.grantRuntimeTranslationUse(DateTime.utc(2026, 1, 1));

    await pumpWorkspace(tester, session: session);
    await fillCard(tester);
    await tester.ensureVisible(translateButton());
    await tester.tap(translateButton());
    await tester.pump();

    session.revokeRuntimeTranslationUse();
    await tester.pump();
    expect(cancelled, isTrue);

    gate.complete([Uint8List.fromList(utf8.encode('late output'))]);
    await tester.pumpAndSettle();
    final field = tester.widget<TextField>(
      find.byKey(const ValueKey('translation-text-0')),
    );
    expect(field.controller!.text, isEmpty);
  }, variant: const TargetPlatformVariant({TargetPlatform.android}));
  testWidgets(
    'text-layer PDF translation preserves pages and skips image-only pages',
    (tester) async {
      final store = _CountingWorkspaceDraftStore();
      final authorization = await acceptSyntheticModel();
      final session = ModelSession()
        ..authorization = authorization
        ..registry.install(authorization)
        ..registry.activate(authorization.manifestDigest);
      session.grantRuntimeTranslationUse(DateTime.utc(2026, 1, 1));
      final pdfBytes = pdfWithContents([
        'BT /F1 12 Tf 72 720 Td (First left) Tj ET\n'
            'BT /F1 12 Tf 320 720 Td (First right) Tj ET',
        '',
        'BT /F1 12 Tf 72 720 Td (Third page) Tj ET',
      ]);
      final layout = pdfDocumentLayout(pdfBytes);
      expect(layout.pages, hasLength(3));
      expect(layout.pages[0].regions, hasLength(2));
      expect(layout.pages[1].needsOcr, isTrue);
      expect(layout.pages[2].regions, hasLength(1));
      final expectedInputs = [
        for (final page in layout.pages)
          for (final region in page.regions) region.text,
      ];
      var runtimeCalls = 0;
      final dispatchedTexts = <String>[];
      var importCalls = 0;
      messenger.setMockMethodCallHandler(runtimeChannel, (call) async {
        if (call.method == 'releaseResidentModel') return null;
        if (call.method == 'resourceObservation') {
          return normalResourceObservation();
        }
        runtimeCalls++;
        final segments = call.arguments['segments'] as List;
        dispatchedTexts.addAll([
          for (final segment in segments)
            (segment as Map)['sourceText'] as String,
        ]);
        return [
          for (final segment in segments)
            Uint8List.fromList(
              utf8.encode(
                'translated ${(segment as Map)['sourceText'] as String}',
              ),
            ),
        ];
      });
      messenger.setMockMethodCallHandler(textImportChannel, (call) async {
        if (call.method == 'takeSharedText') return null;
        if (call.method == 'audioTextEnabled') return false;
        expect(call.method, 'open');
        importCalls++;
        return {'name': 'sample.pdf', 'bytes': pdfBytes};
      });

      await pumpWorkspace(tester, session: session, draftStore: store);
      final sourceText = find.byKey(const ValueKey('source-text'));
      final importSource = find.byKey(const ValueKey('import-source'));
      expect(tester.widget<OutlinedButton>(importSource).onPressed, isNotNull);
      await tester.tap(importSource);
      final usePdfOrder = find.byKey(const ValueKey('pdf-reading-order-use'));
      for (var attempt = 0; attempt < 100; attempt++) {
        await tester.pump(const Duration(milliseconds: 50));
        if (usePdfOrder.evaluate().isNotEmpty ||
            tester.widget<TextField>(sourceText).controller!.text.isNotEmpty) {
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
      expect(importCalls, 1);
      expect(
        tester.widget<TextField>(sourceText).controller!.text,
        contains('# Page 2 (no text layer; OCR needed)'),
      );
      await tester.enterText(
        find.byKey(const ValueKey('source-language')),
        'de',
      );
      await tester.enterText(
        find.byKey(const ValueKey('target-language-0')),
        'ar',
      );
      await tester.pumpAndSettle();

      await tester.ensureVisible(translateButton());
      await tester.tap(translateButton());
      await tester.pumpAndSettle();
      final output = tester.widget<TextField>(
        find.byKey(const ValueKey('translation-text-0')),
      );
      expect(dispatchedTexts, expectedInputs);
      expect(runtimeCalls, 1);
      expect(
        output.controller!.text,
        layout.translatedText([
          for (final page in layout.pages)
            [for (final region in page.regions) 'translated ${region.text}'],
        ]),
      );
      expect(find.byKey(const ValueKey('mark-reviewed-0')), findsOneWidget);
      expect(store.saveCalls, 0);
    },
    variant: const TargetPlatformVariant({TargetPlatform.android}),
  );

  for (final fixture in [
    (
      label: 'SRT',
      fileName: 'captions.srt',
      source:
          '1\n00:00:01,000 --> 00:00:02,000\nHallo\nWelt\n\n'
          '2\n00:00:02,500 --> 00:00:03,000\n',
      dispatched: ['Hallo\nWelt'],
      expected:
          '1\n00:00:01,000 --> 00:00:02,000\ntranslated Hallo\nWelt\n\n'
          '2\n00:00:02,500 --> 00:00:03,000\n',
    ),
    (
      label: 'WebVTT',
      fileName: 'captions.vtt',
      source:
          'WEBVTT - Demo\nKind: captions\nLanguage: en\n\n'
          'intro\n'
          '00:00:01.000 --> 00:00:02.000 align:start position:10%\n'
          'Hello\n\n'
          'second\n'
          '00:00:02.100 --> 00:00:03.000 line:90%\n'
          'Next cue\n',
      dispatched: ['Hello', 'Next cue'],
      expected:
          'WEBVTT - Demo\nKind: captions\nLanguage: en\n\n'
          'intro\n'
          '00:00:01.000 --> 00:00:02.000 align:start position:10%\n'
          'translated Hello\n\n'
          'second\n'
          '00:00:02.100 --> 00:00:03.000 line:90%\n'
          'translated Next cue\n',
    ),
  ]) {
    testWidgets(
      '${fixture.label} translation preserves cue structure and sends only text',
      (tester) async {
        final authorization = await acceptSyntheticModel();
        final session = ModelSession()
          ..authorization = authorization
          ..registry.install(authorization)
          ..registry.activate(authorization.manifestDigest);
        session.grantRuntimeTranslationUse(DateTime.utc(2026, 1, 1));
        final dispatchedTexts = <String>[];
        var runtimeCalls = 0;
        messenger.setMockMethodCallHandler(runtimeChannel, (call) async {
          if (call.method == 'releaseResidentModel') return null;
          if (call.method == 'resourceObservation') {
            return normalResourceObservation();
          }
          if (call.method == 'cancel') return true;
          expect(call.method, 'translate');
          runtimeCalls++;
          final segments = call.arguments['segments'] as List;
          final texts = [
            for (final segment in segments)
              (segment as Map)['sourceText'] as String,
          ];
          dispatchedTexts.addAll(texts);
          return [
            for (final text in texts)
              Uint8List.fromList(utf8.encode('translated $text')),
          ];
        });
        messenger.setMockMethodCallHandler(textImportChannel, (call) async {
          if (call.method == 'takeSharedText') return null;
          if (call.method == 'audioTextEnabled') return false;
          expect(call.method, 'open');
          return {
            'name': fixture.fileName,
            'bytes': Uint8List.fromList(utf8.encode(fixture.source)),
          };
        });

        await pumpWorkspace(tester, session: session);
        final importSource = find.byKey(const ValueKey('import-source'));
        await tester.tap(importSource);
        await tester.pumpAndSettle();
        expect(
          tester
              .widget<TextField>(find.byKey(const ValueKey('source-text')))
              .controller!
              .text,
          fixture.source,
        );
        await tester.enterText(
          find.byKey(const ValueKey('source-language')),
          'de',
        );
        await tester.enterText(
          find.byKey(const ValueKey('target-language-0')),
          'ar',
        );
        await tester.pumpAndSettle();

        expect(
          tester.widget<IconButton>(translateButton()).onPressed,
          isNotNull,
        );
        await tester.ensureVisible(translateButton());
        await tester.tap(translateButton());
        await tester.pumpAndSettle();

        expect(dispatchedTexts, fixture.dispatched);
        expect(runtimeCalls, 1);
        expect(
          tester
              .widget<TextField>(
                find.byKey(const ValueKey('translation-text-0')),
              )
              .controller!
              .text,
          fixture.expected,
        );
      },
      variant: const TargetPlatformVariant({TargetPlatform.android}),
    );
  }
}

// Two prompts fit in 1 MiB, but three do not after JSON escaping.
final class _LargePrompting implements TranslationPrompting {
  @override
  List<String> get stopStrings => const [];
  @override
  bool acceptsLanguagePair(String sourceLanguage, String targetLanguage) =>
      true;
  @override
  String parse(String output) => output;
  @override
  String Function(String text) prepare({
    required String sourceLanguage,
    required String targetLanguage,
    String? form,
    String? context,
    List<PromptTerm> glossary = const [],
    List<PromptExchange> history = const [],
  }) =>
      (text) => '\u0001' * 60000 + text;
}
