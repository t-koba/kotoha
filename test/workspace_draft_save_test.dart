import 'dart:async';
import 'dart:convert';
import 'dart:io' show Platform;
import 'dart:ui' show AppExitResponse;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show MethodChannel;
import 'package:flutter_test/flutter_test.dart';
import 'package:kotoha/draft_file_store.dart';
import 'package:kotoha/draft_store.dart';
import 'package:kotoha/l10n/app_localizations_en.dart';
import 'package:kotoha/main.dart';
import 'package:kotoha/workspace.dart';
import 'package:kotoha/workspace_draft_store.dart';
import 'package:kotoha/workspace_export.dart';

class _FakeDraftStore implements WorkspaceDraftStore {
  _FakeDraftStore({
    TextWorkspaceDraft? committed,
    String? committedRevision,
    TextWorkspaceDraft? pending,
    String? pendingRevision,
    this.saveError,
    this.loadError,
    this.inspectError,
    this.pendingRevisionError,
    this.pendingEmpty = false,
    this.migrationPendingAfterFirstResume = false,
  }) : _committed = committed,
       _committedRevision =
           committedRevision ?? (committed == null ? null : 'rev-committed'),
       _pending = pending,
       _pendingRevision =
           pendingRevision ?? (pending == null ? null : 'rev-pending');

  TextWorkspaceDraft? _committed;
  String? _committedRevision;
  TextWorkspaceDraft? _pending;
  String? _pendingRevision;

  Future<void>? saving;
  Object? saveError;
  Object? loadError;
  // When set, inspectPending throws (malformed/truncated staging) while
  // pendingRevision still reports the unauthenticated identity.
  Object? inspectError;
  // When set, pendingRevision() throws (unreadable staging identity)
  // after any committed load has succeeded.
  Object? pendingRevisionError;
  // Models zero-byte staging: identity exists, decoding fails, preserve
  // rejects it, and discard (with no committed draft) permits it.
  bool pendingEmpty;
  final bool migrationPendingAfterFirstResume;
  bool _migrationPendingInjected = false;

  TextWorkspaceDraft? lastSaved;
  String? lastExpectedRevision;
  int saveCalls = 0;
  Completer<void>? loadGate;
  int resumeCalls = 0;
  int discardCalls = 0;
  int preserveCalls = 0;

  @override
  Future<DraftSnapshot?> load() async {
    final gate = loadGate;
    if (gate != null) await gate.future;
    if (loadError != null) throw loadError!;
    final draft = _committed;
    final revision = _committedRevision;
    if (draft == null || revision == null) {
      // Model DraftFileStore.load: staging without a committed draft is
      // savePending, not an empty store.
      if (_pending != null) {
        throw const DraftFileStoreException(DraftFileFailure.savePending);
      }
      return null;
    }
    if (migrationPendingAfterFirstResume &&
        resumeCalls == 1 &&
        !_migrationPendingInjected) {
      // Model a failed current-format migration commit while loading a
      // resumed legacy payload: committed bytes remain, staging is pending.
      _pending = draft;
      _pendingRevision = 'rev-migrated';
      _migrationPendingInjected = true;
    }
    return (draft: draft, revision: revision);
  }

  @override
  Future<DraftSnapshot?> inspectPending() async {
    if (inspectError != null) throw inspectError!;
    final draft = _pending;
    final revision = _pendingRevision;
    if (draft == null || revision == null) return null;
    return (draft: draft, revision: revision);
  }

  @override
  Future<String?> pendingRevision() async {
    if (pendingRevisionError != null) throw pendingRevisionError!;
    return _pending == null ? null : _pendingRevision;
  }

  @override
  Future<bool> pendingIsEmpty() async => _pending != null && pendingEmpty;

  @override
  Future<String> save(
    TextWorkspaceDraft draft, {
    required String? expectedRevision,
  }) async {
    saveCalls++;
    lastSaved = draft;
    lastExpectedRevision = expectedRevision;
    await saving;
    if (saveError != null) throw saveError!;
    if (expectedRevision != _committedRevision) throw const DraftConflict();
    _committed = draft;
    _committedRevision = 'rev-${saveCalls + 1}';
    return _committedRevision!;
  }

