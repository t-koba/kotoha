// ignore: unused_import
import 'package:intl/intl.dart' as intl;

import 'app_localizations.dart';

// ignore_for_file: type=lint

/// The translations for English (`en`).
class AppLocalizationsEn extends AppLocalizations {
  AppLocalizationsEn([String locale = 'en']) : super(locale);

  @override
  String get appTitle => 'Kotoha';

  @override
  String get workspaceTitle => 'Text workspace';

  @override
  String get translationEditingNotice =>
      'Enter translations yourself or use Translate on device when available. Review generated text before using it.';

  @override
  String get manualEditingNotice =>
      'Work with source text and manually entered translations side by side. No automatic translation is performed.';

  @override
  String get temporaryDraftNotice =>
      'This draft is temporary. It is not saved in this app.';

  @override
  String get temporaryDraftSaveAvailableNotice =>
      'This draft is temporary until you save it.';

  @override
  String get inactiveDraftNotice =>
      'Drafts stay only in memory and are hidden while Kotoha is inactive.';

  @override
  String get androidImePersonalizedLearning =>
      'Allow Android keyboard learning';

  @override
  String get androidImePersonalizedLearningDescription =>
      'Off by default each session. Changes apply the next time you focus a text field. When enabled, the Android input method may update personalized typing history or dictionaries; actual behavior is controlled by the keyboard.';

  @override
  String get externalKeyboardPrivacyNotice =>
      'Kotoha cannot control keyboard learning on this platform. Check your input method\'s privacy settings.';

  @override
  String get sourceLanguage => 'Source language';

  @override
  String get sourceLanguageHint => 'e.g. ja';

  @override
  String get sourceText => 'Source text';

  @override
  String get translations => 'Translations';

  @override
  String get clipboardNotice =>
      'Copied translations are sent to the OS clipboard and may be accessed, retained, or shared by the OS or clipboard features.';

  @override
  String get exportTranslationNotice =>
      'Export writes only the selected translation to a file you choose; the workspace and other drafts remain temporary.';

  @override
  String get addTranslation => 'Add translation';

  @override
  String get targetLanguage => 'Target language';

  @override
  String get targetLanguageHint => 'e.g. en';

  @override
  String targetLanguageNumber(int number) {
    return 'Target language $number';
  }

  @override
  String translationNeedsReview(int number) {
    return 'Translation $number needs review';
  }

  @override
  String get f01EnJaReviewNote =>
      'Limited evaluation finding: a proper-name pattern was unmatched in English→Japanese test examples. Check names against the source; this does not establish an error in this translation or measure overall quality.';

  @override
  String get f01JaEnReviewNote =>
      'Limited evaluation finding: comparison and prohibition patterns were unmatched in Japanese→English test examples. Check them against the source; this does not establish an error in this translation or measure overall quality.';

  @override
  String get segmentTranslationButton => 'Segments';

  @override
  String get segmentTranslationTitle => 'Translate segment by segment';

  @override
  String get segmentTranslationApply => 'Apply segments';

  @override
  String segmentTranslationNumber(int number) {
    return 'Segment $number';
  }

  @override
  String get segmentTranslationUnaligned =>
      'The current translation could not be split into the source segments. It is kept in the first segment.';

  @override
  String get segmentTranslationSingle => 'The source has only one segment.';

  @override
  String get segmentTranslationTooLarge =>
      'The source is too large for segment editing.';

  @override
  String get segmentTranslationChanged =>
      'The source or translation changed. Copy your edits before closing, then reopen Segments.';

  @override
  String get markReviewed => 'Mark reviewed';

  @override
  String get reviewOutputTitle => 'Review needed';

  @override
  String get reviewOutputQuestion =>
      'Continue with translations that still need review?';

  @override
  String get continueAnyway => 'Continue anyway';

  @override
  String copyTranslationNumber(int number) {
    return 'Copy translation $number';
  }

  @override
  String exportTranslationNumber(int number) {
    return 'Export translation $number';
  }

  @override
  String removeTranslationNumber(int number) {
    return 'Remove translation $number';
  }

  @override
  String get removeTranslationTitle => 'Remove translation?';

  @override
  String get removeTranslationQuestion =>
      'Remove the language and text from this workspace?';

  @override
  String get translationRemoved => 'Translation removed.';

  @override
  String get undoTranslationRemoval => 'Undo removal';

  @override
  String get dismissTranslationRemoval => 'Dismiss undo option';

  @override
  String get removeTranslationConfirm => 'Remove';

  @override
  String get removeTranslationCancel => 'Keep';

  @override
  String translationNumber(int number) {
    return 'Translation text $number';
  }

  @override
  String get emptyTranslationNotice => 'Enter a translation to copy.';

  @override
  String get clipboardFailureNotice => 'Could not copy to the clipboard.';

  @override
  String get clipboardNulNotice =>
      'The Windows clipboard cannot paste a NUL character. Export the translation instead.';

  @override
  String get copiedTranslationNotice => 'Translation copied.';

