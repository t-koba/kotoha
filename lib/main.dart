import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:math' show Random;
import 'dart:ui' show AppExitResponse;

import 'package:file_selector_platform_interface/file_selector_platform_interface.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart'
    show
        AttributedString,
        LocaleStringAttribute,
        RenderAbstractViewport,
        ScrollCacheExtent,
        TextRange;
import 'package:flutter/services.dart';
import 'package:flutter/foundation.dart';

import 'android_draft_store.dart';
import 'apple_draft_store.dart';
import 'content_locale.dart';
import 'document_format_support.dart';
import 'pdf_document.dart';
import 'pdf_reading_order_dialog.dart';
import 'document_review_flags.dart';
import 'document_outline.dart';
import 'draft_file_store.dart';
import 'draft_store.dart';
import 'editor_config.dart';
import 'src/draft_controller.dart';
import 'lifecycle_resource_bridge.dart';
import 'first_strong_direction.dart';
import 'glossary_check.dart';
import 'glossary_transfer.dart';
import 'structured_json_panel.dart';
import 'structured_csv_panel.dart';
import 'structured_xml_panel.dart';
import 'text_find_replace.dart';
import 'l10n/app_localizations.dart';
import 'text_document_exporter.dart';
import 'text_document_picker.dart';
import 'workspace.dart';
import 'workspace_draft_store.dart';
import 'workspace_backup_service.dart';
import 'workspace_export.dart';
import 'model_capabilities.dart';
import 'consent_store.dart';
import 'android_local_translation.dart';
import 'model_terms_import.dart';
import 'model_file_integrity.dart';
import 'model_package_android.dart';
import 'model_registry.dart';
import 'execution_plan.dart';
import 'local_translation.dart';
import 'src/translation_prompting.dart';
import 'resource_controller.dart';
import 'segment_alignment.dart';
import 'subtitle_document.dart';
import 'windows_draft_store.dart';

part 'src/text_workspace_find_replace.dart';
part 'src/model_management_panel.dart';
part 'src/model_terms_review_dialog.dart';
part 'src/workspace_translation_fields.dart';
part 'src/backup_passphrase_dialog.dart';
part 'src/workspace_notices.dart';
part 'src/workspace_setup_keepalive.dart';
part 'src/workspace_backup.dart';
part 'src/draft_persistence.dart';
part 'src/stored_models_dialog.dart';
part 'src/workspace_transfer.dart';
part 'src/workspace_local_translation.dart';
part 'src/workspace_layout.dart';
part 'src/workspace_view.dart';
part 'src/workspace_batch.dart';
part 'src/workspace_lifecycle.dart';
part 'src/glossary_panel.dart';
part 'src/translation_segments_dialog.dart';
part 'src/subtitle_timing_dialog.dart';

void main() {
  LicenseRegistry.addLicense(() async* {
    const notices = {
      'Unicode data (bidi and llama.cpp)': 'Unicode-3.0.txt',
      'archive 4.7.1 additional upstream notices':
          'archive-4.7.1-LICENSE-other.md',
      'archive 4.7.1 zlib.js MIT license': 'archive-4.7.1-zlib.js-LICENSE.txt',
      'image 4.14.0 ported-source notices': 'image-4.14.0-LICENSE-other.md',
      'jni 1.1.2 native sources': 'jni-1.1.2-native.txt',
      'libsodium 1.0.21 native sources': 'libsodium-1.0.21-native.txt',
      // Registered in every build so native-runtime attribution is available
      // on each supported Android variant and on other platforms.
      'llama.cpp MIT license': 'llama.cpp-MIT.txt',
      'nlohmann/json native sources': 'nlohmann-json-native.txt',
      'LLVM runtime libraries for Android': 'LLVM-runtimes.txt',
      'Apache License 2.0 (native sources)': 'Apache-2.0.txt',
    };
    for (final notice in notices.entries) {
      yield LicenseEntryWithLineBreaks([
        notice.key,
      ], await rootBundle.loadString('assets/licenses/${notice.value}'));
    }
  });
  runApp(KotohaApp(draftStore: openProductionWorkspaceDraftStore()));
}

