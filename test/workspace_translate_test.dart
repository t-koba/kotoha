import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kotoha/l10n/app_localizations.dart';
import 'package:kotoha/main.dart';
import 'package:kotoha/src/translation_prompting.dart';

import 'support/synthetic_model_package.dart';

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();

  const evidenceChannel = MethodChannel('org.kotoha/evidence_runtime');
  const modelPackageChannel = MethodChannel('org.kotoha/model_package');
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
    messenger.setMockMethodCallHandler(evidenceChannel, (call) async {
      return Uint8List.fromList(utf8.encode('translated output'));
    });
  });

  tearDown(() {
    messenger.setMockMethodCallHandler(evidenceChannel, null);
    messenger.setMockMethodCallHandler(modelPackageChannel, null);
    binding.platformDispatcher.clearLocalesTestValue();
  });

  Future<void> pumpWorkspace(
    WidgetTester tester, {
    required ModelSession session,
    required Map<String, TranslationPrompting> promptingByModelId,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        locale: const Locale('en'),
        home: TextWorkspacePage(
          onLocaleChanged: (_) {},
          trustedModelManifestKeysJson: '',
          modelSession: session,
          promptingByModelId: promptingByModelId,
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

  testWidgets('card translate action fills the target field on device', (
    tester,
  ) async {
    final authorization = await acceptSyntheticModel();
    final session = ModelSession()
      ..authorization = authorization
      ..registry.install(authorization);
    session.grantRuntimeTranslationUse(DateTime.utc(2026, 1, 1));

    await pumpWorkspace(
      tester,
      session: session,
      promptingByModelId: {authorization.modelId: const PlamoPrompting()},
    );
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
  }, variant: const TargetPlatformVariant({TargetPlatform.android}));

  testWidgets('translate action stays disabled without session consent', (
    tester,
  ) async {
    await pumpWorkspace(
      tester,
      session: ModelSession(),
      promptingByModelId: const {'synthetic-model': PlamoPrompting()},
    );
    await fillCard(tester);

    final button = tester.widget<IconButton>(translateButton());
    expect(button.onPressed, isNull);
  }, variant: const TargetPlatformVariant({TargetPlatform.android}));
}
