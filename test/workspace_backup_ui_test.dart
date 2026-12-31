import 'dart:async';

import 'package:file_selector_platform_interface/file_selector_platform_interface.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kotoha/l10n/app_localizations_en.dart';
import 'package:kotoha/main.dart';
import 'package:kotoha/text_document_picker.dart';
import 'package:kotoha/workspace.dart';
import 'package:kotoha/workspace_backup_service.dart';
import 'package:sodium/sodium_sumo.dart';

const _profile = (id: 'test-backup', passes: 2, memoryBytes: 1048576);
const _limits = (
  profile: _profile,
  maxPasswordBytes: 64,
  maxAssociatedDataBytes: 2048,
  maxCombinedBytes: 32 * 1024,
);
const _capabilities = 1;
const _passphrase = 'test-backup-passphrase-1';
const _wrongPassphrase = 'wrong-backup-passphrase-2';
const _textImportChannel = MethodChannel('org.kotoha/text_import');

class _BackupSelector extends FileSelectorPlatform {
  XFile? input;
  FileSaveLocation? saveResult;
  int saveCalls = 0;

  @override
  Future<XFile?> openFile({
    List<XTypeGroup>? acceptedTypeGroups,
    String? initialDirectory,
    String? confirmButtonText,
  }) async => input;

  @override
  Future<FileSaveLocation?> getSaveLocation({
    List<XTypeGroup>? acceptedTypeGroups,
    String? initialDirectory,
    String? suggestedName,
    SaveDialogOptions options = const SaveDialogOptions(),
  }) async {
    saveCalls++;
    return saveResult;
  }
}

class _BackupFile extends XFile {
  _BackupFile(this._bytes) : super('/not-stored/workspace.kotoha-backup');

  final Uint8List _bytes;

  @override
  Future<int> length() async => _bytes.length;

  @override
  Stream<Uint8List> openRead([int? start, int? end]) async* {
    yield _bytes;
  }
}

class _BackupWriter {
  final writes = <(String, Uint8List, bool)>[];
  Object? failure;

  Future<void> write(
    String path,
    Stream<Uint8List> envelope,
    bool replaceExisting,
  ) async {
    final collected = <int>[];
    await for (final chunk in envelope) {
      collected.addAll(chunk);
    }
    writes.add((path, Uint8List.fromList(collected), replaceExisting));
    final error = failure;
    if (error != null) throw error;
  }
}

class _BlockingBackupService implements WorkspaceBackupService {
  int sealCalls = 0;
  Completer<Stream<Uint8List>?> sealGate = Completer<Stream<Uint8List>?>();
  Object? sealError;
  int restoreCalls = 0;

  @override
  Future<bool> probeReady() async => true;

  @override
  Future<Stream<Uint8List>?> sealEnvelope(
    TextWorkspaceDraft draft,
    String passphrase,
  ) async {
    sealCalls++;
    final error = sealError;
    if (error != null) throw error;
    return sealGate.future;
  }

  @override
  Future<TextWorkspaceDraft?> restoreEnvelope(
    Stream<List<int>> envelope,
    String passphrase,
  ) async {
    restoreCalls++;
    return null;
  }
}

class _UnavailableBackupService implements WorkspaceBackupService {
  @override
  Future<bool> probeReady() async => false;

  @override
  Future<Stream<Uint8List>?> sealEnvelope(
    TextWorkspaceDraft draft,
    String passphrase,
  ) async => null;

  @override
  Future<TextWorkspaceDraft?> restoreEnvelope(
    Stream<List<int>> envelope,
    String passphrase,
  ) async => null;
}

