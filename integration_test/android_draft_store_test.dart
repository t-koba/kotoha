import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:kotoha/android_draft_store.dart';
import 'package:kotoha/workspace.dart';

/// Real on-device round trip through [AndroidDraftStore] over the actual
/// Android MethodChannel plugins (protected-key provider and draft cipher).
///
/// App storage only; every literal below is fixed synthetic content and the
/// test app is uninstalled after the run, so nothing persists. The fresh
/// [AndroidDraftStore] reload re-reads committed bytes through a new store
/// instance in the same process; it is not an app-restart or
/// physical-device proof.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('device draft store saves and reloads synthetic draft', (
    WidgetTester tester,
  ) async {
    expect(Platform.isAndroid, isTrue);

    final draft = TextWorkspaceDraft(
      sourceLanguage: 'en',
      sourceText: 'synthetic on-device draft source',
      translations: const [
        ManualTranslationDraft(
          targetLanguage: 'fr',
          text: 'synthetic on-device draft translation one',
          needsReview: true,
        ),
        ManualTranslationDraft(
          targetLanguage: 'de',
          text: 'synthetic on-device draft translation two',
          needsReview: false,
        ),
      ],
    );

    final store = const AndroidDraftStore();
    final initial = await store.load();
    final revision = await store.save(
      draft,
      expectedRevision: initial?.revision,
    );
    expect(revision, isNotEmpty);

    final reloaded = await const AndroidDraftStore().load();
    expect(reloaded, isNotNull);
    expect(reloaded!.revision, revision);
    expect(reloaded.draft.sourceLanguage, 'en');
    expect(reloaded.draft.sourceText, 'synthetic on-device draft source');
    expect(reloaded.draft.translations, hasLength(2));
    expect(reloaded.draft.translations[0].targetLanguage, 'fr');
    expect(
      reloaded.draft.translations[0].text,
      'synthetic on-device draft translation one',
    );
    expect(reloaded.draft.translations[0].needsReview, isTrue);
    expect(reloaded.draft.translations[1].targetLanguage, 'de');
    expect(
      reloaded.draft.translations[1].text,
      'synthetic on-device draft translation two',
    );
    expect(reloaded.draft.translations[1].needsReview, isFalse);
  });
}