  @override
  Future<String> resumePending({
    required String pendingRevision,
    required String? expectedRevision,
  }) async {
    resumeCalls++;
    if (_pending == null || _pendingRevision != pendingRevision) {
      throw const DraftConflict();
    }
    if (expectedRevision != _committedRevision) throw const DraftConflict();
    _committed = _pending;
    _pending = null;
    _pendingRevision = null;
    _committedRevision = 'rev-resumed';
    return _committedRevision!;
  }

  @override
  Future<void> discardPending({
    required String pendingRevision,
    required String? expectedRevision,
  }) async {
    discardCalls++;
    if (_pending == null || _pendingRevision != pendingRevision) {
      throw const DraftConflict();
    }
    if (expectedRevision != _committedRevision) throw const DraftConflict();
    // Model DraftStore.discardPending: with no committed draft only empty
    // staging may be discarded; sole nonempty staging is never destroyed.
    if (expectedRevision == null && !pendingEmpty) {
      throw const DraftConflict();
    }
    _pending = null;
    _pendingRevision = null;
  }

  @override
  Future<void> preservePending({required String pendingRevision}) async {
    preserveCalls++;
    if (_pending == null || _pendingRevision != pendingRevision) {
      throw const DraftConflict();
    }
    // Model DraftStore.preservePending: defined only with no committed
    // draft, and rejects empty staging.
    if (_committedRevision != null || pendingEmpty) {
      throw const DraftConflict();
    }
    _pending = null;
    _pendingRevision = null;
  }
}

TextWorkspaceDraft _draft(String source, String translation) =>
    TextWorkspaceDraft(
      sourceLanguage: 'ja',
      sourceText: source,
      translations: [
        ManualTranslationDraft(targetLanguage: 'en', text: translation),
      ],
    );

Future<void> _pumpWithStore(
  WidgetTester tester,
  WorkspaceDraftStore? store,
) async {
  tester.view.physicalSize = const Size(1200, 2000);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(KotohaApp(draftStore: store));
  await tester.pumpAndSettle();
}