Future<void> _notifySharedText(WidgetTester tester) async {
  unawaited(
    tester.binding.defaultBinaryMessenger.handlePlatformMessage(
      _textImportChannel.name,
      _textImportChannel.codec.encodeMethodCall(
        const MethodCall('sharedTextAvailable'),
      ),
      (_) {},
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _pumpBackup(
  WidgetTester tester,
  _BackupSelector selector,
  _BackupWriter writer,
  WorkspaceBackupService? service,
) async {
  tester.view.physicalSize = const Size(1200, 2000);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    KotohaApp(backupService: service, exportBackup: writer.write),
  );
  await tester.pumpAndSettle();
}

String _textOf(WidgetTester tester, String key) =>
    tester.widget<TextField>(find.byKey(ValueKey(key))).controller!.text;

Future<void> _fillWorkspace(WidgetTester tester) async {
  await tester.enterText(find.byKey(const ValueKey('source-language')), 'ja');
  await tester.enterText(
    find.byKey(const ValueKey('source-text')),
    'hello-backup\nworld',
  );
  await tester.enterText(find.byKey(const ValueKey('target-language-0')), 'en');
  await tester.enterText(
    find.byKey(const ValueKey('translation-text-0')),
    'hello-en',
  );
  final addTranslation = find.text('Add translation');
  await tester.scrollUntilVisible(
    addTranslation,
    300,
    scrollable: find.byType(Scrollable).first,
  );
  await tester.tap(addTranslation);
  await tester.pumpAndSettle();
  await tester.enterText(find.byKey(const ValueKey('target-language-1')), 'fr');
  await tester.enterText(
    find.byKey(const ValueKey('translation-text-1')),
    'bonjour-fr 🌏',
  );
}

Future<void> _exportWithPassphrase(
  WidgetTester tester,
  _BackupSelector selector,
  String passphrase,
) async {
  selector.saveResult = FileSaveLocation('/not-stored/workspace.kotoha-backup');
  await tester.ensureVisible(find.byKey(const ValueKey('export-backup')));
  await tester.tap(find.byKey(const ValueKey('export-backup')));
  await tester.pumpAndSettle();
  expect(find.text(AppLocalizationsEn().backupPassphraseTitle), findsOneWidget);
  await tester.enterText(
    find.byKey(const ValueKey('backup-passphrase-field')),
    passphrase,
  );
  await tester.tap(find.byKey(const ValueKey('backup-passphrase-confirm')));
  await tester.pumpAndSettle();
}

Future<void> _restoreWithPassphrase(
  WidgetTester tester,
  String passphrase, {
  bool confirmReplace = false,
}) async {
  await tester.ensureVisible(find.byKey(const ValueKey('restore-backup')));
  await tester.tap(find.byKey(const ValueKey('restore-backup')));
  await tester.pumpAndSettle();
  expect(find.text(AppLocalizationsEn().backupPassphraseTitle), findsOneWidget);
  await tester.enterText(
    find.byKey(const ValueKey('backup-passphrase-field')),
    passphrase,
  );
  await tester.tap(find.byKey(const ValueKey('backup-passphrase-confirm')));
  await tester.pumpAndSettle();
  if (confirmReplace) {
    await tester.tap(find.byKey(const ValueKey('restore-workspace-confirm')));
    await tester.pumpAndSettle();
  }
}

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  late FileSelectorPlatform original;
  late _BackupSelector selector;
  late SodiumSumo sodium;
  late WorkspaceBackupService service;

  setUpAll(() async {
    sodium = await SodiumSumoInit.init();
    service = SodiumWorkspaceBackupService(
      sodium: sodium,
      local: _limits,
      workspaceCapabilities: _capabilities,
    );
  });

  setUp(() {
    original = FileSelectorPlatform.instance;
    selector = _BackupSelector();
    FileSelectorPlatform.instance = selector;
    binding.platformDispatcher.localesTestValue = const [Locale('en')];
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
  });

  tearDown(() {
    FileSelectorPlatform.instance = original;
    debugDefaultTargetPlatformOverride = null;
    binding.platformDispatcher.clearLocalesTestValue();
  });

  test('production backup resolves and round-trips a small draft', () async {
    final production = openProductionWorkspaceBackupService();
    expect(production, isNotNull);
    final draft = TextWorkspaceDraft(
      sourceLanguage: 'ja',
      sourceText: 'こんにちは',
      translations: const [
        ManualTranslationDraft(
          targetLanguage: 'en',
          text: 'Hello',
          needsReview: false,
        ),
      ],
    );
    final envelope = (await production!.sealEnvelope(draft, _passphrase))!;
    final envelopeBytes = <int>[];
    await for (final chunk in envelope) {
      envelopeBytes.addAll(chunk);
    }
    final restored = (await production.restoreEnvelope(
      Stream.fromIterable([envelopeBytes]),
      _passphrase,
    ))!;
    expect(restored.sourceLanguage, 'ja');
    expect(restored.sourceText, 'こんにちは');
    expect(restored.translations.length, 1);
    expect(restored.translations.single.targetLanguage, 'en');
    expect(restored.translations.single.text, 'Hello');
    expect(restored.translations.single.needsReview, isFalse);
  });

  test('service round-trips translations and review flags', () async {
    final draft = TextWorkspaceDraft(
      sourceLanguage: 'ja',
      sourceText: 'こんにちは🌏',
      translations: [
        ManualTranslationDraft(
          targetLanguage: 'ar',
          text: 'مرحبا',
          needsReview: false,
        ),
        ManualTranslationDraft(
          targetLanguage: 'fr',
          text: 'Salut',
          needsReview: true,
        ),
      ],
    );
    final envelope = (await service.sealEnvelope(draft, _passphrase))!;
    // The sealed envelope is a single-subscription stream: buffer it once
    // and give every restore a fresh stream over the same bytes, so each
    // assertion (including the wrong-passphrase one) really opens it.
    final envelopeBytes = <int>[];
    await for (final chunk in envelope) {
      envelopeBytes.addAll(chunk);
    }
    final restored = (await service.restoreEnvelope(
      Stream.fromIterable([envelopeBytes]),
      _passphrase,
    ))!;
    expect(restored.sourceLanguage, draft.sourceLanguage);
    expect(restored.sourceText, draft.sourceText);
    expect(restored.translations.length, 2);
    for (var i = 0; i < 2; i++) {
      expect(
        restored.translations[i].targetLanguage,
        draft.translations[i].targetLanguage,
      );
      expect(restored.translations[i].text, draft.translations[i].text);
      expect(
        restored.translations[i].needsReview,
        draft.translations[i].needsReview,
      );
    }
    expect(
      await service.restoreEnvelope(
        Stream.fromIterable([envelopeBytes]),
        _wrongPassphrase,
      ),
      isNull,
    );
  });

  test(
    'backup picker accepts envelopes beyond the text import bound',
    () async {
      // Production exports of near-limit drafts exceed maxTextImportBytes;
      // the picker must accept them while still rejecting oversized files.
      selector.input = _BackupFile(
        Uint8List.fromList(List<int>.filled(maxTextImportBytes + 1, 0)),
      );
      expect(await pickBackupEnvelope(), isNotNull);
      selector.input = _BackupFile(
        Uint8List.fromList(
          List<int>.filled(maxProductionBackupEnvelopeBytes + 1, 0),
        ),
      );
      expect(() => pickBackupEnvelope(), throwsA(isA<TextDocumentTooLarge>()));
    },
  );

  testWidgets('null service resolves to production backup actions', (
    tester,
  ) async {
    final writer = _BackupWriter();
    await _pumpBackup(tester, selector, writer, null);
    expect(find.byKey(const ValueKey('export-backup')), findsOneWidget);
    expect(find.byKey(const ValueKey('restore-backup')), findsOneWidget);
    expect(find.byKey(const ValueKey('source-text')), findsOneWidget);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('share survives a canceled encrypted backup picker', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    final picker = Completer<Object?>();
    var sharedTextCalls = 0;
    Future<Object?> Function() sharedTextReply = () async => null;
    binding.defaultBinaryMessenger.setMockMethodCallHandler(
      _textImportChannel,
      (call) async {
        if (call.method == 'audioTextEnabled') return false;
        if (call.method == 'openBackup') {
          expect(call.arguments, {
            'maxBytes': maxProductionBackupEnvelopeBytes,
          });
          return picker.future;
        }
        if (call.method == 'takeSharedText') {
          sharedTextCalls++;
          return sharedTextReply();
        }
        throw StateError('Unexpected text-import call: ${call.method}');
      },
    );
    addTearDown(() {
      binding.defaultBinaryMessenger.setMockMethodCallHandler(
        _textImportChannel,
        null,
      );
    });
    final writer = _BackupWriter();
    await _pumpBackup(tester, selector, writer, service);
    tester.view.physicalSize = const Size(1200, 2800);
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('source-text')),
      'keep current source',
    );
    await tester.pumpAndSettle();
    final initialSharedTextCalls = sharedTextCalls;
    await tester.ensureVisible(find.byKey(const ValueKey('restore-backup')));
    final restoreButton = find.byKey(const ValueKey('restore-backup'));
    expect(tester.widget<OutlinedButton>(restoreButton).enabled, isTrue);
    await tester.tap(restoreButton);
    await tester.pumpAndSettle();
    expect(tester.widget<OutlinedButton>(restoreButton).enabled, isFalse);

    sharedTextReply = () async => {'text': 'shared source'};
    await _notifySharedText(tester);
    expect(sharedTextCalls, initialSharedTextCalls + 1);
    expect(find.byType(AlertDialog), findsNothing);

    picker.complete(null);
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsOneWidget);
    expect(_textOf(tester, 'source-text'), 'keep current source');
    await tester.tap(find.text('Replace'));
    await tester.pumpAndSettle();
    expect(_textOf(tester, 'source-text'), 'shared source');
    expect(sharedTextCalls, initialSharedTextCalls + 1);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('seal and restore round-trips source and translations', (
    tester,
  ) async {
    final writer = _BackupWriter();
    await _pumpBackup(tester, selector, writer, service);
    expect(find.byKey(const ValueKey('export-backup')), findsOneWidget);
    expect(find.byKey(const ValueKey('restore-backup')), findsOneWidget);
    await _fillWorkspace(tester);
    await _exportWithPassphrase(tester, selector, _passphrase);
    expect(writer.writes, hasLength(1));
    final sealed = writer.writes.single.$2;
    // The stored file is the authenticated envelope, not the text export.
    expect(String.fromCharCodes(sealed.sublist(0, 13)), 'KOTOHA-BACKUP');
    expect(
      String.fromCharCodes(sealed),
      isNot(contains('Kotoha workspace export')),
    );
    expect(
      find.text(AppLocalizationsEn().exportedBackupNotice),
      findsOneWidget,
    );

    // Replace the workspace so restore has something to overwrite.
    await tester.enterText(
      find.byKey(const ValueKey('source-text')),
      'changed-after-export',
    );
    selector.input = _BackupFile(sealed);
    await _restoreWithPassphrase(tester, _passphrase, confirmReplace: true);
    expect(_textOf(tester, 'source-language'), 'ja');
    expect(_textOf(tester, 'source-text'), 'hello-backup\nworld');
    expect(_textOf(tester, 'target-language-0'), 'en');
    expect(_textOf(tester, 'translation-text-0'), 'hello-en');
    expect(_textOf(tester, 'target-language-1'), 'fr');
    expect(_textOf(tester, 'translation-text-1'), 'bonjour-fr 🌏');
    expect(
      find.text(AppLocalizationsEn().restoredBackupNotice),
      findsOneWidget,
    );
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('wrong passphrase rejects and leaves the workspace untouched', (
    tester,
  ) async {
    final writer = _BackupWriter();
    await _pumpBackup(tester, selector, writer, service);
    await _fillWorkspace(tester);
    await _exportWithPassphrase(tester, selector, _passphrase);
    final sealed = writer.writes.single.$2;
    await tester.enterText(
      find.byKey(const ValueKey('source-text')),
      'local-edits',
    );
    selector.input = _BackupFile(sealed);
    await _restoreWithPassphrase(tester, _wrongPassphrase);
    expect(
      find.text(AppLocalizationsEn().restoreBackupFailureNotice),
      findsOneWidget,
    );
    expect(_textOf(tester, 'source-text'), 'local-edits');
    expect(_textOf(tester, 'translation-text-0'), 'hello-en');
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('malformed candidate rejects and leaves workspace untouched', (
    tester,
  ) async {
    final writer = _BackupWriter();
    await _pumpBackup(tester, selector, writer, service);
    await _fillWorkspace(tester);
    await _exportWithPassphrase(tester, selector, _passphrase);
    final sealed = writer.writes.single.$2;
    await tester.enterText(
      find.byKey(const ValueKey('source-text')),
      'local-edits',
    );
    selector.input = _BackupFile(sealed.sublist(0, sealed.length ~/ 2));
    await _restoreWithPassphrase(tester, _passphrase);
    expect(
      find.text(AppLocalizationsEn().restoreBackupFailureNotice),
      findsOneWidget,
    );
    expect(_textOf(tester, 'source-text'), 'local-edits');
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('empty workspace backup reports empty without a passphrase', (
    tester,
  ) async {
    final writer = _BackupWriter();
    await _pumpBackup(tester, selector, writer, service);
    await tester.ensureVisible(find.byKey(const ValueKey('export-backup')));
    await tester.tap(find.byKey(const ValueKey('export-backup')));
    await tester.pump();
    expect(
      find.text(AppLocalizationsEn().emptyBackupExportNotice),
      findsOneWidget,
    );
    expect(writer.writes, isEmpty);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('unavailable provider disables backup with a distinct notice', (
    tester,
  ) async {
    final writer = _BackupWriter();
    await _pumpBackup(tester, selector, writer, _UnavailableBackupService());
    await tester.pumpAndSettle();
    final exportButton = tester.widget<OutlinedButton>(
      find.byKey(const ValueKey('export-backup')),
    );
    final restoreButton = tester.widget<OutlinedButton>(
      find.byKey(const ValueKey('restore-backup')),
    );
    expect(exportButton.enabled, isFalse);
    expect(restoreButton.enabled, isFalse);
    expect(
      find.byKey(const ValueKey('backup-unavailable-notice')),
      findsOneWidget,
    );
    expect(
      find.text(AppLocalizationsEn().backupUnavailableNotice),
      findsOneWidget,
    );
    expect(
      find.text(AppLocalizationsEn().restoreBackupFailureNotice),
      findsNothing,
    );
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('in-flight export owns backup controls until seal resolves', (
    tester,
  ) async {
    final writer = _BackupWriter();
    final blocking = _BlockingBackupService();
    await _pumpBackup(tester, selector, writer, blocking);
    await _fillWorkspace(tester);
    selector.saveResult = FileSaveLocation(
      '/not-stored/workspace.kotoha-backup',
    );
    await tester.ensureVisible(find.byKey(const ValueKey('export-backup')));
    await tester.tap(find.byKey(const ValueKey('export-backup')));
    await tester.pumpAndSettle();
    expect(
      find.text(AppLocalizationsEn().backupPassphraseTitle),
      findsOneWidget,
    );
    await tester.enterText(
      find.byKey(const ValueKey('backup-passphrase-field')),
      _passphrase,
    );
    expect(
      tester.testTextInput.setClientArgs!['enableIMEPersonalizedLearning'],
      isFalse,
    );
    await tester.tap(find.byKey(const ValueKey('backup-passphrase-confirm')));
    await tester.pumpAndSettle();
    expect(blocking.sealCalls, 1);
    // Both buttons stay disabled while the seal is pending.
    expect(
      tester
          .widget<OutlinedButton>(find.byKey(const ValueKey('export-backup')))
          .enabled,
      isFalse,
    );
    expect(
      tester
          .widget<OutlinedButton>(find.byKey(const ValueKey('restore-backup')))
          .enabled,
      isFalse,
    );
    // Second attempts must not start another operation: no new seal call
    // and no second passphrase dialog.
    await tester.tap(
      find.byKey(const ValueKey('export-backup')),
      warnIfMissed: false,
    );
    await tester.tap(
      find.byKey(const ValueKey('restore-backup')),
      warnIfMissed: false,
    );
    await tester.pumpAndSettle();
    expect(blocking.sealCalls, 1);
    expect(find.text(AppLocalizationsEn().backupPassphraseTitle), findsNothing);
    blocking.sealGate.complete(
      Stream<Uint8List>.value(Uint8List.fromList([1, 2, 3])),
    );
    await tester.pumpAndSettle();
    expect(writer.writes, hasLength(1));
    expect(
      tester
          .widget<OutlinedButton>(find.byKey(const ValueKey('export-backup')))
          .enabled,
      isTrue,
    );
    expect(
      tester
          .widget<OutlinedButton>(find.byKey(const ValueKey('restore-backup')))
          .enabled,
      isTrue,
    );
    expect(
      find.text(AppLocalizationsEn().exportedBackupNotice),
      findsOneWidget,
    );
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('failed seal releases backup controls with a failure notice', (
    tester,
  ) async {
    final writer = _BackupWriter();
    final blocking = _BlockingBackupService()
      ..sealError = const FormatException('seal failed');
    await _pumpBackup(tester, selector, writer, blocking);
    await _fillWorkspace(tester);
    selector.saveResult = FileSaveLocation(
      '/not-stored/workspace.kotoha-backup',
    );
    await tester.ensureVisible(find.byKey(const ValueKey('export-backup')));
    await tester.tap(find.byKey(const ValueKey('export-backup')));
    await tester.pumpAndSettle();
    expect(
      find.text(AppLocalizationsEn().backupPassphraseTitle),
      findsOneWidget,
    );
    await tester.enterText(
      find.byKey(const ValueKey('backup-passphrase-field')),
      _passphrase,
    );
    await tester.tap(find.byKey(const ValueKey('backup-passphrase-confirm')));
    await tester.pumpAndSettle();
    expect(blocking.sealCalls, 1);
    expect(writer.writes, isEmpty);
    expect(
      find.text(AppLocalizationsEn().backupExportFailureNotice),
      findsOneWidget,
    );
    expect(
      tester
          .widget<OutlinedButton>(find.byKey(const ValueKey('export-backup')))
          .enabled,
      isTrue,
    );
    expect(
      tester
          .widget<OutlinedButton>(find.byKey(const ValueKey('restore-backup')))
          .enabled,
      isTrue,
    );
    debugDefaultTargetPlatformOverride = null;
  });
}