  @override
  String get emptyTranslationExportNotice => 'Enter a translation to export.';

  @override
  String get exportFailureNotice => 'Could not export the translation.';

  @override
  String get exportedTranslationNotice => 'Translation exported.';

  @override
  String get workspaceExportFailureNotice => 'Could not export the workspace.';

  @override
  String get copyWorkspace => 'Copy workspace';

  @override
  String get copyWorkspaceNotice =>
      'Copy writes the source, all translations and the glossary to the OS clipboard, where the OS or clipboard features may access, retain, or share them; the workspace in the app stays temporary.';

  @override
  String get emptyWorkspaceCopyNotice =>
      'Enter source text or a translation to copy.';

  @override
  String get copiedWorkspaceNotice => 'Workspace copied.';

  @override
  String get restoreWorkspace => 'Restore workspace';

  @override
  String get restoreWorkspaceNotice =>
      'Restore reads only the current Kotoha v4 workspace file and replaces the current source, translations and glossary.';

  @override
  String get restoreWorkspaceTitle => 'Replace the current workspace?';

  @override
  String get restoreWorkspaceQuestion =>
      'Restoring replaces the source language, source text and all translations in this session. Continue?';

  @override
  String get restoreWorkspaceReplace => 'Replace workspace';

  @override
  String get restoredWorkspaceNotice => 'Workspace restored.';

  @override
  String get restoreWorkspaceFailureNotice =>
      'Could not restore the workspace.';

  @override
  String get restoreWorkspaceUnsupportedNotice =>
      'This is not a valid current Kotoha v4 workspace export. The selected file was left unchanged.';

  @override
  String get restoreWorkspaceTooLargeNotice =>
      'This file is too large to restore. Choose a smaller workspace export.';

  @override
  String get restoreWorkspaceUnsupportedTypeNotice =>
      'Choose a .txt, .md, or .markdown file to restore.';

  @override
  String get restoreWorkspaceChangedNotice =>
      'Workspace changed during restore. Your edits were kept; choose Restore workspace again to retry.';

  @override
  String get restoreWorkspaceSurrogatesTitle => 'Unpaired characters in export';

  @override
  String get restoreWorkspaceSurrogatesQuestion =>
      'This export contains unpaired UTF-16 code units. They will be replaced with U+FFFD before editing; the exported file is unchanged. Continue?';

  @override
  String get exportWorkspace => 'Export workspace';

  @override
  String get exportWorkspaceNotice =>
      'Export writes the source, all translations and the glossary to one file you choose; the workspace stays temporary.';

  @override
  String get emptyWorkspaceExportNotice =>
      'Enter source text or a translation to export.';

  @override
  String get exportedWorkspaceNotice => 'Workspace exported.';

  @override
  String get workspaceExportTooLargeTitle => 'Save a non-restorable export?';

  @override
  String get workspaceExportTooLargeQuestion =>
      'This workspace is larger than Kotoha can restore. The file can still be saved as UTF-8 text, but Restore will reject it. Continue?';

  @override
  String get workspaceExportTooLargeContinue => 'Save anyway';

  @override
  String get exportedWorkspaceTooLargeNotice =>
      'Saved as text, but too large for Kotoha to restore.';

  @override
  String get exportOverwriteTitle => 'Replace existing file?';

  @override
  String get exportOverwriteQuestion =>
      'A file already exists at the selected path. Exporting will overwrite it. Continue?';

  @override
  String get exportFileButton => 'Export';

  @override
  String get licenses => 'Licenses';

  @override
  String get uiLanguage => 'Interface language';

  @override
  String get japanese => '日本語';

  @override
  String get english => 'English';

  @override
  String get importSource => 'Import text';

  @override
  String get imageTextImportButton => 'Recognize text in image';

  @override
  String get replaceSourceTitle => 'Replace source text?';

  @override
  String get replaceSourceQuestion =>
      'The imported text will replace your current source text. Translations will not change.';

  @override
  String get cancelImport => 'Cancel';

  @override
  String get replaceSource => 'Replace';

  @override
  String get pdfReadingOrderTitle => 'Review PDF reading order';

  @override
  String get pdfReadingOrderDescription =>
      'The suggested order may be wrong. Move text regions within each page; their text is unchanged. Image-only pages stay marked until OCR adds editable text.';

  @override
  String pdfReadingOrderPage(int number) {
    return 'Page $number';
  }

  @override
  String pdfReadingOrderRegion(int page, int region) {
    return 'Page $page, region $region';
  }

  @override
  String get pdfReadingOrderOcrNeeded =>
      'No text layer; OCR is needed for this page.';

  @override
  String get pdfReadingOrderRecognizePage => 'Recognize page on this device';

  @override
  String get pdfReadingOrderOcrWorking => 'Recognizing…';

  @override
  String get pdfReadingOrderOcrUnavailable =>
      'Page OCR is not available in this workflow.';

  @override
  String get pdfReadingOrderOcrFailed =>
      'Could not recognize this page. The source is unchanged.';

  @override
  String get pdfReadingOrderMoveUp => 'Move region up';