bool _sameWorkspaceDraft(TextWorkspaceDraft a, TextWorkspaceDraft b) {
  if (a.sourceLanguage != b.sourceLanguage ||
      a.sourceText != b.sourceText ||
      a.translations.length != b.translations.length ||
      !listEquals(a.glossary, b.glossary)) {
    return false;
  }
  for (var index = 0; index < a.translations.length; index++) {
    final left = a.translations[index];
    final right = b.translations[index];
    if (left.targetLanguage != right.targetLanguage ||
        left.text != right.text ||
        left.needsReview != right.needsReview) {
      return false;
    }
  }
  return true;
}

/// Returns the production encrypted-save store on Windows, Android and
/// Apple platforms, otherwise null.
///
/// Null means the encrypted-save feature is unavailable: callers show no
/// enabled Save action and never fall back to plaintext storage. Each check
/// uses both [defaultTargetPlatform] (test-overridable) and [Platform] so
/// host-side tests importing platform libraries never touch DPAPI, the
/// Keychain, Android Keystore or the profile directory.
WorkspaceDraftStore? openProductionWorkspaceDraftStore() {
  if (kIsWeb) return null;
  if (defaultTargetPlatform == TargetPlatform.android && Platform.isAndroid) {
    return const AndroidDraftStore();
  }
  if (defaultTargetPlatform == TargetPlatform.windows && Platform.isWindows) {
    return const WindowsDraftStore();
  }
  if (defaultTargetPlatform == TargetPlatform.macOS && Platform.isMacOS) {
    return const AppleDraftStore();
  }
  if (defaultTargetPlatform == TargetPlatform.iOS && Platform.isIOS) {
    return const AppleDraftStore();
  }
  return null;
}

PromptPolicy appPromptPolicyForPlatform({
  required bool isWeb,
  required bool isAndroid,
  bool androidLocalTranslationSupported = false,
}) => isWeb || !isAndroid || !androidLocalTranslationSupported
    ? const {}
    : userLocalPlamoPrompts;

class KotohaApp extends StatefulWidget {
  const KotohaApp({
    super.key,
    this.exportText = exportTextDocument,
    this.trustedModelManifestKeysJson = modelManifestTrustedKeysJson,
    this.promptPolicy,
    this.draftStore,
    this.backupService,
    this.exportBackup = exportBackupDocument,
  });

  final String trustedModelManifestKeysJson;

  /// Tests may override deployment policy; production selects the current platform.
  final PromptPolicy? promptPolicy;

  final Future<void> Function(String path, String text, bool replaceExisting)
  exportText;

  /// Injected encrypted-save store. Null means encrypted save is unavailable:
  /// the entry point supplies the production platform store and tests inject
  /// fakes or leave it null, so a widget test never touches DPAPI, the
  /// Keychain, the Android Keystore or the profile directory.
  final WorkspaceDraftStore? draftStore;

  /// Injected encrypted-backup service. Null resolves to the production
  /// backup service (or to unavailable on unsupported platforms). Tests inject fakes here.
  final WorkspaceBackupService? backupService;

  final Future<void> Function(
    String path,
    Stream<Uint8List> envelope,
    bool replaceExisting,
  )
  exportBackup;

  @override
  State<KotohaApp> createState() => _KotohaAppState();
}

class _KotohaAppState extends State<KotohaApp> {
  // Null follows the device's supported locales; an override lasts this session only.
  Locale? _locale;
  bool _androidLocalTranslationSupported = false;

