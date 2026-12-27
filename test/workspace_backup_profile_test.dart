import 'package:flutter_test/flutter_test.dart';
import 'package:kotoha/workspace.dart';
import 'package:kotoha/workspace_backup_service.dart';

const _testPassphrase = 'backup-fixture-passphrase-1';

void main() {
  test('production resolver exposes the approved profile', () {
    expect(productionBackupProfile, (
      id: 'argon2id13-interactive-v1',
      passes: 2,
      memoryBytes: 67108864,
    ));
    expect(productionBackupLimits, (
      profile: productionBackupProfile,
      maxPasswordBytes: 1024,
      maxAssociatedDataBytes: 256,
      maxCombinedBytes: 9437184,
    ));
    expect(productionWorkspaceBackupCapabilities, 1);
    expect(openProductionWorkspaceBackupService(), isNotNull);
  });

  test('production probe reports readiness', () async {
    final service = openProductionWorkspaceBackupService()!;
    expect(await service.probeReady(), isTrue);
  });

  test('production profile seals and restores the current draft', () async {
    final service = openProductionWorkspaceBackupService()!;
    final draft = TextWorkspaceDraft(
      sourceLanguage: 'ja',
      sourceText: 'こんにちは',
      translations: const [
        ManualTranslationDraft(
          targetLanguage: 'ar',
          text: 'مرحبا',
          needsReview: true,
        ),
        ManualTranslationDraft(targetLanguage: 'en', text: 'Hello'),
      ],
    );
    final envelope = await service.sealEnvelope(draft, _testPassphrase);
    expect(envelope, isNotNull);
    final restored = await service.restoreEnvelope(envelope!, _testPassphrase);
    expect(restored, isNotNull);
    expect(restored!.sourceLanguage, draft.sourceLanguage);
    expect(restored.sourceText, draft.sourceText);
    (String, String, bool) fields(ManualTranslationDraft translation) =>
        (translation.targetLanguage, translation.text, translation.needsReview);
    expect(restored.translations.map(fields), draft.translations.map(fields));
  });
}