  @override
  String get pdfReadingOrderMoveDown => 'Move region down';

  @override
  String get pdfReadingOrderUse => 'Use this order';

  @override
  String get pdfTranslationNoTextLayer =>
      'This PDF has no text layer to translate. Scan-only pages need OCR, which is unavailable in this workflow.';

  @override
  String get importFailureNotice =>
      'Could not import this document. Choose a UTF-8 .txt, .md, .markdown, .srt, .vtt, .docx, .odt, .ods, .odp, .html, .htm, .epub, .pptx, .xlsx, .pdf, .json, .csv, .tsv or .xml file.';

  @override
  String get importSourceTooLargeNotice =>
      'This source is too large to import. Choose a smaller UTF-8 text input.';

  @override
  String get importSourceChangedNotice =>
      'Source text changed during import. Your edits were kept; import again to retry.';

  @override
  String get imageTextLanguageUnavailableNotice =>
      'Image text recognition does not support this source-language code with the recognition languages installed on this system.';

  @override
  String get imageTextNoTextNotice =>
      'No text was recognized. Your draft was not changed.';

  @override
  String get imageTextFailureNotice =>
      'Image text recognition failed. Your draft was not changed.';

  @override
  String get imageTextTooLargeNotice =>
      'This image is too large to recognize. Choose a smaller image.';

  @override
  String get imageTextChangedNotice =>
      'The source text or source language changed during recognition. Your edits were kept; try again.';

  @override
  String get audioTextImportButton => 'Transcribe audio or video';

  @override
  String get audioSubtitleImportButton => 'Transcribe as timed subtitles';

  @override
  String get audioSubtitleTimingUnavailableNotice =>
      'Speech timings were not usable for subtitles. Your draft was not changed; use “Transcribe audio or video” to import plain text.';

  @override
  String get audioFileTextImportButton => 'Transcribe audio file';

  @override
  String get audioTextCancelButton => 'Cancel transcription';

  @override
  String get audioTextLanguageUnavailableNotice =>
      'This source-language code is not available for speech recognition on this Apple device.';

  @override
  String get audioTextUnavailableNotice =>
      'On-device speech recognition is unavailable for this language. Kotoha will not use network recognition.';

  @override
  String get audioTextPermissionNotice =>
      'Speech Recognition permission is required to transcribe this file. Your draft was not changed.';

  @override
  String get audioTextNoSpeechNotice =>
      'No speech was recognized. Your draft was not changed.';

  @override
  String get audioTextTooLargeNotice =>
      'Choose a file no larger than 16 MiB and no longer than 5 minutes.';

  @override
  String get audioTextFailureNotice =>
      'Speech transcription failed. Your draft was not changed.';

  @override
  String get audioTextChangedNotice =>
      'The source text or language changed during transcription. Your edits were kept; try again.';

  @override
  String get reviewModelTerms => 'Review model package terms';

  @override
  String get modelFolderProviderNotice =>
      'Android may grant write access too. Kotoha only reads this folder. Your provider may download or stage files when you select or read it.';

  @override
  String get modelTrustUnavailable =>
      'This build has no valid trusted model-manifest signing keys. Package review is unavailable.';

  @override
  String modelTermsTitle(Object name) {
    return 'Terms for $name';
  }

  @override
  String get modelRuntimeDisabled =>
      'Reviewing and accepting terms does not install a model or enable runtime use. Translation requires separate permission.';

  @override
  String get modelUserLocalProvenance =>
      'Kotoha supports personal use only for this local package. No publisher signature was verified. Matching hashes do not prove identity, usage rights or translation quality.';

  @override
  String modelLocalDeclaredPublisher(String publisher) {
    return 'Publisher claimed by the local license files (not authenticated): $publisher';
  }

  @override
  String modelCoveredFiles(String id, int count) {
    return 'View files covered by $id ($count)';
  }

  @override
  String modelCoveredFilesTitle(String id) {
    return 'Files declared for $id (package-relative paths)';
  }

  @override
  String get modelUsageRequirements => 'Usage requirements';

  @override
  String get modelAttributions => 'Required attributions';

  @override
  String get modelAccept => 'Accept for this session';

  @override
  String get modelDecline => 'Decline';

  @override
  String get modelTermsDeclined => 'Terms declined; no approval was recorded.';

  @override
  String get modelConsentSessionOnly =>
      'Terms accepted for this session only. Translation requires separate permission.';

  @override
  String get modelPackageFailure => 'Could not safely verify this package.';

  @override
  String get modelIntegrityOnly =>
      'SHA-256 hashes confirm that the files read match the manifest. Signature verification establishes that a deployment-configured trusted key signed the manifest. It does not verify the publisher\'s legal identity, license approval, usage rights, runtime readiness, or model quality.';

  @override
  String modelPackageId(String id) {
    return 'Package ID: $id';
  }

  @override
  String modelDeclaredPublisher(String publisher) {
    return 'Manifest publisher claim (matches deployment-trusted key configuration): $publisher';
  }