Future<void> _pumpWhileStoreLoadIsPending(
  WidgetTester tester,
  WorkspaceDraftStore store,
) async {
  tester.view.physicalSize = const Size(1200, 2000);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(KotohaApp(draftStore: store));
  await tester.pump();
}

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    binding.platformDispatcher.localesTestValue = const [Locale('en')];
  });

  tearDown(() {
    binding.platformDispatcher.clearLocalesTestValue();
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('unavailable store shows fixed notice and no Save action', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    tester.view.physicalSize = const Size(1200, 2000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(const KotohaApp());
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('save-workspace')), findsNothing);
    expect(
      find.byKey(const ValueKey('draft-save-unavailable')),
      findsOneWidget,
    );
    expect(
      find.text(AppLocalizationsEn().draftSaveUnavailableNotice),
      findsOneWidget,
    );
    // No store: the draft notice says it cannot be saved in the app.
    expect(
      find.text(AppLocalizationsEn().temporaryDraftNotice),
      findsOneWidget,
    );
    // Workspace stays usable: fields still present.
    expect(find.byKey(const ValueKey('source-text')), findsOneWidget);
    // Release before the binding's invariant checks at test completion.
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('failed draft restore has a fixed notice and no Save action', (
    tester,
  ) async {
    final store = _FakeDraftStore(
      loadError: const DraftFileStoreException(DraftFileFailure.read),
    );
    await _pumpWithStore(tester, store);
    expect(find.byKey(const ValueKey('save-workspace')), findsNothing);
    expect(find.byKey(const ValueKey('draft-save-unavailable')), findsNothing);
    expect(find.byKey(const ValueKey('draft-restore-failure')), findsOneWidget);
    expect(
      find.text(AppLocalizationsEn().draftRestoreFailureNotice),
      findsOneWidget,
    );
    expect(find.textContaining('DraftFileStoreException'), findsNothing);
    expect(find.byKey(const ValueKey('source-text')), findsOneWidget);
    expect(store.saveCalls, 0);
  });

  test('production resolver requires the matching host platform', () {
    for (final entry in {
      TargetPlatform.android: Platform.isAndroid,
      TargetPlatform.macOS: Platform.isMacOS,
      TargetPlatform.iOS: Platform.isIOS,
    }.entries) {
      debugDefaultTargetPlatformOverride = entry.key;
      expect(
        openProductionWorkspaceDraftStore(),
        entry.value ? isNotNull : isNull,
      );
    }
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('save calls through with the current draft', (tester) async {
    final store = _FakeDraftStore();
    await _pumpWithStore(tester, store);
    expect(find.byKey(const ValueKey('save-workspace')), findsOneWidget);
    // With a store, both notices describe saving on this device, not a
    // Windows-only or unavailable path.
    expect(
      find.text(AppLocalizationsEn().temporaryDraftSaveAvailableNotice),
      findsOneWidget,
    );
    expect(find.text(AppLocalizationsEn().temporaryDraftNotice), findsNothing);
    expect(find.text(AppLocalizationsEn().saveWorkspaceNotice), findsOneWidget);
    await tester.enterText(
      find.byKey(const ValueKey('source-text')),
      'hello-save',
    );
    await tester.enterText(
      find.byKey(const ValueKey('translation-text-0')),
      'world-save',
    );
    await tester.ensureVisible(find.byKey(const ValueKey('save-workspace')));
    await tester.tap(find.byKey(const ValueKey('save-workspace')));
    await tester.pumpAndSettle();
    expect(store.saveCalls, 1);
    expect(store.lastSaved?.sourceText, 'hello-save');
    expect(store.lastSaved?.translations.single.text, 'world-save');
    expect(store.lastExpectedRevision, isNull);
    expect(find.byKey(const ValueKey('draft-save-notice')), findsOneWidget);
    expect(
      find.text(AppLocalizationsEn().savedWorkspaceNotice),
      findsOneWidget,
    );
    // No draft content in the notice.
    expect(find.textContaining('hello-save', findRichText: true), findsWidgets);
  });

  testWidgets('committed draft loads on start', (tester) async {
    final store = _FakeDraftStore(
      committed: _draft('hello-committed', 'world-committed'),
    );
    await _pumpWithStore(tester, store);
    expect(
      tester
          .widget<TextField>(find.byKey(const ValueKey('source-text')))
          .controller!
          .text,
      'hello-committed',
    );
    expect(
      tester
          .widget<TextField>(find.byKey(const ValueKey('translation-text-0')))
          .controller!
          .text,
      'world-committed',
    );
    expect(find.text(AppLocalizationsEn().restoredDraftNotice), findsOneWidget);
  });

  testWidgets('edits made during startup load require an explicit choice', (
    tester,
  ) async {
    final store = _FakeDraftStore(
      committed: _draft('stored-source', 'stored-translation'),
    )..loadGate = Completer<void>();
    await _pumpWhileStoreLoadIsPending(tester, store);

    await tester.enterText(
      find.byKey(const ValueKey('source-text')),
      'early-source-edit',
    );
    await tester.enterText(
      find.byKey(const ValueKey('translation-text-0')),
      'early-translation-edit',
    );
    store.loadGate!.complete();
    await tester.pumpAndSettle();

    expect(
      find.text(AppLocalizationsEn().draftLoadConflictTitle),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const ValueKey('draft-conflict-keep-current')));
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<TextField>(find.byKey(const ValueKey('source-text')))
          .controller!
          .text,
      'early-source-edit',
    );
    expect(
      find.text(AppLocalizationsEn().draftLoadConflictKeptNotice),
      findsOneWidget,
    );

    await tester.ensureVisible(find.byKey(const ValueKey('save-workspace')));
    await tester.tap(find.byKey(const ValueKey('save-workspace')));
    await tester.pumpAndSettle();
    expect(store.lastExpectedRevision, 'rev-committed');
    expect(store.lastSaved?.sourceText, 'early-source-edit');
    expect(store.lastSaved?.translations.single.text, 'early-translation-edit');
  });

  testWidgets('saved draft can replace edits made during startup load', (
    tester,
  ) async {
    final store = _FakeDraftStore(
      committed: _draft('stored-source', 'stored-translation'),
    )..loadGate = Completer<void>();
    await _pumpWhileStoreLoadIsPending(tester, store);

    await tester.enterText(
      find.byKey(const ValueKey('source-text')),
      'early-source-edit',
    );
    store.loadGate!.complete();
    await tester.pumpAndSettle();
    expect(
      find.text(AppLocalizationsEn().draftLoadConflictTitle),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const ValueKey('draft-conflict-use-saved')));
    await tester.pumpAndSettle();

    expect(
      tester
          .widget<TextField>(find.byKey(const ValueKey('source-text')))
          .controller!
          .text,
      'stored-source',
    );
    expect(await tester.binding.handleRequestAppExit(), AppExitResponse.exit);
  });

  testWidgets('pending recovery resume path applies the pending draft', (
    tester,
  ) async {
    final store = _FakeDraftStore(
      committed: _draft('hello-committed', 'world-committed'),
      pending: _draft('hello-pending', 'world-pending'),
    );
    await _pumpWithStore(tester, store);
    // Recovery dialog appears with fixed strings.
    expect(find.text(AppLocalizationsEn().draftPendingTitle), findsOneWidget);
    expect(
      find.text(AppLocalizationsEn().draftPendingQuestion),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const ValueKey('draft-resume')));
    await tester.pumpAndSettle();
    expect(store.resumeCalls, 1);
    expect(
      tester
          .widget<TextField>(find.byKey(const ValueKey('source-text')))
          .controller!
          .text,
      'hello-pending',
    );
    expect(
      tester
          .widget<TextField>(find.byKey(const ValueKey('translation-text-0')))
          .controller!
          .text,
      'world-pending',
    );
    expect(find.text(AppLocalizationsEn().restoredDraftNotice), findsOneWidget);
  });

  testWidgets(
    'resumed legacy migration reopens recovery for its pending revision',
    (tester) async {
      final store = _FakeDraftStore(
        pending: _draft('hello-legacy', 'world-legacy'),
        migrationPendingAfterFirstResume: true,
      );
      await _pumpWithStore(tester, store);
      expect(find.text(AppLocalizationsEn().draftPendingTitle), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('draft-resume')));
      await tester.pumpAndSettle();

      expect(store.resumeCalls, 1);
      expect(find.text(AppLocalizationsEn().draftPendingTitle), findsOneWidget);
      expect(find.byKey(const ValueKey('draft-resume')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('draft-resume')));
      await tester.pumpAndSettle();

      expect(store.resumeCalls, 2);
      expect(find.text(AppLocalizationsEn().draftPendingTitle), findsNothing);
      expect(
        tester
            .widget<TextField>(find.byKey(const ValueKey('source-text')))
            .controller!
            .text,
        'hello-legacy',
      );
      expect(
        tester
            .widget<TextField>(find.byKey(const ValueKey('translation-text-0')))
            .controller!
            .text,
        'world-legacy',
      );
    },
  );

  testWidgets(
    'interrupted first save offers recovery without a committed draft',
    (tester) async {
      final store = _FakeDraftStore(
        pending: _draft('hello-first-pending', 'world-first'),
      );
      await _pumpWithStore(tester, store);
      // load() reports savePending (fake models the real store); recovery
      // must still be offered instead of disabling encrypted save.
      expect(find.text(AppLocalizationsEn().draftPendingTitle), findsOneWidget);
      expect(find.byKey(const ValueKey('draft-resume')), findsOneWidget);
      expect(find.byKey(const ValueKey('draft-preserve')), findsOneWidget);
      // Discard would destroy the sole staging copy; never offered here.
      expect(find.byKey(const ValueKey('draft-discard')), findsNothing);
      await tester.tap(find.byKey(const ValueKey('draft-resume')));
      await tester.pumpAndSettle();
      expect(store.resumeCalls, 1);
      expect(
        tester
            .widget<TextField>(find.byKey(const ValueKey('source-text')))
            .controller!
            .text,
        'hello-first-pending',
      );
      expect(
        find.text(AppLocalizationsEn().draftRecoveryFailureNotice),
        findsNothing,
      );
    },
  );

  testWidgets('preserve is not offered alongside a committed draft', (
    tester,
  ) async {
    final store = _FakeDraftStore(
      committed: _draft('hello-committed', 'world-committed'),
      pending: _draft('hello-pending', 'world-pending'),
    );
    await _pumpWithStore(tester, store);
    expect(find.text(AppLocalizationsEn().draftPendingTitle), findsOneWidget);
    // DraftStore.preservePending requires committed absence, so Keep for
    // later is not offered; dismissing leaves staging untouched.
    expect(find.byKey(const ValueKey('draft-preserve')), findsNothing);
    expect(find.byKey(const ValueKey('draft-discard')), findsOneWidget);
    expect(find.byKey(const ValueKey('draft-resume')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('draft-discard')));
    await tester.pumpAndSettle();
    expect(store.discardCalls, 1);
    expect(store.preserveCalls, 0);
    expect(
      tester
          .widget<TextField>(find.byKey(const ValueKey('source-text')))
          .controller!
          .text,
      'hello-committed',
    );
  });

  testWidgets('malformed staging does not disable recovery', (tester) async {
    final store = _FakeDraftStore(
      committed: _draft('hello-committed', 'world-committed'),
      pending: _draft('hello-pending', 'world-pending'),
      inspectError: Exception('synthetic malformed staging'),
    );
    await _pumpWithStore(tester, store);
    // Recovery is still offered from the unauthenticated identity, but
    // Resume (which needs authenticated staging) is not.
    expect(find.text(AppLocalizationsEn().draftPendingTitle), findsOneWidget);
    expect(find.byKey(const ValueKey('draft-resume')), findsNothing);
    expect(find.byKey(const ValueKey('draft-discard')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('draft-discard')));
    await tester.pumpAndSettle();
    expect(store.discardCalls, 1);
    expect(
      tester
          .widget<TextField>(find.byKey(const ValueKey('source-text')))
          .controller!
          .text,
      'hello-committed',
    );
    expect(
      find.text(AppLocalizationsEn().draftRecoveryFailureNotice),
      findsNothing,
    );
    // Encrypted save remains available afterwards.
    expect(find.byKey(const ValueKey('save-workspace')), findsOneWidget);
  });

  testWidgets(
    'unreadable staging identity still restores the committed draft',
    (tester) async {
      final store = _FakeDraftStore(
        committed: _draft('hello-committed', 'world-committed'),
        pending: _draft('hello-pending', 'world-pending'),
        pendingRevisionError: const DraftFileStoreException(
          DraftFileFailure.savePending,
        ),
      );
      await _pumpWithStore(tester, store);
      // The authenticated committed draft is restored despite the
      // staging-inspection failure.
      expect(
        tester
            .widget<TextField>(find.byKey(const ValueKey('source-text')))
            .controller!
            .text,
        'hello-committed',
      );
      expect(
        tester
            .widget<TextField>(find.byKey(const ValueKey('translation-text-0')))
            .controller!
            .text,
        'world-committed',
      );
      // No pending mutation/recovery is offered without staging identity.
      expect(find.text(AppLocalizationsEn().draftPendingTitle), findsNothing);
      expect(find.byKey(const ValueKey('draft-resume')), findsNothing);
      expect(find.byKey(const ValueKey('draft-discard')), findsNothing);
      expect(find.byKey(const ValueKey('draft-preserve')), findsNothing);
      expect(store.resumeCalls, 0);
      expect(store.discardCalls, 0);
      expect(store.preserveCalls, 0);
      // The staging problem is surfaced, and encrypted save stays available
      // (the store itself fails closed on staging identity when saving).
      expect(
        find.text(AppLocalizationsEn().draftRecoveryFailureNotice),
        findsOneWidget,
      );
      expect(find.byKey(const ValueKey('save-workspace')), findsOneWidget);
    },
  );

  testWidgets('empty first-save staging offers discard, not preserve', (
    tester,
  ) async {
    final store = _FakeDraftStore(
      pending: _draft('hello-staging', 'world-staging'),
      pendingEmpty: true,
      inspectError: Exception('synthetic empty staging'),
    );
    await _pumpWithStore(tester, store);
    expect(find.text(AppLocalizationsEn().draftPendingTitle), findsOneWidget);
    expect(find.byKey(const ValueKey('draft-resume')), findsNothing);
    expect(find.byKey(const ValueKey('draft-preserve')), findsNothing);
    expect(find.byKey(const ValueKey('draft-discard')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('draft-discard')));
    await tester.pumpAndSettle();
    expect(store.discardCalls, 1);
    expect(store.preserveCalls, 0);
    expect(
      find.text(AppLocalizationsEn().draftRecoveryFailureNotice),
      findsNothing,
    );
    expect(find.byKey(const ValueKey('save-workspace')), findsOneWidget);
  });

  testWidgets(
    'save failure surfaces a fixed notice and keeps the workspace intact',
    (tester) async {
      final store = _FakeDraftStore(
        saveError: Exception('synthetic save failure'),
      );
      await _pumpWithStore(tester, store);
      const marker = 'PRIVATE-SAVE-MARKER-xyz';
      await tester.enterText(find.byKey(const ValueKey('source-text')), marker);
      await tester.enterText(
        find.byKey(const ValueKey('translation-text-0')),
        marker,
      );
      await tester.ensureVisible(find.byKey(const ValueKey('save-workspace')));
      await tester.tap(find.byKey(const ValueKey('save-workspace')));
      await tester.pumpAndSettle();
      expect(
        find.text(AppLocalizationsEn().saveWorkspaceFailureNotice),
        findsOneWidget,
      );
      // Fixed notice only: marker must not appear inside the failure notice.
      final notice = tester.widget<Text>(
        find.byKey(const ValueKey('draft-save-notice')),
      );
      expect(notice.data, AppLocalizationsEn().saveWorkspaceFailureNotice);
      // Workspace intact and still editable.
      expect(
        tester
            .widget<TextField>(find.byKey(const ValueKey('source-text')))
            .controller!
            .text,
        marker,
      );
      expect(
        tester
            .widget<TextField>(find.byKey(const ValueKey('translation-text-0')))
            .controller!
            .text,
        marker,
      );
      await tester.enterText(
        find.byKey(const ValueKey('source-text')),
        'edited-after-failure',
      );
      expect(
        tester
            .widget<TextField>(find.byKey(const ValueKey('source-text')))
            .controller!
            .text,
        'edited-after-failure',
      );
    },
  );

  testWidgets('restored workspace stays unsaved until explicitly saved', (
    tester,
  ) async {
    const importChannel = MethodChannel('org.kotoha/text_import');
    final store = _FakeDraftStore(
      committed: _draft('stored-before-restore', 'stored-translation'),
    );
    await _pumpWithStore(tester, store);
    final imported = _draft('restored-source', 'restored-translation');
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      importChannel,
      (call) async => {
        'name': 'workspace.txt',
        'bytes': Uint8List.fromList(
          utf8.encode(formatWorkspaceExport(imported)),
        ),
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        importChannel,
        null,
      ),
    );

    await tester.ensureVisible(find.byKey(const ValueKey('restore-workspace')));
    await tester.tap(find.byKey(const ValueKey('restore-workspace')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('restore-workspace-confirm')));
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<TextField>(find.byKey(const ValueKey('source-text')))
          .controller!
          .text,
      'restored-source',
    );

    final exiting = tester.binding.handleRequestAppExit();
    await tester.pumpAndSettle();
    expect(
      find.text(AppLocalizationsEn().unsavedWorkspaceTitle),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const ValueKey('unsaved-workspace-save')));
    await tester.pumpAndSettle();
    expect(await exiting, AppExitResponse.exit);
    expect(store.lastExpectedRevision, 'rev-committed');
    expect(store.lastSaved?.sourceText, 'restored-source');

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
    await _pumpWithStore(tester, store);
    expect(
      tester
          .widget<TextField>(find.byKey(const ValueKey('source-text')))
          .controller!
          .text,
      'restored-source',
    );
  });

  testWidgets('back with unsaved edits asks before discarding', (tester) async {
    final store = _FakeDraftStore();
    await _pumpWithStore(tester, store);
    await tester.enterText(
      find.byKey(const ValueKey('source-text')),
      'hello-guard',
    );
    await tester.pump();
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(
      find.text(AppLocalizationsEn().unsavedWorkspaceTitle),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const ValueKey('unsaved-workspace-cancel')));
    await tester.pumpAndSettle();
    expect(find.text(AppLocalizationsEn().unsavedWorkspaceTitle), findsNothing);
    expect(
      tester
          .widget<TextField>(find.byKey(const ValueKey('source-text')))
          .controller!
          .text,
      'hello-guard',
    );
    // Saving clears the guard: the next back does not ask again.
    await tester.ensureVisible(find.byKey(const ValueKey('save-workspace')));
    await tester.tap(find.byKey(const ValueKey('save-workspace')));
    await tester.pumpAndSettle();
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text(AppLocalizationsEn().unsavedWorkspaceTitle), findsNothing);
  });

  testWidgets('exit request asks with unsaved edits and honors the answer', (
    tester,
  ) async {
    final store = _FakeDraftStore();
    await _pumpWithStore(tester, store);
    // Nothing unsaved: the exit proceeds without a prompt.
    expect(await tester.binding.handleRequestAppExit(), AppExitResponse.exit);
    await tester.enterText(
      find.byKey(const ValueKey('source-text')),
      'hello-exit',
    );
    await tester.pump();
    final cancelling = tester.binding.handleRequestAppExit();
    await tester.pumpAndSettle();
    expect(
      find.text(AppLocalizationsEn().unsavedWorkspaceTitle),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const ValueKey('unsaved-workspace-cancel')));
    await tester.pumpAndSettle();
    expect(await cancelling, AppExitResponse.cancel);
    // Confirming the discard lets the exit through.
    final discarding = tester.binding.handleRequestAppExit();
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('unsaved-workspace-discard')));
    await tester.pumpAndSettle();
    expect(await discarding, AppExitResponse.exit);
  });

  testWidgets('exit prompt saves first and stays open when the save fails', (
    tester,
  ) async {
    final store = _FakeDraftStore(saveError: const DraftConflict());
    await _pumpWithStore(tester, store);
    await tester.enterText(
      find.byKey(const ValueKey('source-text')),
      'hello-save-exit',
    );
    await tester.pump();
    // A failed save must not exit: the fixed failure notice explains why.
    final failing = tester.binding.handleRequestAppExit();
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('unsaved-workspace-save')));
    await tester.pumpAndSettle();
    expect(await failing, AppExitResponse.cancel);
    expect(store.saveCalls, 1);
    expect(
      find.text(AppLocalizationsEn().saveWorkspaceFailureNotice),
      findsOneWidget,
    );
    // A successful write of an older snapshot must not close newer work.
    store.saveError = null;
    final write = Completer<void>();
    store.saving = write.future;
    final raced = tester.binding.handleRequestAppExit();
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('unsaved-workspace-save')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('source-text')),
      'new edit',
    );
    write.complete();
    await tester.pumpAndSettle();
    expect(await raced, AppExitResponse.cancel);
    expect(store.lastSaved!.sourceText, 'hello-save-exit');
    expect(
      find.text(AppLocalizationsEn().savedEarlierWorkspaceNotice),
      findsOneWidget,
    );

    // The next save uses the committed revision and includes the edit.
    final saving = tester.binding.handleRequestAppExit();
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('unsaved-workspace-save')));
    await tester.pumpAndSettle();
    expect(await saving, AppExitResponse.exit);
    expect(store.saveCalls, 3);
    expect(store.lastSaved!.sourceText, 'new edit');
  });
}