  late final AppLifecycleListener _lifecycle;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(onStateChange: (_) => setState(() {}));
    if (!kIsWeb && Platform.isAndroid && widget.promptPolicy == null) {
      unawaited(_loadAndroidLocalTranslationSupport());
    }
  }

  Future<void> _loadAndroidLocalTranslationSupport() async {
    final supported = await AndroidLocalTranslation.isSupported();
    if (mounted && supported != _androidLocalTranslationSupported) {
      setState(() => _androidLocalTranslationSupported = supported);
    }
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
  }

  // Cover the navigator itself: dialogs, menus and selection overlays can
  // display private text even when the home route is already obscured.
  Widget _privacyShield(BuildContext context, Widget? child) => Stack(
    fit: StackFit.expand,
    children: [
      Focus(
        key: const ValueKey('workspace-keyboard-shield'),
        skipTraversal: true,
        onKeyEvent: (_, _) =>
            appResumed ? KeyEventResult.ignored : KeyEventResult.handled,
        child: AbsorbPointer(
          key: const ValueKey('workspace-input-shield'),
          absorbing: !appResumed,
          child: ExcludeSemantics(
            key: const ValueKey('workspace-semantics-shield'),
            excluding: !appResumed,
            child: child,
          ),
        ),
      ),
      if (!appResumed)
        Positioned.fill(
          child: ColoredBox(
            color: Theme.of(context).colorScheme.surface,
            child: Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Text(
                  AppLocalizations.of(context)!.inactiveDraftNotice,
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.bodyLarge,
                ),
              ),
            ),
          ),
        ),
    ],
  );

  @override
  Widget build(BuildContext context) => MaterialApp(
    builder: _privacyShield,
    onGenerateTitle: (context) => AppLocalizations.of(context)!.appTitle,
    locale: _locale,
    supportedLocales: AppLocalizations.supportedLocales,
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    debugShowCheckedModeBanner: false,
    theme: _themeFor(Brightness.light),
    darkTheme: _themeFor(Brightness.dark),
    themeMode: ThemeMode.system,
    home: TextWorkspacePage(
      onLocaleChanged: (locale) => setState(() => _locale = locale),
      exportText: widget.exportText,
      trustedModelManifestKeysJson: widget.trustedModelManifestKeysJson,
      promptPolicy:
          widget.promptPolicy ??
          appPromptPolicyForPlatform(
            isWeb: kIsWeb,
            isAndroid: !kIsWeb && Platform.isAndroid,
            androidLocalTranslationSupported: _androidLocalTranslationSupported,
          ),
      draftStore: widget.draftStore,
      backupService: widget.backupService,
      exportBackup: widget.exportBackup,
    ),
  );
}

ThemeData _themeFor(Brightness brightness) => ThemeData(
  colorScheme: ColorScheme.fromSeed(
    seedColor: const Color(0xFF315F58),
    brightness: brightness,
  ),
  useMaterial3: true,
);

class TextWorkspacePage extends StatefulWidget {
  const TextWorkspacePage({
    super.key,
    required this.onLocaleChanged,
    required this.trustedModelManifestKeysJson,
    this.exportText = exportTextDocument,
    this.draftStore,
    this.backupService,
    this.exportBackup = exportBackupDocument,
    this.modelSession,
    this.promptPolicy = const {},
  });

  final String trustedModelManifestKeysJson;
  final ValueChanged<Locale> onLocaleChanged;
  final Future<void> Function(String path, String text, bool replaceExisting)
  exportText;
  final WorkspaceDraftStore? draftStore;
  final WorkspaceBackupService? backupService;
  final Future<void> Function(
    String path,
    Stream<Uint8List> envelope,
    bool replaceExisting,
  )
  exportBackup;

  /// Empty by default for isolated page tests; the app root supplies its deployment policy.
  final PromptPolicy promptPolicy;

  /// Session override for tests; production leaves this null and the
  /// workspace owns a fresh volatile session.
  final ModelSession? modelSession;

  @override
  State<TextWorkspacePage> createState() => _TextWorkspacePageState();
}