  @override
  String modelAllTermsVerified(int count) {
    return 'Declared terms files verified before review: $count.';
  }

  @override
  String get modelDeclaredCapabilitiesTitle =>
      'Declared capabilities (unverified)';

  @override
  String modelDeclaredCapability(String id) {
    return 'Declared capability (unverified): $id';
  }

  @override
  String modelDeclaredExecutor(String engine, String adapter) {
    return 'Declared executor engine and adapter (unverified): $engine / $adapter';
  }

  @override
  String modelDeclaredTaskTypes(String input, String output) {
    return 'Declared input/output types (unverified): $input → $output';
  }

  @override
  String modelDeclaredTaskLanguages(String source, String target) {
    return 'Declared languages (unverified, membership is not a route): source $source; target $target';
  }

  @override
  String modelDeclaredTaskScripts(String scripts) {
    return 'Declared scripts (unverified): $scripts';
  }

  @override
  String modelDeclaredRouteProvider(String source, String target) {
    return 'Declared route (unverified, provider-declared): $source → $target';
  }

  @override
  String modelDeclaredRouteEvaluation(String source, String target) {
    return 'Declared route (unverified, evaluation-declared, not measured): $source → $target';
  }

  @override
  String modelDeclaredRouteUser(String source, String target) {
    return 'Declared route (unverified, user-declared): $source → $target';
  }

  @override
  String get modelDeclaredCapabilitiesNote =>
      'Declared capabilities are manifest claims only. They are not verified support, availability, quality or runtime authorization.';

  @override
  String get modelDeclaredResourcesTitle =>
      'Declared resource needs (unverified)';

  @override
  String modelDeclaredStorageBytes(int bytes) {
    return 'Manifest-declared file total: $bytes bytes';
  }

  @override
  String modelDeclaredPeakHostBytes(int bytes) {
    return 'Manifest-declared peak host memory: $bytes bytes';
  }

  @override
  String modelDeclaredPeakAcceleratorBytes(int bytes) {
    return 'Manifest-declared peak accelerator memory: $bytes bytes';
  }

  @override
  String get modelDeclaredResourcesBasisDeclared =>
      'Manifest resource basis: declared.';

  @override
  String get modelDeclaredResourcesBasisMeasured =>
      'Manifest claims a measured basis; Kotoha has not measured or verified these values.';

  @override
  String get modelDeclaredResourcesNote =>
      'Resource values are manifest claims, not independently verified and do not establish device fit. Storage is the sum of manifest-listed files; it excludes the manifest, signature and app metadata, so it is not the full private-copy footprint.';

  @override
  String modelSessionActive(Object id) {
    return 'You accepted the terms for $id for this session only.';
  }

  @override
  String modelTranslationDirections(Object routes) {
    return 'On-device translation (source → target): $routes';
  }

  @override
  String get allowModelRuntimeUse => 'Allow on-device translation';

  @override
  String allowModelRuntimeUseBody(Object id) {
    return 'Allow $id to translate on request? The model processes your text on this device, not over the network. For each passage, it uses only glossary terms found there (ignoring case) with translations for this direction. You can withdraw permission at any time. It expires when this session ends.';
  }

  @override
  String get revokeModelRuntimeUse => 'Withdraw translation permission';

  @override
  String get modelRuntimeUseActive =>
      'On-device translation is allowed for this session\'s reviewed model. Withdraw it any time below.';

  @override
  String get batterySaverPolicyTitle =>
      'Pause new translation calls in Battery Saver';

  @override
  String get batterySaverPolicyDescription =>
      'Off allows requested translations during Android Battery Saver. On blocks new calls until you turn Battery Saver or this choice off. A running call finishes. This session-only choice does not change the model or measure energy use.';

  @override
  String get batterySaverPolicyEnforced =>
      'This build requires new translation calls to pause while Android Battery Saver is on. This setting cannot be changed.';

  @override
  String get batterySaverTranslationPausedNotice =>
      'Translation is paused while Android Battery Saver is on. Turn Battery Saver off, or turn this choice off if available, then retry or resume.';

  @override
  String get replaceTranslationTitle => 'Replace this translation?';

  @override
  String get replaceTranslationQuestion =>
      'When translation finishes, the new text will replace the current text in this card, including your edits.';

  @override
  String get translateOnDevice => 'Translate on device';

  @override
  String get cancelTranslation => 'Cancel translation';

  @override
  String get translateInterrupted =>
      'Translation stopped when Kotoha went into the background. Keep the app open and try again.';

  @override
  String get translateOutputIncomplete =>
      'The model returned incomplete or invalid text. Try rephrasing the passage.';

  @override
  String get translateOnDeviceTooLong =>
      'The text and glossary exceed the translation limit. Shorten the passage or reduce the glossary.';

  @override
  String get translateModelReadFailed =>
      'Could not open or verify the stored model. If this persists, clear session consent, delete the copy and copy the model again from the original folder.';

  @override
  String get translateResourcesExhausted =>
      'Not enough device resources to translate. Close other apps or try a shorter passage.';

