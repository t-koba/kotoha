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

const _channel = MethodChannel('org.kotoha/text_import');

const _profile = (id: 'test-backup', passes: 2, memoryBytes: 1048576);
const _limits = (
  profile: _profile,
  maxPasswordBytes: 64,
  maxAssociatedDataBytes: 2048,
  maxCombinedBytes: 32 * 1024,
);
const _passphrase = 'test-backup-passphrase-1';
const _wrongPassphrase = 'wrong-backup-passphrase-2';

Future<Uint8List> _sealBytes(
  WorkspaceBackupService service,
  TextWorkspaceDraft draft,
  String passphrase,
) async {
  final envelope = (await service.sealEnvelope(draft, passphrase))!;
  final collected = <int>[];
  await for (final chunk in envelope) {
    collected.addAll(chunk as List<int>);
  }
  return Uint8List.fromList(collected);
}

String _textOf(WidgetTester tester, String key) =>
    tester.widget<TextField>(find.byKey(ValueKey(key))).controller!.text;

Future<void> _pumpMobile(
  WidgetTester tester,
  WorkspaceBackupService service,
) async {
  tester.view.physicalSize = const Size(1200, 2000);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(KotohaApp(backupService: service));
  await tester.pumpAndSettle();
}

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
}

Future<void> _exportWithPassphrase(
  WidgetTester tester,
  String passphrase,
) async {
  final export = find.byKey(const ValueKey('export-backup'));
  await tester.pumpAndSettle();
  await Scrollable.ensureVisible(tester.element(export), alignment: 0.5);
  await tester.pumpAndSettle();
  await tester.tap(export);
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
  final restoreButton = find.byKey(const ValueKey('restore-backup'));
  await tester.dragUntilVisible(
    restoreButton,
    find.byType(Scrollable).first,
    const Offset(0, -400),
  );
  await tester.pumpAndSettle();
  await tester.tap(restoreButton);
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
  late SodiumSumo sodium;
  late WorkspaceBackupService service;

  setUpAll(() async {
    sodium = await SodiumSumoInit.init();
    service = SodiumWorkspaceBackupService(
      sodium: sodium,
      local: _limits,
      workspaceCapabilities: 1,
    );
  });

  setUp(() {
    binding.platformDispatcher.localesTestValue = const [Locale('en')];
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
  });

  tearDown(() {
    binding.defaultBinaryMessenger.setMockMethodCallHandler(_channel, null);
    binding.platformDispatcher.clearLocalesTestValue();
    debugDefaultTargetPlatformOverride = null;
  });

  void mockChannel(Future<Object?> Function(MethodCall call) handler) {
    binding.defaultBinaryMessenger.setMockMethodCallHandler(_channel, handler);
  }

  test('pickBackupEnvelope streams openBackup bytes on Android', () async {
    final fixture = Uint8List.fromList([75, 79, 84, 79, 1, 2, 3]);
    mockChannel((call) async {
      expect(call.method, 'openBackup');
      expect(call.arguments, {'maxBytes': maxProductionBackupEnvelopeBytes});
      return {'name': 'workspace.kotoha-backup', 'bytes': fixture};
    });
    final envelope = await pickBackupEnvelope();
    expect(envelope, isNotNull);
    final collected = <int>[];
    await for (final chunk in envelope!) {
      collected.addAll(chunk);
    }
    expect(collected, fixture);
  });

  test('pickBackupEnvelope null means picker cancellation', () async {
    mockChannel((call) async {
      expect(call.method, 'openBackup');
      return null;
    });
    expect(await pickBackupEnvelope(), isNull);
  });

  test('pickBackupEnvelope too_large maps to TextDocumentTooLarge', () async {
    mockChannel((call) async {
      expect(call.method, 'openBackup');
      throw PlatformException(code: 'too_large');
    });
    expect(() => pickBackupEnvelope(), throwsA(isA<TextDocumentTooLarge>()));
  });

  test('saveMobileBackupEnvelope writes and returns true', () async {
    final bytes = Uint8List.fromList([1, 2, 3, 4]);
    var calls = 0;
    var capturedName = '';
    var capturedBytes = Uint8List(0);
    mockChannel((call) async {
      expect(call.method, 'createBackup');
      calls++;
      final args = call.arguments as Map;
      capturedName = args['name'] as String;
      capturedBytes = args['bytes'] as Uint8List;
      return {'name': capturedName};
    });
    expect(
      await saveMobileBackupEnvelope(bytes, 'workspace.kotoha-backup'),
      isTrue,
    );
    expect(calls, 1);
    expect(capturedName, 'workspace.kotoha-backup');
    expect(capturedBytes, bytes);
  });

  test('pickBackupEnvelope streams openBackup bytes on iOS', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    final fixture = Uint8List.fromList([75, 79, 84, 79, 1, 2, 3]);
    mockChannel((call) async {
      // iOS must take the mobile document flow, never the desktop FileSelector.
      expect(call.method, 'openBackup');
      expect(call.arguments, {'maxBytes': maxProductionBackupEnvelopeBytes});
      return {'name': 'workspace.kotoha-backup', 'bytes': fixture};
    });
    final envelope = await pickBackupEnvelope();
    expect(envelope, isNotNull);
    final collected = <int>[];
    await for (final chunk in envelope!) {
      collected.addAll(chunk);
    }
    expect(collected, fixture);
  });

  test('pickBackupEnvelope null means picker cancellation on iOS', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    mockChannel((call) async {
      expect(call.method, 'openBackup');
      return null;
    });
    expect(await pickBackupEnvelope(), isNull);
  });

  test('saveMobileBackupEnvelope writes through createBackup on iOS', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    final bytes = Uint8List.fromList([1, 2, 3, 4]);
    var calls = 0;
    mockChannel((call) async {
      expect(call.method, 'createBackup');
      calls++;
      final args = call.arguments as Map;
      expect(args['name'], 'workspace.kotoha-backup');
      expect(args['bytes'], bytes);
      return {'name': args['name']};
    });
    expect(
      await saveMobileBackupEnvelope(bytes, 'workspace.kotoha-backup'),
      isTrue,
    );
    expect(calls, 1);
  });

  test(
    'saveMobileBackupEnvelope null means user cancellation on iOS',
    () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      mockChannel((call) async {
        expect(call.method, 'createBackup');
        return null;
      });
      expect(
        await saveMobileBackupEnvelope(
          Uint8List.fromList([1, 2, 3]),
          'workspace.kotoha-backup',
        ),
        isFalse,
      );
    },
  );

  test('saveMobileBackupEnvelope null means user cancellation', () async {
    mockChannel((call) async {
      expect(call.method, 'createBackup');
      return null;
    });
    expect(
      await saveMobileBackupEnvelope(
        Uint8List.fromList([1, 2, 3]),
        'workspace.kotoha-backup',
      ),
      isFalse,
    );
  });

  test('saveMobileBackupEnvelope empty bytes throws FormatException', () async {
    mockChannel((call) async {
      fail('channel must not be called for empty payload');
    });
    expect(
      () => saveMobileBackupEnvelope(Uint8List(0), 'workspace.kotoha-backup'),
      throwsA(isA<FormatException>()),
    );
  });

  for (final platform in const [TargetPlatform.android, TargetPlatform.iOS]) {
    final label = platform == TargetPlatform.iOS ? 'iOS' : 'Android';
    testWidgets('$label shows backup controls and restores a sealed envelope', (
      tester,
    ) async {
      debugDefaultTargetPlatformOverride = platform;
      final draft = TextWorkspaceDraft(
        sourceLanguage: 'ja',
        sourceText: 'hello-backup\nworld',
        translations: const [
          ManualTranslationDraft(targetLanguage: 'en', text: 'hello-en'),
        ],
      );
      final sealed = await _sealBytes(service, draft, _passphrase);
      mockChannel((call) async {
        expect(call.method, 'openBackup');
        return {'name': 'workspace.kotoha-backup', 'bytes': sealed};
      });
      await _pumpMobile(tester, service);
      expect(find.byKey(const ValueKey('export-backup')), findsOneWidget);
      expect(find.byKey(const ValueKey('restore-backup')), findsOneWidget);

      // Replace the workspace so restore has something to overwrite.
      await tester.enterText(
        find.byKey(const ValueKey('source-text')),
        'changed-after-export',
      );
      await _restoreWithPassphrase(tester, _passphrase, confirmReplace: true);
      expect(_textOf(tester, 'source-language'), 'ja');
      expect(_textOf(tester, 'source-text'), 'hello-backup\nworld');
      expect(_textOf(tester, 'target-language-0'), 'en');
      expect(_textOf(tester, 'translation-text-0'), 'hello-en');
      expect(
        find.text(AppLocalizationsEn().restoredBackupNotice),
        findsOneWidget,
      );
      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets(
      '$label wrong passphrase rejects and leaves workspace untouched',
      (tester) async {
        debugDefaultTargetPlatformOverride = platform;
        final draft = TextWorkspaceDraft(
          sourceLanguage: 'ja',
          sourceText: 'hello-backup\nworld',
          translations: const [
            ManualTranslationDraft(targetLanguage: 'en', text: 'hello-en'),
          ],
        );
        final sealed = await _sealBytes(service, draft, _passphrase);
        mockChannel((call) async {
          expect(call.method, 'openBackup');
          return {'name': 'workspace.kotoha-backup', 'bytes': sealed};
        });
        await _pumpMobile(tester, service);
        await _fillWorkspace(tester);
        await tester.enterText(
          find.byKey(const ValueKey('source-text')),
          'local-edits',
        );
        await _restoreWithPassphrase(tester, _wrongPassphrase);
        expect(
          find.text(AppLocalizationsEn().restoreBackupFailureNotice),
          findsOneWidget,
        );
        expect(_textOf(tester, 'source-text'), 'local-edits');
        expect(_textOf(tester, 'translation-text-0'), 'hello-en');

        // The same envelope restores once the correct passphrase is given.
        await _restoreWithPassphrase(tester, _passphrase, confirmReplace: true);
        expect(_textOf(tester, 'source-text'), 'hello-backup\nworld');
        expect(
          find.text(AppLocalizationsEn().restoredBackupNotice),
          findsOneWidget,
        );
        debugDefaultTargetPlatformOverride = null;
      },
    );

    testWidgets(
      '$label export writes the sealed envelope through createBackup',
      (tester) async {
        debugDefaultTargetPlatformOverride = platform;
        var createCalls = 0;
        var capturedBytes = Uint8List(0);
        mockChannel((call) async {
          expect(call.method, 'createBackup');
          createCalls++;
          final args = call.arguments as Map;
          expect(args['name'], 'workspace.kotoha-backup');
          capturedBytes = args['bytes'] as Uint8List;
          return {'name': args['name']};
        });
        await _pumpMobile(tester, service);
        await _fillWorkspace(tester);
        await _exportWithPassphrase(tester, _passphrase);
        expect(createCalls, 1);
        expect(
          String.fromCharCodes(capturedBytes.sublist(0, 13)),
          'KOTOHA-BACKUP',
        );
        expect(
          find.text(AppLocalizationsEn().exportedBackupNotice),
          findsOneWidget,
        );
        debugDefaultTargetPlatformOverride = null;
      },
    );
  }
}