class _TextWorkspacePageState extends State<TextWorkspacePage>
    with
        WidgetsBindingObserver,
        _FindReplaceInteractions,
        _BackupInteractions,
        _DraftPersistence,
        _WorkspaceTransfer,
        _WorkspaceLayout,
        _WorkspaceView,
        _WorkspaceBatch,
        _WorkspaceLifecycle {
  @override
  void didUpdateWidget(covariant TextWorkspacePage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!mapEquals(oldWidget.promptPolicy, widget.promptPolicy)) {
      _localTranslation = LocalTranslation(promptPolicy: widget.promptPolicy);
    }
  }

  @override
  late final _sourceLanguage = DraftController();
  @override
  late final _sourceText = DraftController();
  @override
  PdfDocumentLayout? _sourcePdfLayout;
  @override
  final FocusNode _addTranslationFocusNode = FocusNode();
  @override
  final FocusNode _sourceTextFocusNode = FocusNode();
  @override
  final FocusNode _imePersonalizedLearningFocusNode = FocusNode();
  @override
  final FocusScopeNode _workspaceFocusNode = FocusScopeNode(
    skipTraversal: true,
  );
  @override
  bool _allowImePersonalizedLearning = false;
  // One controller per workspace screen, built from deployment policy only.
  @override
  final ResourceController _resourceController = ResourceController(
    ResourceConfig(
      hostMemoryBudgetBytes: resourceHostMemoryBudgetBytes,
      acceleratorMemoryBudgetBytes: resourceAcceleratorMemoryBudgetBytes,
      maxQueuedJobs: resourceMaxQueuedJobs,
      idleDuration: Duration(seconds: resourceIdleSeconds),
      qualityPolicy: resourceQualityPolicy,
      thermalRetreatAt: resourceThermalRetreatAt,
      retreatInLowPower: resourceRetreatInLowPower,
      retreatOnSaturatedLoad: resourceRetreatOnSaturatedLoad,
      retreatOnBackgroundPriority: resourceRetreatOnBackgroundPriority,
    ),
  );
  @override
  late final LifecycleResourceBridge _lifecycleResourceBridge =
      LifecycleResourceBridge(_resourceController);
  @override
  bool _importing = false;
  // Import feedback lives in the source panel so it never joins the
  // ScaffoldMessenger queue behind another visible notice.
  // Import feedback lives in the source panel: one holder; calls use its
  // current generation.
  @override
  final _sourceImportNotice = _TimedNotice();
  bool _modelBusy = false;
  @override
  bool get _modelActionsDisabled => _modelBusy || _importing;

  @override
  void _onModelBusyChanged(bool busy) {
    if (!mounted || _modelBusy == busy) return;
    setState(() => _modelBusy = busy);
    if (!busy) _drainPendingSharedText();
  }

  @override
  final _sourceGeneration = ValueNotifier(0);
  @override
  _RemovedTranslation? _lastRemoval;
  @override
  late List<_TranslationFields> _translations = [_newTranslation()];

  @override
  _TranslationFields _newTranslation([ManualTranslationDraft? draft]) =>
      _TranslationFields(
        sourceGeneration: _sourceGeneration,
        needsReview: draft?.needsReview ?? false,
        languageText: draft?.targetLanguage ?? '',
        bodyText: draft?.text ?? '',
      );

  /// A programmatic document replacement bypasses TextField.onChanged, so it
  /// must clear find feedback itself. Callers own the surrounding setState.
  @override
  void _replaceSourceDocument(String text) {
    final generation = _sourceGeneration.value;
    _sourcePdfLayout = null;
    _sourceText.replaceText(text);
    // A replacement is a fresh snapshot even when the text listener saw
    // no difference. Never carry approval or an active job across documents.
    if (_sourceGeneration.value == generation) _sourceGeneration.value++;
    _documentRevision++;
    _clearFindFeedback();
  }
}

class _TemporaryDraftNotice extends StatelessWidget {
  const _TemporaryDraftNotice({required this.canSave});

  /// Whether a protected draft store is available, so saving is offered.
  final bool canSave;

  @override
  Widget build(BuildContext context) {
    final strings = AppLocalizations.of(context)!;
    final notice = canSave
        ? strings.temporaryDraftSaveAvailableNotice
        : strings.temporaryDraftNotice;
    return Semantics(
      label: notice,
      container: true,
      liveRegion: true,
      excludeSemantics: true,
      child: Material(
        color: Theme.of(context).colorScheme.tertiaryContainer,
        borderRadius: BorderRadius.circular(8),
        child: Padding(padding: const EdgeInsets.all(12), child: Text(notice)),
      ),
    );
  }
}