  @override
  String get translateOnDeviceUnavailable =>
      'On-device translation is unavailable.';

  @override
  String get modelReleaseFailed =>
      'Kotoha could not release the translation model. Copy any unsaved work, then force stop Kotoha and reopen it before using models again.';

  @override
  String get translateOnDeviceFailed => 'On-device translation failed.';

  @override
  String get batchTitle => 'Document batch';

  @override
  String get batchNotice =>
      'Batch documents, progress and outputs stay in memory only and are not saved with the workspace. Documents are translated one at a time using the source language, the first translation\'s target language and the glossary.';

  @override
  String get addBatchDocument => 'Add document';

  @override
  String get clearBatch => 'Clear batch';

  @override
  String get startBatch => 'Start batch';

  @override
  String get stopBatch => 'Stop batch';

  @override
  String get resumeBatch => 'Resume batch';

  @override
  String batchProgress(int completed, int total) {
    return 'Completed $completed of $total';
  }

  @override
  String batchDocumentNumber(int number) {
    return 'Document $number';
  }

  @override
  String get batchStatusWaiting => 'Waiting';

  @override
  String get batchStatusTranslating => 'Translating';

  @override
  String get batchStatusCompleted => 'Completed';

  @override
  String get batchStatusStopped => 'Stopped';

  @override
  String get batchStatusFailed => 'Failed';

  @override
  String get batchOutputNeedsReview => 'Output needs review';

  @override
  String get batchEmptyDocumentNotice => 'The selected document is empty.';

  @override
  String get batchIdentityChangedNotice =>
      'Source language, target language, glossary or model changed. Restore them to resume this batch, or clear the batch to start again.';

  @override
  String get exportedBatchDocumentNotice => 'Document output exported.';

  @override
  String get clearModelConsent => 'Clear session consent';

  @override
  String get modelConsentCleared =>
      'Session acceptance cleared. No approval is retained.';

  @override
  String get modelReleaseFailure =>
      'Temporary folder access could not be released. Session acceptance was cleared.';

  @override
  String get copyModelPackage => 'Copy model package';

  @override
  String get modelCopyConsentTitle => 'Copy this model package to this app?';

  @override
  String modelCopyConsent(int bytes) {
    return 'Select the same folder again. Kotoha will recheck the manifest and terms, including the signature for signed packages, then copy the entire verified package into private app storage on this device. Manifest-declared file total: $bytes bytes. This sums listed files only and excludes the manifest, signature, and app metadata, so it is not the full private-copy footprint or a device-fit result. The copy remains after this session, but acceptance does not. This does not grant translation permission.';
  }

  @override
  String get modelCopyChanged =>
      'The selected package differs from the one accepted for this session. Nothing was copied.';

  @override
  String get modelCopyPolicyUnavailable =>
      'The current model-file policy does not allow this copy. No folder was selected and no copy was started.';

  @override
  String get modelCopyFailure => 'Model copy failed or was cancelled.';

  @override
  String get modelCopySuccess =>
      'Model package copied to private app storage. Translation permission has not changed.';

  @override
  String get modelCopyReleaseFailure =>
      'The package was copied, but temporary folder access could not be released.';

  @override
  String get storedModelPackages => 'Stored model packages';

  @override
  String modelManifestDigest(String digest) {
    return 'Manifest SHA-256 (package identity only): $digest';
  }

  @override
  String get modelStoredListFailure => 'Could not list stored model packages.';

  @override
  String get modelStoredUnsupportedFormat =>
      'Stored model packages use an unsupported format from an earlier development build. Their data was left unchanged; do not clear app data before arranging recovery.';

  @override
  String get modelStoredEmpty => 'No model packages are stored.';

  @override
  String get modelStoredEnd => 'No more stored model packages.';

  @override
  String get modelStoredFirstPage => 'First page';

  @override
  String get modelStoredNextPage => 'Next page';

  @override
  String get reviewStoredModel => 'Review terms offline';

  @override
  String get deleteStoredModel => 'Delete copy';

  @override
  String get modelDeleteTitle => 'Delete stored model package?';

  @override
  String modelDeleteConfirmation(String id, String manifestDigest) {
    return 'Delete the private copy of model $id with manifest SHA-256 $manifestDigest? The original folder is not affected.';
  }

  @override
  String get modelDeleteFailure => 'Could not delete the stored model package.';

  @override
  String get modelDeleteSuccess => 'Stored model package deleted.';

  @override
  String get modelDeleteInUse =>
      'This model package is active or referenced by a job. Its stored copy was not deleted.';

  @override
  String get verifyModelFiles => 'Verify model files';

  @override
  String get modelIntegrityConsentTitle =>
      'Stream and hash declared model files?';

  @override
  String get modelIntegrityConsent =>
      'If you continue, Kotoha asks you to select a package folder, reads its manifest and terms, then streams the declared model files in place to compute SHA-256 hashes. For a package already reviewed in this session, Kotoha also verifies the manifest and terms against this session’s review. Model-file bytes are not copied into the app or stored. This does not grant translation permission. Matching hashes do not prove origin, authenticity, or licensing rights.';

  @override
  String get modelIntegrityConfirm => 'Stream and hash';

  @override
  String get cancelModelCheck => 'Cancel model verification';

  @override
  String get cancelModelCopy => 'Cancel model copy';

  @override
  String get modelIntegrityCancel => 'Cancel';

  @override
  String get modelIntegritySuccess =>
      'Declared model files matched their manifest digests. This check does not grant translation permission.';

  @override
  String get modelIntegrityFailure =>
      'Model-file integrity check failed or was cancelled.';

  @override
  String get modelBindingActive =>
      'The verified files match the model you reviewed for this session.';

  @override
  String get modelBindingFailed =>
      'Kotoha could not link the verified files to the reviewed model for this session.';

  @override
  String get modelBindingInUse =>
      'This model is still in use. Your session consent has not changed. Try again when the current task finishes.';

  @override
  String get documentOutline => 'Document outline';

  @override
  String get documentOutlineTruncated =>
      'The outline covers only the beginning of the source. The full text remains editable.';

  @override
  String get documentOutlineEmpty => 'No blocks in the source text yet.';

  @override
  String get documentOutlineUntitled => '(empty block)';

  @override
  String get documentOutlineSearch => 'Search outline';

  @override
  String get documentOutlineSearchHint => 'Filter outline entries';

  @override
  String get documentOutlineNoMatches =>
      'No outline entries match this search.';

  @override
  String get documentOutlineMatchesTruncated =>
      'Only the first 200 matching outline entries are shown.';

  @override
  String get documentOutlineEntriesTruncated =>
      'Only the first 200 outline entries are shown. The full text remains editable.';

  @override
  String get documentFormatSupport => 'TXT / Markdown support';

  @override
  String get documentFormatSupportHandled =>
      'Recognized locally: headings, paragraphs, list items and fenced code.';

  @override
  String get documentFormatSupportPreserved =>
      'The flat source text and exact block ranges stay canonical and editable; output is plain text.';

  @override
  String get documentFormatSupportReview =>
      'Inline formatting, numbers, links and placeholders are not converted; check them manually.';

  @override
  String get documentReviewLabel => 'Review:';

  @override
  String get documentReviewNumber => 'number';

  @override
  String get documentReviewLink => 'link';

  @override
  String get documentReviewPlaceholder => 'placeholder';

  @override
  String get documentReviewCode => 'code';

  @override
  String documentReviewNumberNamed(String token) {
    return 'number $token';
  }

  @override
  String documentReviewLinkNamed(String token) {
    return 'link $token';
  }

  @override
  String documentReviewPlaceholderNamed(String token) {
    return 'placeholder $token';
  }

  @override
  String documentReviewCodeNamed(String token) {
    return 'code $token';
  }

  @override
  String documentReviewHeadingLevel(String level) {
    return 'heading level $level';
  }

  @override
  String get documentReviewListItem => 'list item';

  @override
  String get documentReviewCodeBlock => 'fenced code block';

  @override
  String get documentReviewTabSeparator => 'tab separator';

  @override
  String structureReviewHint(String details) {
    return 'Review: the source has $details that this translation does not.';
  }

  @override
  String get documentOutlineReviewOnly => 'Review only';

  @override
  String get documentOutlineNoReviewMatches =>
      'No outline entries need local review.';

  @override
  String get findReplaceTitle => 'Find and replace';

  @override
  String get findReplaceShortcut => 'Ctrl+F / ⌘+F';

  @override
  String get findTarget => 'Target';

  @override
  String get findSourceTarget => 'Source';

  @override
  String findTranslationTarget(int number) {
    return 'Translation $number';
  }

  @override
  String get findQuery => 'Find';

  @override
  String get findReplacement => 'Replace with';

  @override
  String get findLiteralNotice =>
      'Search is literal and case-sensitive; drafts stay in memory.';

  @override
  String get findNextButton => 'Find next';

  @override
  String get replaceButton => 'Replace';

  @override
  String get replaceAllButton => 'Replace all';

  @override
  String get findMatchFound => 'Match found.';

  @override
  String get findNoMatch => 'No match found.';

  @override
  String get findSelectionMismatch => 'Select an exact match before replacing.';

  @override
  String findReplacedCount(int count) {
    return 'Replacements made: $count.';
  }

  @override
  String get findLimitExceeded =>
      'The replacement would exceed the editor limit. No text was changed.';

  @override
  String get structuredJsonTitle => 'Structured JSON values';

  @override
  String structuredJsonAvailable(int count) {
    return '$count string values found.';
  }

  @override
  String get structuredJsonInvalid =>
      'The source is not valid JSON. Fix the source text before editing values.';

  @override
  String get structuredJsonTooLarge =>
      'This source is too large for the JSON editor. Shorten it before editing values.';

  @override
  String get structuredJsonTooMany =>
      'This JSON has too many string values to edit here. Shorten the source before editing values.';

  @override
  String get structuredCsvTitle => 'Table cells (CSV/TSV)';

  @override
  String structuredCsvAvailable(int count) {
    return '$count cells found.';
  }

  @override
  String get structuredCsvInvalid =>
      'The source is not a well-formed table. Fix quotes and column counts before editing cells.';

  @override
  String get structuredCsvTooLarge =>
      'This source is too large for the table editor. Shorten it before editing cells.';

  @override
  String get structuredCsvTooMany =>
      'This table has too many cells to edit here. Shorten the source before editing cells.';

  @override
  String structuredCsvCellLabel(int row, String name) {
    return 'Row $row · $name';
  }

  @override
  String structuredCsvColumnLabel(int column) {
    return 'Column $column';
  }

  @override
  String get structuredCsvOpen => 'Edit as table';

  @override
  String get structuredXmlTitle => 'XML values';

  @override
  String structuredXmlAvailable(int count) {
    return '$count values found.';
  }

  @override
  String get structuredXmlInvalid =>
      'The source is not well-formed XML. Fix the markup before editing values.';

  @override
  String get structuredXmlTooLarge =>
      'This source is too large for the XML editor. Shorten it before editing values.';

  @override
  String get structuredXmlTooMany =>
      'This XML has too many values to edit here. Shorten the source before editing values.';

  @override
  String get structuredXmlOpen => 'Edit XML values';

  @override
  String get structuredEmptyHint =>
      'Translation (leave empty to keep the original)';

  @override
  String get structuredWriteFailed =>
      'This text cannot be written back to the document. Remove characters the format cannot represent and try again.';

  @override
  String get structuredApply => 'Apply translations';

  @override
  String get structuredApplied => 'Translations applied to the source text.';

  @override
  String get saveWorkspace => 'Save workspace';

  @override
  String get saveWorkspaceNotice =>
      'Save encrypts the source and all translations in this device\'s protected store; only this device can reopen them.';

  @override
  String get savedEarlierWorkspaceNotice =>
      'Saved the earlier version. Save again to include your latest edits.';

  @override
  String get savedWorkspaceNotice => 'Workspace saved.';

  @override
  String get saveWorkspaceFailureNotice => 'Could not save the workspace.';

  @override
  String get draftSaveUnavailableNotice =>
      'Encrypted save is unavailable. The workspace stays temporary.';

  @override
  String get draftRestoreFailureNotice =>
      'Could not restore the saved workspace.';

  @override
  String get draftUnsupportedFormatNotice =>
      'This saved workspace uses a format this build does not support. Its stored bytes were left unchanged; try exporting it from the build that created it.';

  @override
  String get restoredDraftNotice => 'Workspace restored from the saved draft.';

  @override
  String get clearEditedBatchTitle => 'Clear edited batch results?';

  @override
  String get clearEditedBatchQuestion =>
      'Edited batch results are temporary and will be lost if you clear them. Export them first if you want to keep them.';

  @override
  String get batchOutputExitQuestion =>
      'Edited batch results are not part of the saved workspace and will be lost when you exit. Export them first if you want to keep them.';

  @override
  String get saveWorkspaceDiscardBatchExit =>
      'Save workspace, discard batch edits and exit';

  @override
  String get discardWorkspaceBatchExit => 'Discard workspace and batch edits';

  @override
  String get discardBatchAndExit => 'Discard batch edits and exit';

  @override
  String get unsavedWorkspaceTitle => 'Unsaved edits';

  @override
  String get unsavedWorkspaceQuestion =>
      'Unsaved edits will be lost if you exit without saving.';

  @override
  String get saveAndExit => 'Save and exit';

  @override
  String get discardWorkspace => 'Discard and exit';

  @override
  String get draftLoadConflictTitle =>
      'A saved workspace was found after you started editing';

  @override
  String get draftLoadConflictQuestion =>
      'Keep your current edits, or replace them with the saved workspace? Keeping current edits leaves the saved copy unchanged until you save.';

  @override
  String get draftLoadConflictKeepCurrent => 'Keep current edits';

  @override
  String get draftLoadConflictUseSaved => 'Use saved workspace';

  @override
  String get draftLoadConflictKeptNotice =>
      'Current edits kept. Save to replace the saved workspace.';

  @override
  String get draftPendingTitle => 'Unfinished save found?';

  @override
  String get draftPendingQuestion =>
      'An interrupted save was found. Resume it, discard it, or keep it for later recovery?';

  @override
  String get draftResumePending => 'Resume';

  @override
  String get draftDiscardPending => 'Discard';

  @override
  String get draftPreservePending => 'Keep for later';

  @override
  String get draftRecoveryFailureNotice =>
      'Could not resolve the unfinished save. Your edits were kept.';

  @override
  String get exportBackup => 'Export encrypted backup';

  @override
  String get exportBackupNotice =>
      'Export writes an encrypted backup to a file you choose; the workspace stays temporary. Keep the passphrase safe — it cannot be recovered.';

  @override
  String get restoreBackup => 'Restore encrypted backup';

  @override
  String get restoreBackupNotice =>
      'Restore reads an encrypted backup file and replaces the current source and translations.';

  @override
  String get backupPassphraseTitle => 'Backup passphrase';

  @override
  String get backupPassphraseQuestion =>
      'Enter the backup passphrase. It is never stored in the app.';

  @override
  String get backupPassphraseLabel => 'Passphrase';

  @override
  String get backupPassphraseConfirm => 'Continue';

  @override
  String get emptyBackupExportNotice =>
      'Enter source text or a translation to back up.';

  @override
  String get exportedBackupNotice => 'Encrypted backup exported.';

  @override
  String get backupExportFailureNotice =>
      'Could not export the encrypted backup.';

  @override
  String get restoredBackupNotice => 'Encrypted backup restored.';

  @override
  String get restoreBackupFailureNotice =>
      'Could not restore the encrypted backup.';

  @override
  String get backupUnavailableNotice =>
      'Encrypted backup is unavailable on this device.';

  @override
  String get glossaryTitle => 'Glossary';

  @override
  String get glossaryAdd => 'Add term';

  @override
  String get glossaryEdit => 'Edit term';

  @override
  String get glossaryEmpty =>
      'No terms yet. Add a term to keep its wording consistent.';

  @override
  String get glossaryTerm => 'Term';

  @override
  String get glossaryRendering => 'Preferred rendering';

  @override
  String get glossaryAnyLanguage => 'Any';

  @override
  String get glossaryDelete => 'Delete term';

  @override
  String get glossarySave => 'Save';

  @override
  String get glossaryCancel => 'Cancel';

  @override
  String get glossaryPasteTerms => 'Paste terms';

  @override
  String get glossaryCopyTerms => 'Copy terms';

  @override
  String get glossaryPasteTitle => 'Paste glossary terms';

  @override
  String get glossaryPasteInput => 'Term list';

  @override
  String get glossaryPasteHint =>
      'One term per line: term, preferred rendering, source language and target language, separated by tabs. Trailing empty columns may be omitted.';

  @override
  String glossaryPasteSummary(int count) {
    return 'Terms ready to add: $count';
  }

  @override
  String glossaryPasteInvalid(int count) {
    return 'Lines that cannot be read: $count';
  }

  @override
  String get glossaryPasteAdd => 'Add terms';

  @override
  String get glossaryPasteNothingNew => 'No new terms to add.';

  @override
  String get glossaryCopied => 'Glossary copied.';

  @override
  String glossaryReviewHint(String details) {
    return 'Glossary: $details missing from the translation.';
  }

  @override
  String get importLocalPlamo => 'Import PLaMo from a local folder';

  @override
  String modelLocalImportDescription(String files) {
    return 'For personal use, supply your own PLaMo folder. Before displaying the terms, Kotoha asks permission to read and hash the model file:\n$files';
  }

  @override
  String get modelLocalFilesTitle => 'Pinned file digests';

  @override
  String modelLocalFileBinding(String path, int bytes, String sha256) {
    return 'File $path: $bytes bytes, SHA-256 $sha256';
  }

  @override
  String get modelLocalResourceLimitations =>
      'Peak memory requirements are unknown. Kotoha has not measured performance on this device.';

  @override
  String get subtitleTimingButton => 'Edit subtitle cues';

  @override
  String get subtitleTimingTitle => 'Edit subtitle cues';

  @override
  String subtitleTimingCueNumber(int number, int total) {
    return 'Cue $number of $total';
  }

  @override
  String get subtitleTimingStart => 'Start time';

  @override
  String get subtitleTimingEnd => 'End time';

  @override
  String get subtitleTimingSpeaker => 'Speaker (WebVTT)';

  @override
  String get subtitleTimingSpeakerInvalid =>
      'Use a single-line speaker name without &, <, or >.';

  @override
  String get subtitleTimingSpeakerUnsupported =>
      'Only a single whole-cue voice span can be edited here.';

  @override
  String get subtitleTimingWidth => 'Cue width (%)';

  @override
  String get subtitleTimingWidthHint =>
      '0–100; decimals are allowed. Blank uses the default 100%.';

  @override
  String get subtitleTimingWidthInvalid =>
      'Enter 0–100 (decimals are allowed); malformed or duplicate width settings cannot be changed.';

  @override
  String get subtitleTimingPreviousCue => 'Previous cue';

  @override
  String get subtitleTimingNextCue => 'Next cue';

  @override
  String get subtitleTimingSplitCue => 'Split at line break';

  @override
  String get subtitleTimingMergeNextCue => 'Merge with next cue';

  @override
  String get subtitleTimingInvalid =>
      'Enter valid timestamps in this file’s format and set the end time after the start time.';

  @override
  String get subtitleTimingApply => 'Apply cue edits';

  @override
  String get subtitleTimingChanged =>
      'The source changed. Cue edits were not applied.';

  @override
  String get subtitleTimingTooLarge =>
      'The edited subtitle exceeds the supported size and was not applied.';
}
