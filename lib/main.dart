import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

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
import 'src/posix_draft_store.dart';
import 'content_locale.dart';
import 'document_format_support.dart';
import 'document_outline.dart';
import 'draft_file_store.dart';
import 'draft_store.dart';
import 'editor_config.dart';
import 'lifecycle_resource_bridge.dart';
import 'first_strong_direction.dart';
import 'structured_json_panel.dart';
import 'text_find_replace.dart';
import 'l10n/app_localizations.dart';
import 'text_document_exporter.dart';
import 'text_document_picker.dart';
import 'workspace.dart';
import 'workspace_backup_service.dart';
import 'workspace_export.dart';
import 'model_capabilities.dart';
import 'model_terms_import.dart';
import 'model_file_integrity.dart';
import 'model_package_android.dart';
import 'model_registry.dart';
import 'resource_controller.dart';
import 'windows_draft_store.dart';

const ValueKey<String> _modelConsentStatusKey = ValueKey(
  'model-consent-status',
);
const ValueKey<String> _modelIntegritySuccessKey = ValueKey(
  'model-integrity-success',
);
const ValueKey<String> _modelIntegrityFailureKey = ValueKey(
  'model-integrity-failure',
);
const ValueKey<String> _modelBindingFailureKey = ValueKey(
  'model-binding-failure',
);
const ValueKey<String> _modelBindingInUseKey = ValueKey('model-binding-in-use');
const ValueKey<String> _modelStorageStatusKey = ValueKey(
  'model-storage-status',
);
final _modelFilePolicy = ModelFileIntegrityPolicy(
  maxFiles: modelVerificationMaxFiles,
  maxFileBytes: modelVerificationMaxFileBytes,
  maxTotalBytes: modelVerificationMaxTotalBytes,
);

// Model feedback is a typed screen-owned status: its key keeps the identity
// of the reported outcome without putting it in the shared notice queue.
class _ModelStatus {
  const _ModelStatus(this.key, this.message);

  final ValueKey<String> key;
  final String message;
}

void main() {
  LicenseRegistry.addLicense(() async* {
    const notices = {
      'Unicode Bidi Data': 'Unicode-3.0.txt',
      'archive 4.7.1 additional upstream notices':
          'archive-4.7.1-LICENSE-other.md',
      'archive 4.7.1 zlib.js MIT license': 'archive-4.7.1-zlib.js-LICENSE.txt',
      'jni 1.1.2 native sources': 'jni-1.1.2-native.txt',
      'libsodium 1.0.21 native sources': 'libsodium-1.0.21-native.txt',
    };
    for (final notice in notices.entries) {
      yield LicenseEntryWithLineBreaks([
        notice.key,
      ], await rootBundle.loadString('assets/licenses/${notice.value}'));
    }
  });
  runApp(const KotohaApp());
}

bool _sameWorkspaceDraft(TextWorkspaceDraft a, TextWorkspaceDraft b) {
  if (a.sourceLanguage != b.sourceLanguage ||
      a.sourceText != b.sourceText ||
      a.translations.length != b.translations.length) {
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

/// Encrypted workspace persistence boundary for the text workspace.
///
/// Keep a platform facade, not a live key. Each operation runs under the
/// profile lock and clears its key afterwards.
/// Only the first explicit save may initialize a missing key.
abstract interface class WorkspaceDraftStore {
  Future<DraftSnapshot?> load();
  Future<DraftSnapshot?> inspectPending();
  Future<String?> pendingRevision();
  Future<bool> pendingIsEmpty();
  Future<String> save(
    TextWorkspaceDraft draft, {
    required String? expectedRevision,
  });
  Future<String> resumePending({
    required String pendingRevision,
    required String? expectedRevision,
  });
  Future<void> discardPending({
    required String pendingRevision,
    required String? expectedRevision,
  });
  Future<void> preservePending({required String pendingRevision});
}

final class _WindowsWorkspaceDraftStore implements WorkspaceDraftStore {
  const _WindowsWorkspaceDraftStore(this._inner);

  final WindowsDraftStore _inner;

  @override
  Future<DraftSnapshot?> load() => _inner.load();

  @override
  Future<DraftSnapshot?> inspectPending() => _inner.inspectPending();

  @override
  Future<String?> pendingRevision() => _inner.pendingRevision();

  @override
  Future<bool> pendingIsEmpty() => _inner.pendingIsEmpty();

  @override
  Future<String> save(
    TextWorkspaceDraft draft, {
    required String? expectedRevision,
  }) => _inner.save(draft, expectedRevision: expectedRevision);

  @override
  Future<String> resumePending({
    required String pendingRevision,
    required String? expectedRevision,
  }) => _inner.resumePending(
    pendingRevision: pendingRevision,
    expectedRevision: expectedRevision,
  );

  @override
  Future<void> discardPending({
    required String pendingRevision,
    required String? expectedRevision,
  }) => _inner.discardPending(
    pendingRevision: pendingRevision,
    expectedRevision: expectedRevision,
  );

  @override
  Future<void> preservePending({required String pendingRevision}) =>
      _inner.preservePending(pendingRevision: pendingRevision);
}

final class _AndroidWorkspaceDraftStore extends _PosixWorkspaceDraftStore {
  const _AndroidWorkspaceDraftStore() : super(const AndroidDraftStore());
}

final class _AppleWorkspaceDraftStore extends _PosixWorkspaceDraftStore {
  const _AppleWorkspaceDraftStore() : super(const AppleDraftStore());
}

sealed class _PosixWorkspaceDraftStore implements WorkspaceDraftStore {
  const _PosixWorkspaceDraftStore(this._inner);

  final PosixDraftStore _inner;

  @override
  Future<DraftSnapshot?> load() => _inner.load();

  @override
  Future<DraftSnapshot?> inspectPending() => _inner.inspectPending();

  @override
  Future<String?> pendingRevision() => _inner.pendingRevision();

  @override
  Future<bool> pendingIsEmpty() => _inner.pendingIsEmpty();

  @override
  Future<String> save(
    TextWorkspaceDraft draft, {
    required String? expectedRevision,
  }) => _inner.save(draft, expectedRevision: expectedRevision);

  @override
  Future<String> resumePending({
    required String pendingRevision,
    required String? expectedRevision,
  }) => _inner.resumePending(
    pendingRevision: pendingRevision,
    expectedRevision: expectedRevision,
  );

  @override
  Future<void> discardPending({
    required String pendingRevision,
    required String? expectedRevision,
  }) => _inner.discardPending(
    pendingRevision: pendingRevision,
    expectedRevision: expectedRevision,
  );

  @override
  Future<void> preservePending({required String pendingRevision}) =>
      _inner.preservePending(pendingRevision: pendingRevision);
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
    return const _AndroidWorkspaceDraftStore();
  }
  if (defaultTargetPlatform == TargetPlatform.windows && Platform.isWindows) {
    return _WindowsWorkspaceDraftStore(const WindowsDraftStore());
  }
  if (defaultTargetPlatform == TargetPlatform.macOS && Platform.isMacOS) {
    return const _AppleWorkspaceDraftStore();
  }
  if (defaultTargetPlatform == TargetPlatform.iOS && Platform.isIOS) {
    return const _AppleWorkspaceDraftStore();
  }
  return null;
}

class KotohaApp extends StatefulWidget {
  const KotohaApp({
    super.key,
    this.exportText = exportTextDocument,
    this.trustedModelManifestKeysJson = modelManifestTrustedKeysJson,
    this.draftStore,
    this.backupService,
    this.exportBackup = exportBackupDocument,
  });

  final String trustedModelManifestKeysJson;

  final Future<void> Function(String path, String text, bool replaceExisting)
  exportText;

  /// Injected encrypted-save store. Null resolves to the production platform
  /// store (or to unavailable on unsupported platforms). Tests inject fakes here.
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

  @override
  Widget build(BuildContext context) => MaterialApp(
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

  @override
  State<TextWorkspacePage> createState() => _TextWorkspacePageState();
}

typedef _StoredModelAction = (ModelPackageIdentity, bool delete);

class _StoredModelsDialog extends StatefulWidget {
  const _StoredModelsDialog();

  @override
  State<_StoredModelsDialog> createState() => _StoredModelsDialogState();
}

class _StoredModelsDialogState extends State<_StoredModelsDialog> {
  String? _after;
  late Future<StoredModelPage> _page = AndroidPackageReader.listStored();

  void _list(String? after) {
    setState(() {
      _after = after;
      _page = AndroidPackageReader.listStored(afterManifestDigest: after);
    });
  }

  @override
  Widget build(BuildContext context) {
    final strings = AppLocalizations.of(context)!;
    return FutureBuilder<StoredModelPage>(
      future: _page,
      builder: (context, snapshot) {
        final page = snapshot.connectionState == ConnectionState.done
            ? snapshot.data
            : null;
        return AlertDialog(
          title: Text(strings.storedModelPackages),
          content: SizedBox(
            width: 480,
            child: page == null
                ? snapshot.hasError
                      ? Text(strings.modelStoredListFailure)
                      : const LinearProgressIndicator()
                : page.items.isEmpty
                ? Text(
                    _after == null
                        ? strings.modelStoredEmpty
                        : strings.modelStoredEnd,
                  )
                : SizedBox(
                    height: 320,
                    child: ListView.separated(
                      key: ValueKey(_after),
                      shrinkWrap: true,
                      itemCount: page.items.length,
                      separatorBuilder: (_, _) => const Divider(),
                      itemBuilder: (context, index) {
                        final package = page.items[index];
                        return Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(package.modelId),
                            Text(
                              strings.modelManifestDigest(
                                package.manifestDigest,
                              ),
                            ),
                            Wrap(
                              children: [
                                TextButton(
                                  onPressed: () =>
                                      Navigator.pop(context, (package, false)),
                                  child: Text(strings.reviewStoredModel),
                                ),
                                TextButton(
                                  onPressed: () =>
                                      Navigator.pop(context, (package, true)),
                                  child: Text(strings.deleteStoredModel),
                                ),
                              ],
                            ),
                          ],
                        );
                      },
                    ),
                  ),
          ),
          actions: [
            if (_after != null)
              TextButton(
                onPressed: page != null || snapshot.hasError
                    ? () => _list(null)
                    : null,
                child: Text(strings.modelStoredFirstPage),
              ),
            if (page != null && page.hasMore && page.items.isNotEmpty)
              TextButton(
                onPressed: () => _list(page.items.last.manifestDigest),
                child: Text(strings.modelStoredNextPage),
              ),
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: Text(MaterialLocalizations.of(context).closeButtonLabel),
            ),
          ],
        );
      },
    );
  }
}

class _BackupPassphraseDialog extends StatefulWidget {
  const _BackupPassphraseDialog();

  @override
  State<_BackupPassphraseDialog> createState() =>
      _BackupPassphraseDialogState();
}

class _BackupPassphraseDialogState extends State<_BackupPassphraseDialog> {
  late final TextEditingController _controller = TextEditingController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final strings = AppLocalizations.of(context)!;
    return AlertDialog(
      title: Text(strings.backupPassphraseTitle),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(strings.backupPassphraseQuestion),
          const SizedBox(height: 12),
          Semantics(
            identifier: 'backup-passphrase-field',
            child: TextField(
              key: const ValueKey('backup-passphrase-field'),
              controller: _controller,
              obscureText: true,
              autocorrect: false,
              enableSuggestions: false,
              decoration: InputDecoration(
                labelText: strings.backupPassphraseLabel,
                border: const OutlineInputBorder(),
              ),
            ),
          ),
        ],
      ),
      actions: [
        TextButton(
          key: const ValueKey('backup-passphrase-cancel'),
          onPressed: () => Navigator.pop(context),
          child: Text(strings.cancelImport),
        ),
        TextButton(
          key: const ValueKey('backup-passphrase-confirm'),
          onPressed: () => Navigator.pop(context, _controller.text),
          child: Text(strings.backupPassphraseConfirm),
        ),
      ],
    );
  }
}

/// Snapshot plus mutation watchers for one guarded workspace replacement.
///
/// One auto-dismiss notice channel: a message, its dismissal timer and a
/// generation so an outcome from an earlier attempt cannot replace or clear
/// feedback belonging to a newer one. Unguarded channels (draft save,
/// source import) use the holder's current generation at the call site, so
/// the guard always passes; guarded channels (restore, backup) increment the
/// generation per attempt and pass it through. The holder takes mounted and
/// setState entry points from the owning state so the timing semantics stay
/// in one place.
class _TimedNotice {
  String? message;
  Timer? timer;
  int generation = 0;

  int nextGeneration() => ++generation;

  bool isCurrent(int value) => value == generation;

  void clear(
    int generation, {
    required bool Function() isMounted,
    required void Function(void Function()) markDirty,
  }) {
    if (!isMounted() || !isCurrent(generation)) return;
    timer?.cancel();
    timer = null;
    if (message != null) {
      markDirty(() {
        message = null;
      });
    }
  }

  void show(
    String text,
    int generation, {
    required bool Function() isMounted,
    required void Function(void Function()) markDirty,
  }) {
    if (!isMounted() || !isCurrent(generation)) return;
    clear(generation, isMounted: isMounted, markDirty: markDirty);
    if (!isMounted()) return;
    markDirty(() {
      message = text;
    });
    timer = Timer(const Duration(seconds: 4), () {
      timer = null;
      if (!isMounted() || !isCurrent(generation)) return;
      markDirty(() {
        message = null;
      });
    });
  }

  void dispose() {
    timer?.cancel();
    timer = null;
  }
}

/// One auto-dismiss notice banner shared by the four notice channels.
class _NoticeBanner extends StatelessWidget {
  const _NoticeBanner({required this.message, required this.textKey});

  final String message;
  final Key textKey;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Semantics(
        container: true,
        liveRegion: true,
        label: message,
        excludeSemantics: true,
        child: Text(message, key: textKey),
      ),
    );
  }
}

/// Both restore routes capture this while their decoding/authentication is in
/// flight. The guard owns the draft snapshot, the mutation counter and the
/// controller watchers; routes keep their lock, notice channel, disclosures
/// and error mapping.
class _RestoreGuard {
  _RestoreGuard(this.before, this.mutationsBefore, this.watchers);

  final TextWorkspaceDraft before;
  final int mutationsBefore;
  final List<({_DraftController controller, VoidCallback listener})> watchers;
}

class _TextWorkspacePageState extends State<TextWorkspacePage>
    with WidgetsBindingObserver {
  late final _sourceLanguage = _DraftController(() => _appResumed);
  late final _sourceText = _DraftController(() => _appResumed);
  late final _findQuery = _DraftController(() => _appResumed);
  late final _findReplacement = _DraftController(() => _appResumed);
  bool _findReplaceOpen = false;
  Object? _selectedFindTarget;
  int _findCount = 0;
  _FindStatus _findStatus = _FindStatus.none;
  String _findStatusQuery = '';
  // Removing a found card clears find feedback. Remember its query while the
  // panel stays open so Escape can still hand focus to a stable widget.
  String? _removedFoundQuery;
  String _findQueryText = '';
  bool _findSubmitWasComposing = false;
  final FocusNode _addTranslationFocusNode = FocusNode();
  final FocusNode _sourceTextFocusNode = FocusNode();
  final FocusNode _imePersonalizedLearningFocusNode = FocusNode();
  final FocusNode _findQueryFocusNode = FocusNode();
  final FocusNode _findTargetFocusNode = FocusNode();
  final FocusNode _findToggleFocusNode = FocusNode();
  final FocusScopeNode _workspaceFocusNode = FocusScopeNode(
    skipTraversal: true,
  );
  bool _allowImePersonalizedLearning = false;
  bool _appResumed = true;
  // One controller per workspace screen, built from deployment policy only.
  // This records lifecycle decisions; the app loads no engine or model.
  final ResourceController _resourceController = ResourceController(
    ResourceConfig(
      hostMemoryBudgetBytes: resourceHostMemoryBudgetBytes,
      acceleratorMemoryBudgetBytes: resourceAcceleratorMemoryBudgetBytes,
      maxQueuedJobs: resourceMaxQueuedJobs,
      idleDuration: Duration(seconds: resourceIdleSeconds),
      qualityPolicy: resourceQualityPolicy,
    ),
  );
  late final LifecycleResourceBridge _lifecycleResourceBridge =
      LifecycleResourceBridge(_resourceController);
  bool _importing = false;
  // Restore feedback lives in the workspace panel: one holder owns the
  // message, timer and generation.
  final _restoreNotice = _TimedNotice();
  // Encrypted-backup feedback lives in the workspace panel: one holder
  // owns the message, timer and generation.
  final _backupNotice = _TimedNotice();
  // Null means encrypted backup is unavailable: no enabled backup action is
  // shown and plaintext is never written as a fallback.
  WorkspaceBackupService? _backupService;
  // Crypto worker/provider readiness: null while the probe is in flight,
  // true when the worker answered, false when it is unavailable.
  bool? _backupReady;
  // Single in-flight owner for backup export/restore: while true both
  // backup buttons stay disabled, and a superseded run must not open
  // pickers or write/apply after an await. The generation names the owner.
  bool _backupBusy = false;
  int _backupOperationGeneration = 0;
  // The revision belongs to the same store for the lifetime of this page.
  WorkspaceDraftStore? _draftStore;
  String? _draftRevision;
  bool _draftLoading = true;
  bool _draftSaving = false;
  // Draft-save feedback: one holder; calls use its current generation.
  final _draftNotice = _TimedNotice();
  // Monotonic record of user edits while a restore is in flight. A field
  // can be typed into and reverted, so the draft alone cannot tell an
  // editor raced the picker/read from one that never changed.
  int _workspaceMutationCount = 0;
  // Increment only for whole-source replacements: the JSON editor uses this
  // to discard pending edits when another document has identical bytes.
  int _documentRevision = 0;
  // Import feedback lives in the source panel so it never joins the
  // ScaffoldMessenger queue behind another visible notice.
  // Import feedback lives in the source panel: one holder; calls use its
  // current generation.
  final _sourceImportNotice = _TimedNotice();
  bool _modelBusy = false;
  bool get _modelActionsDisabled => _modelBusy || _importing;
  ModelTermsImport get _modelTermsImporter =>
      ModelTermsImport(trustedKeysJson: widget.trustedModelManifestKeysJson);
  // Volatile session-only digest binding; never persisted. Cleared on a new,
  // declined, failed, or released review and on dispose.
  EphemeralModelAuthorization? _sessionModelAuthorization;
  // Volatile digest bindings from accepted, integrity-checked reviews. No
  // file is read here, no engine is started and nothing is persisted.
  final ModelRegistry _modelRegistry = ModelRegistry();
  // Model feedback lives on this screen, not in the messenger queue, so
  // retiring a stale status never drops an unrelated workspace notice. The
  // generation stops an earlier status's timer from clearing a newer one.
  _ModelStatus? _modelStatus;
  Timer? _modelStatusTimer;
  int _modelStatusGeneration = 0;
  final GlobalKey _modelStatusVisibilityKey = GlobalKey(
    debugLabel: 'model-status-visibility',
  );
  final _sourceGeneration = ValueNotifier(0);
  _RemovedTranslation? _lastRemoval;
  late List<_TranslationFields> _translations = [_newTranslation()];

  _TranslationFields _newTranslation([ManualTranslationDraft? draft]) =>
      _TranslationFields(
        inputEnabled: () => _appResumed,
        sourceGeneration: _sourceGeneration,
        needsReview: draft?.needsReview ?? false,
        languageText: draft?.targetLanguage ?? '',
        bodyText: draft?.text ?? '',
      );

  @override
  void initState() {
    super.initState();
    // Controller changes include imports and replacements, but selection and
    // composing range updates alone do not invalidate translations.
    for (final controller in [_sourceText, _sourceLanguage]) {
      var previous = controller.text;
      controller.addListener(() {
        if (controller.text == previous) return;
        previous = controller.text;
        _sourceGeneration.value++;
      });
    }
    _findQuery.addListener(_onFindQueryChanged);
    _selectedFindTarget ??= _FindTargetSource.source;
    WidgetsBinding.instance.addObserver(this);
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    if (lifecycle != null) {
      _appResumed = lifecycle == AppLifecycleState.resumed;
    }
    _backupService =
        widget.backupService ?? openProductionWorkspaceBackupService();
    final backupService = _backupService;
    if (backupService != null) {
      unawaited(() async {
        bool ready;
        try {
          ready = await backupService.probeReady();
        } catch (_) {
          ready = false;
        }
        if (!mounted) return;
        setState(() => _backupReady = ready);
      }());
    }
    _logAccessibilityState('init');
    unawaited(_startDraftRestore());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final resumed = state == AppLifecycleState.resumed;
    if (_appResumed != resumed) setState(() => _appResumed = resumed);
    _logAccessibilityState('lifecycle-${state.name}');
    _lifecycleResourceBridge.onLifecycleChange(state);
  }

  @override
  void didChangeAccessibilityFeatures() {
    _logAccessibilityState('accessibility-features');
  }

  void _logAccessibilityState(String event) {
    if (!kDebugMode) return;
    final binding = WidgetsBinding.instance;
    debugPrint(
      'KotohaAccessibilityState event=$event '
      'lifecycle=${binding.lifecycleState?.name ?? 'unknown'} '
      'appResumed=$_appResumed '
      'semanticsEnabled=${binding.platformDispatcher.semanticsEnabled}',
    );
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _forgetModelBinding();
    _sessionModelAuthorization = null;
    _sourceImportNotice.dispose();
    _restoreNotice.dispose();
    _backupNotice.dispose();
    _draftNotice.dispose();
    _modelStatusTimer?.cancel();
    _sourceLanguage.dispose();
    _sourceText.dispose();
    _sourceGeneration.dispose();
    _findQuery.removeListener(_onFindQueryChanged);
    _findQuery.dispose();
    _findReplacement.dispose();
    _addTranslationFocusNode.dispose();
    _sourceTextFocusNode.dispose();
    _imePersonalizedLearningFocusNode.dispose();
    _findQueryFocusNode.dispose();
    _findTargetFocusNode.dispose();
    _findToggleFocusNode.dispose();
    _workspaceFocusNode.dispose();
    for (final translation in _translations) {
      translation.dispose();
    }
    super.dispose();
  }

  void _addTranslation() {
    _workspaceMutationCount++;
    setState(() => _translations.add(_newTranslation()));
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _addTranslationFocusNode.requestFocus();
    });
  }

  Future<void> _importSource() async {
    if (_modelActionsDisabled) {
      return;
    }
    _clearSourceImportNotice();
    setState(() => _importing = true);
    // Watch text edits, not selection/focus changes caused by the OS dialog.
    final snapshot = _sourceText.text;
    var sourceChanged = false;
    void watchSource() {
      if (_sourceText.text != snapshot) sourceChanged = true;
    }

    _sourceText.addListener(watchSource);
    try {
      final file = await pickTextDocument();
      if (!mounted || file == null) return;
      // The OS filter is advisory. Reject unsupported names before reading.
      final name = file.name.toLowerCase();
      if (!['.txt', '.md', '.markdown'].any(name.endsWith)) {
        throw const UnsupportedTextDocument();
      }
      // Desktop reads in place; mobile returns only in-memory bytes.
      // utf8.decode is strict by default and strips a leading UTF-8 BOM.
      final text = utf8.decode(await file.readAsBytes(), allowMalformed: false);
      if (!mounted) return;
      if (sourceChanged || _sourceText.text != snapshot) {
        _showSourceImportNotice(
          AppLocalizations.of(context)!.importSourceChangedNotice,
        );
        return;
      }
      if (snapshot.isNotEmpty) {
        final strings = AppLocalizations.of(context)!;
        final replace = await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            title: Text(strings.replaceSourceTitle),
            content: Text(strings.replaceSourceQuestion),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: Text(strings.cancelImport),
              ),
              TextButton(
                onPressed: () => Navigator.pop(context, true),
                child: Text(strings.replaceSource),
              ),
            ],
          ),
        );
        if (!mounted || replace != true) return;
      }
      if (sourceChanged || _sourceText.text != snapshot) {
        _showSourceImportNotice(
          AppLocalizations.of(context)!.importSourceChangedNotice,
        );
        return;
      }
      setState(() => _replaceDocumentText(_sourceText, text));
    } on TextDocumentTooLarge {
      if (mounted) {
        _showSourceImportNotice(
          AppLocalizations.of(context)!.importSourceTooLargeNotice,
        );
      }
    } on Exception {
      if (mounted) {
        _showSourceImportNotice(
          AppLocalizations.of(context)!.importFailureNotice,
        );
      }
    } finally {
      _sourceText.removeListener(watchSource);
      if (mounted) setState(() => _importing = false);
    }
  }

  Future<void> _showCoveredFiles(BuildContext context, TermsDocument document) {
    final title = AppLocalizations.of(context)!
        .modelCoveredFilesTitle(document.id);
    return showDialog<void>(
      context: context,
      builder: (context) => Dialog(
        child: SizedBox(
          width: 560,
          child: Column(
            children: [
              Expanded(
                child: ListView.builder(
                  padding: const EdgeInsets.all(20),
                  itemCount: document.coveredFiles.length + 1,
                  itemBuilder: (context, index) {
                    if (index == 0) {
                      return Semantics(
                        namesRoute: true,
                        header: true,
                        child: Text(
                          title,
                          style: Theme.of(context).textTheme.titleMedium,
                        ),
                      );
                    }
                    // Quotes cannot occur in validated paths. Keep spaces and
                    // punctuation literal and each path in its own row.
                    return Padding(
                      padding: const EdgeInsets.only(top: 12),
                      child: Text(
                        '"${document.coveredFiles[index - 1]}"',
                        textDirection: TextDirection.ltr,
                        style: const TextStyle(fontFamily: 'monospace'),
                      ),
                    );
                  },
                ),
              ),
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: Text(MaterialLocalizations.of(context).closeButtonLabel),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<bool> _reviewModelTerms(
    VerifiedTerms review, {
    bool inspectOnly = false,
  }) async {
    final strings = AppLocalizations.of(context)!;
    return await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            scrollable: true,
            title: Text(strings.modelTermsTitle(review.modelName)),
            content: SizedBox(
              width: 560,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(strings.modelRuntimeDisabled),
                  const SizedBox(height: 8),
                  Text(strings.modelIntegrityOnly),
                  const SizedBox(height: 8),
                  Text(strings.modelPackageId(review.modelId)),
                  const SizedBox(height: 4),
                  Text(strings.modelDeclaredPublisher(review.publisher)),
                  const SizedBox(height: 8),
                  Text(
                    strings.modelAllTermsVerified(
                      review.verifiedTermsFileCount,
                    ),
                  ),
                  if (review.capabilities.tasks.isNotEmpty) ...[
                    const SizedBox(height: 12),
                    Text(
                      strings.modelDeclaredCapabilitiesTitle,
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                    Text(strings.modelDeclaredCapabilitiesNote),
                    for (final task in review.capabilities.tasks) ...[
                      const SizedBox(height: 4),
                      Text(strings.modelDeclaredCapability(task.id)),
                      for (final route in task.routes) ...[
                        const SizedBox(height: 4),
                        Text(switch (route.evidence) {
                          DeclaredRouteEvidence.provider =>
                            strings.modelDeclaredRouteProvider(
                              route.source,
                              route.target,
                            ),
                          DeclaredRouteEvidence.evaluation =>
                            strings.modelDeclaredRouteEvaluation(
                              route.source,
                              route.target,
                            ),
                          DeclaredRouteEvidence.user =>
                            strings.modelDeclaredRouteUser(
                              route.source,
                              route.target,
                            ),
                        }),
                      ],
                    ],
                  ],
                  const SizedBox(height: 12),
                  Text(
                    strings.modelDeclaredResourcesTitle,
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  Text(strings.modelDeclaredResourcesNote),
                  const SizedBox(height: 4),
                  Text(
                    strings.modelDeclaredStorageBytes(
                      review.capabilities.resources.storageBytes,
                    ),
                  ),
                  Text(
                    strings.modelDeclaredPeakHostBytes(
                      review.capabilities.resources.peakHostBytes,
                    ),
                  ),
                  Text(
                    strings.modelDeclaredPeakAcceleratorBytes(
                      review.capabilities.resources.peakAcceleratorBytes,
                    ),
                  ),
                  Text(
                    review.capabilities.resources.basis == 'measured'
                        ? strings.modelDeclaredResourcesBasisMeasured
                        : strings.modelDeclaredResourcesBasisDeclared,
                  ),
                  for (final document in review.documents) ...[
                    const SizedBox(height: 12),
                    Text(
                      document.id,
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                    TextButton(
                      onPressed: () => _showCoveredFiles(context, document),
                      child: Text(
                        strings.modelCoveredFiles(
                          document.id,
                          document.coveredFiles.length,
                        ),
                      ),
                    ),
                    SelectableText(document.text),
                    if (document.usageRequirements.isNotEmpty) ...[
                      Text(strings.modelUsageRequirements),
                      for (final value in document.usageRequirements)
                        Text('• $value'),
                    ],
                    if (document.attributions.isNotEmpty) ...[
                      Text(strings.modelAttributions),
                      for (final value in document.attributions)
                        Text('• $value'),
                    ],
                  ],
                ],
              ),
            ),
            actions: inspectOnly
                ? [
                    TextButton(
                      onPressed: () => Navigator.pop(context),
                      child: Text(
                        MaterialLocalizations.of(context).closeButtonLabel,
                      ),
                    ),
                  ]
                : [
                    TextButton(
                      key: const ValueKey('decline-model-terms'),
                      onPressed: () => Navigator.pop(context, false),
                      child: Text(strings.modelDecline),
                    ),
                    FilledButton(
                      key: const ValueKey('accept-model-terms'),
                      onPressed: () => Navigator.pop(context, true),
                      child: Text(strings.modelAccept),
                    ),
                  ],
          ),
        ) ??
        false;
  }

  void _removeCurrentModelStatus() {
    // A new review invalidates the feedback for the old binding. Only this
    // screen's status is retired; unrelated notices are left alone.
    _clearModelStatus(++_modelStatusGeneration);
  }

  /// Forgets the active in-memory binding when nothing references it.
  /// Returns false when the registry refuses removal: the binding then stays
  /// active and the caller must keep the session authorization as well.
  bool _forgetModelBinding() {
    final activeId = _modelRegistry.activeId;
    if (activeId == null) return true;
    try {
      _modelRegistry.deactivate();
      _modelRegistry.remove(activeId);
      return true;
    } on ModelRegistryException {
      return false;
    }
  }

  void _showModelBindingFailure() {
    final strings = AppLocalizations.of(context)!;
    _showModelStatus(_modelBindingFailureKey, strings.modelBindingFailed);
  }

  // Only the status this screen owns is retired here: no SnackBar queue and
  // no notice another caller showed is touched.
  void _clearModelStatus(int generation) {
    if (!mounted || generation != _modelStatusGeneration) return;
    _modelStatusTimer?.cancel();
    _modelStatusTimer = null;
    if (_modelStatus != null) {
      setState(() => _modelStatus = null);
    }
  }

  void _showModelStatus(ValueKey<String> key, String message) {
    if (!mounted) return;
    final generation = ++_modelStatusGeneration;
    _clearModelStatus(generation);
    if (!mounted) return;
    final status = _ModelStatus(key, message);
    setState(() => _modelStatus = status);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || generation != _modelStatusGeneration) return;
      final statusContext = _modelStatusVisibilityKey.currentContext;
      if (statusContext == null || !statusContext.mounted) return;
      final statusBox = statusContext.findRenderObject() as RenderBox?;
      final viewport = statusBox == null
          ? null
          : RenderAbstractViewport.of(statusBox) as RenderBox?;
      if (statusBox == null || viewport == null) return;
      final statusRect = statusBox.localToGlobal(Offset.zero) & statusBox.size;
      final viewportRect = viewport.localToGlobal(Offset.zero) & viewport.size;
      final fullyVisible =
          statusRect.top >= viewportRect.top &&
          statusRect.bottom <= viewportRect.bottom &&
          statusRect.left >= viewportRect.left &&
          statusRect.right <= viewportRect.right;
      if (!fullyVisible) {
        Scrollable.ensureVisible(statusContext, duration: Duration.zero);
      }
    });
    _modelStatusTimer = Timer(const Duration(seconds: 4), () {
      _modelStatusTimer = null;
      _clearModelStatus(generation);
    });
  }

  Future<void> _importModelTerms() async {
    if (_modelActionsDisabled) {
      return;
    }
    final importer = _modelTermsImporter;
    if (!_forgetModelBinding()) {
      // A referenced binding must not be orphaned from its session consent.
      _showModelStatus(
        _modelBindingInUseKey,
        AppLocalizations.of(context)!.modelBindingInUse,
      );
      return;
    }
    if (!importer.hasValidTrustConfiguration) {
      setState(() => _sessionModelAuthorization = null);
      _showModelStatus(
        _modelConsentStatusKey,
        AppLocalizations.of(context)!.modelTrustUnavailable,
      );
      return;
    }
    // The old binding's status no longer applies as soon as a new review starts.
    _removeCurrentModelStatus();
    setState(() {
      _modelBusy = true;
      // A new review invalidates any prior session binding.
      _sessionModelAuthorization = null;
    });
    var reviewed = false;
    var accepted = false;
    var failed = false;
    var releaseFailed = false;
    try {
      if (!await AndroidPackageReader.select() || !mounted) return;
      reviewed = true;
      final authorization = await importer.run(
        const AndroidPackageReader(),
        _reviewModelTerms,
      );
      if (!mounted) return;
      // Hold only the digest binding in volatile state; never persist it.
      accepted = authorization != null;
      if (authorization == null) _forgetModelBinding();
      setState(() => _sessionModelAuthorization = authorization);
    } on Exception {
      failed = true;
      if (mounted) {
        _forgetModelBinding();
        setState(() => _sessionModelAuthorization = null);
        _showModelStatus(
          _modelConsentStatusKey,
          AppLocalizations.of(context)!.modelPackageFailure,
        );
      }
    } finally {
      // A successful release leaves the volatile digest binding unchanged.
      // If release fails, the binding is revoked and the fixed notice below
      // reports only that state change; no exception detail is echoed.
      try {
        await AndroidPackageReader.release();
      } on Exception {
        releaseFailed = true;
        if (mounted) {
          _forgetModelBinding();
          setState(() => _sessionModelAuthorization = null);
        }
      }
      if (mounted) {
        setState(() => _modelBusy = false);
        if (reviewed && !failed) {
          final strings = AppLocalizations.of(context)!;
          final message = releaseFailed && accepted
              ? strings.modelReleaseFailure
              : accepted
              ? strings.modelConsentSessionOnly
              : strings.modelTermsDeclined;
          _showModelStatus(_modelConsentStatusKey, message);
        }
      }
    }
  }

  /// Withdraws the volatile digest binding after explicit user action. Only
  /// in-memory session state changes; no engine, file, network or persisted
  /// authorization is involved.
  void _clearModelConsent() {
    if (_modelActionsDisabled) return;
    if (!_forgetModelBinding()) {
      // The registry kept its binding, so the session authorization must stay
      // too. Only fixed text reports the refusal; no exception detail leaks.
      _showModelStatus(
        _modelBindingInUseKey,
        AppLocalizations.of(context)!.modelBindingInUse,
      );
      return;
    }
    setState(() => _sessionModelAuthorization = null);
    _showModelStatus(
      _modelConsentStatusKey,
      AppLocalizations.of(context)!.modelConsentCleared,
    );
  }

  Future<void> _copyModelPackage() async {
    final accepted = _sessionModelAuthorization;
    if (accepted == null || _modelActionsDisabled) return;
    final strings = AppLocalizations.of(context)!;
    if (!_modelFilePolicy.allowsFiles(accepted.allDeclaredFiles)) {
      _showModelStatus(
        _modelStorageStatusKey,
        strings.modelCopyPolicyUnavailable,
      );
      return;
    }
    setState(() => _modelBusy = true);
    var copied = false;
    var selectionRequested = false;
    String? message;
    try {
      if (!await _confirmAction(
            key: 'model-copy-consent',
            title: strings.modelCopyConsentTitle,
            description:
                '${strings.modelFolderProviderNotice}\n\n${strings.modelCopyConsent(accepted.capabilities.resources.storageBytes)}',
            confirm: strings.copyModelPackage,
          ) ||
          !mounted) {
        return;
      }
      selectionRequested = true;
      if (!await AndroidPackageReader.select() || !mounted) return;
      final verified = await _modelTermsImporter.verify(
        const AndroidPackageReader(),
      );
      if (!mounted || !identical(accepted, _sessionModelAuthorization)) return;
      if (verified.identity != accepted.identity) {
        message = strings.modelCopyChanged;
        return;
      }
      copied = await AndroidPackageReader.store(accepted, _modelFilePolicy);
      message = copied ? strings.modelCopySuccess : strings.modelCopyFailure;
    } catch (_) {
      message = strings.modelCopyFailure;
    } finally {
      if (selectionRequested) {
        try {
          await AndroidPackageReader.release();
        } catch (_) {
          message = copied
              ? strings.modelCopyReleaseFailure
              : strings.modelCopyFailure;
        }
      }
      if (mounted) {
        setState(() => _modelBusy = false);
        if (message != null) _showModelStatus(_modelStorageStatusKey, message);
      }
    }
  }

  Future<void> _manageStoredModels() async {
    if (_modelActionsDisabled) return;
    final strings = AppLocalizations.of(context)!;
    setState(() => _modelBusy = true);
    try {
      final choice = await showDialog<_StoredModelAction>(
        context: context,
        builder: (_) => const _StoredModelsDialog(),
      );
      if (!mounted || choice == null) return;
      final (package, delete) = choice;
      if (!delete) {
        try {
          final verified = await _modelTermsImporter.verify(
            AndroidPackageReader(storedManifestDigest: package.manifestDigest),
          );
          if (verified.identity != package) {
            throw const FormatException('Stored package identity changed');
          }
          if (mounted) await _reviewModelTerms(verified, inspectOnly: true);
        } catch (_) {
          if (mounted) {
            _showModelStatus(
              _modelStorageStatusKey,
              strings.modelPackageFailure,
            );
          }
        }
        return;
      }
      try {
        if (!await _confirmAction(
              key: 'delete-stored-model',
              title: strings.modelDeleteTitle,
              description: strings.modelDeleteConfirmation(
                package.modelId,
                package.manifestDigest,
              ),
              confirm: strings.deleteStoredModel,
            ) ||
            !mounted) {
          return;
        }
        // All model actions on this screen share one busy guard. Do not
        // deactivate or release a binding to make deletion possible.
        // Reserve the digest so a new lease cannot race the async delete.
        final reservation = _modelRegistry.reserveRemoval(
          package.manifestDigest,
        );
        bool deleted = false;
        try {
          deleted = await AndroidPackageReader.deleteStored(
            package.manifestDigest,
          );
        } catch (_) {
          _modelRegistry.abortRemoval(reservation);
          rethrow;
        }
        if (!deleted) {
          _modelRegistry.abortRemoval(reservation);
          if (mounted) {
            _showModelStatus(
              _modelStorageStatusKey,
              strings.modelDeleteFailure,
            );
          }
          return;
        }
        _modelRegistry.finalizeRemoval(reservation);
        if (mounted) {
          _showModelStatus(_modelStorageStatusKey, strings.modelDeleteSuccess);
        }
      } on ModelRegistryException {
        if (mounted) {
          _showModelStatus(_modelBindingInUseKey, strings.modelDeleteInUse);
        }
      } catch (_) {
        if (mounted) {
          _showModelStatus(_modelStorageStatusKey, strings.modelDeleteFailure);
        }
      }
    } finally {
      if (mounted) setState(() => _modelBusy = false);
    }
  }

  Future<bool> _confirmAction({
    required String key,
    required String title,
    required String description,
    required String confirm,
  }) async =>
      await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          scrollable: true,
          title: Text(title),
          content: Text(description),
          actions: [
            TextButton(
              key: ValueKey('decline-$key'),
              onPressed: () => Navigator.pop(context, false),
              child: Text(MaterialLocalizations.of(context).cancelButtonLabel),
            ),
            FilledButton(
              key: ValueKey('confirm-$key'),
              onPressed: () => Navigator.pop(context, true),
              child: Text(confirm),
            ),
          ],
        ),
      ) ??
      false;

  Future<bool> _confirmModelFileIntegrity() async {
    final strings = AppLocalizations.of(context)!;
    return await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            key: const ValueKey('model-integrity-consent-dialog'),
            scrollable: true,
            title: Text(strings.modelIntegrityConsentTitle),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(strings.modelFolderProviderNotice),
                const SizedBox(height: 8),
                Text(strings.modelIntegrityConsent),
              ],
            ),
            actions: [
              TextButton(
                key: const ValueKey('decline-model-integrity'),
                onPressed: () => Navigator.pop(context, false),
                child: Text(strings.modelIntegrityCancel),
              ),
              FilledButton(
                key: const ValueKey('confirm-model-integrity'),
                onPressed: () => Navigator.pop(context, true),
                child: Text(strings.modelIntegrityConfirm),
              ),
            ],
          ),
        ) ??
        false;
  }

  void _showModelIntegrityResult(bool matched) {
    final strings = AppLocalizations.of(context)!;
    _showModelStatus(
      matched ? _modelIntegritySuccessKey : _modelIntegrityFailureKey,
      matched ? strings.modelIntegritySuccess : strings.modelIntegrityFailure,
    );
  }

  /// Invalidates a stale verified binding and reports a failed check. The
  /// registry still refuses to drop a binding referenced by a job; in that
  /// case the binding failure is reported instead of any success.
  void _failModelVerification({bool bindingFailure = false}) {
    if (!_forgetModelBinding()) {
      _showModelBindingFailure();
      return;
    }
    // The keyed indicator reads the registry's active binding.
    if (mounted) setState(() {});
    if (bindingFailure) {
      _showModelBindingFailure();
    } else {
      _showModelIntegrityResult(false);
    }
  }

  Future<void> _verifyModelFiles() async {
    final authorization = _sessionModelAuthorization;
    if (authorization == null || _modelActionsDisabled) {
      return;
    }
    if (!await _confirmModelFileIntegrity() || !mounted) return;
    setState(() => _modelBusy = true);

    var selected = false;
    var matched = false;
    var checkFailed = false;
    var releaseFailed = false;
    try {
      try {
        // The grant from terms review was released; ask for a fresh temporary,
        // non-persistable selection for this one streaming check.
        selected = await AndroidPackageReader.select();
        if (selected && mounted) {
          // File hashes alone do not bind the selected folder to the accepted
          // manifest and terms. Reverify its signed metadata and require the
          // exact reviewed identity before treating its files as this model.
          final verified = await _modelTermsImporter.verify(
            const AndroidPackageReader(),
          );
          if (!identical(authorization, _sessionModelAuthorization) ||
              verified.identity != authorization.identity) {
            checkFailed = true;
          } else {
            matched = await ModelFileIntegrity(policy: _modelFilePolicy)
                .verify(authorization.declaredFiles);
          }
        }
      } on Exception {
        checkFailed = true;
      } finally {
        // Cleanup belongs to the check: a binding is committed only after
        // selection, hashing and release have all succeeded.
        try {
          await AndroidPackageReader.release();
        } on Exception {
          releaseFailed = true;
        }
      }
    } finally {
      if (mounted) setState(() => _modelBusy = false);
    }
    if (!mounted) return;

    if (checkFailed || releaseFailed || !selected || !matched) {
      _failModelVerification();
      return;
    }
    try {
      final id = authorization.manifestDigest;
      final installed = _modelRegistry.lookup(id);
      if (installed == null) {
        _modelRegistry.install(authorization);
      } else if (installed.termsDigest != authorization.termsDigest) {
        // A different accepted binding must not be activated under the same
        // content identity.
        _failModelVerification(bindingFailure: true);
        return;
      }
      _modelRegistry.activate(id);
    } on ModelRegistryException {
      _failModelVerification(bindingFailure: true);
      return;
    }
    setState(() {});
    _showModelIntegrityResult(true);
  }

  // Only the notice this screen owns is retired here: no SnackBar queue and
  // no notice another caller showed is touched.
  // NOTE: draft show previously cancelled its timer before checking mounted
  // and left the old timer reference in the field until reassigned; the
  // holder cancels-and-nulls first instead. Unobservable: the field is
  // reassigned microseconds later and dispose cancels any live timer.
  void _clearRestoreNotice(int generation) => _restoreNotice.clear(
    generation,
    isMounted: () => mounted,
    markDirty: (update) => setState(update),
  );

  void _showRestoreNotice(String message, int generation) =>
      _restoreNotice.show(
        message,
        generation,
        isMounted: () => mounted,
        markDirty: (update) => setState(update),
      );

  void _clearBackupNotice(int generation) => _backupNotice.clear(
    generation,
    isMounted: () => mounted,
    markDirty: (update) => setState(update),
  );

  void _showBackupNotice(String message, int generation) => _backupNotice.show(
    message,
    generation,
    isMounted: () => mounted,
    markDirty: (update) => setState(update),
  );

  void _showDraftNotice(String message) => _draftNotice.show(
    message,
    _draftNotice.generation,
    isMounted: () => mounted,
    markDirty: (update) => setState(update),
  );

  void _applySavedDraft(TextWorkspaceDraft draft) {
    setState(() {
      _sourceLanguage.replaceText(draft.sourceLanguage);
      _replaceDocumentText(_sourceText, draft.sourceText);
      for (final old in _translations) {
        if (identical(_selectedFindTarget, old)) {
          _selectedFindTarget = null;
        }
        old.dispose();
      }
      _lastRemoval = null;
      _translations = draft.translations.map(_newTranslation).toList();
    });
  }

  /// One guarded-replacement path owned by the editor state. Both restore
  /// routes capture this guard while their decoding/authentication is in
  /// flight; the guard owns the snapshot, mutation counter, controller
  /// watchers and the destructive-replacement confirmation. Routes keep
  /// their lock, notice channel, disclosures and error mapping.
  _RestoreGuard _beginGuardedRestore() {
    final before = _workspaceDraft();
    final mutationsBefore = _workspaceMutationCount;
    // Watch text, not selection/focus changes: a user who types and reverts a
    // field during the picker/read has still edited the workspace.
    final watched = <_DraftController>[
      _sourceLanguage,
      _sourceText,
      for (final fields in _translations)
        for (final controller in fields.materializedControllers) controller,
    ];
    final watchers = <({_DraftController controller, VoidCallback listener})>[];
    for (final controller in watched) {
      var observed = controller.text;
      void watch() {
        if (controller.text == observed) return;
        observed = controller.text;
        _workspaceMutationCount++;
      }

      watchers.add((controller: controller, listener: watch));
      controller.addListener(watch);
    }
    return _RestoreGuard(before, mutationsBefore, watchers);
  }

  bool _guardedRestoreChanged(_RestoreGuard guard) =>
      _workspaceMutationCount != guard.mutationsBefore ||
      !_sameWorkspaceDraft(_workspaceDraft(), guard.before);

  void _endGuardedRestore(_RestoreGuard guard) {
    for (final watcher in guard.watchers) {
      watcher.controller.removeListener(watcher.listener);
    }
  }

  /// Shared destructive-replacement confirmation. Returns true only when the
  /// workspace still holds content-checked replacement consent and no edit
  /// raced the dialog. [stillCurrent] preserves each route's liveness and
  /// single-flight token checks; [showChanged] preserves its notice channel.
  Future<bool> _confirmGuardedRestore(
    _RestoreGuard guard, {
    required AppLocalizations strings,
    required bool Function() stillCurrent,
    required void Function(String message) showChanged,
  }) async {
    if (!_workspaceHasWorkspaceContent()) return true;
    final replace = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(strings.restoreWorkspaceTitle),
        content: Text(strings.restoreWorkspaceQuestion),
        actions: [
          TextButton(
            key: const ValueKey('restore-workspace-cancel'),
            onPressed: () => Navigator.pop(context, false),
            child: Text(strings.cancelImport),
          ),
          TextButton(
            key: const ValueKey('restore-workspace-confirm'),
            onPressed: () => Navigator.pop(context, true),
            child: Text(strings.restoreWorkspaceReplace),
          ),
        ],
      ),
    );
    if (!stillCurrent() || replace != true) return false;
    if (_guardedRestoreChanged(guard)) {
      showChanged(strings.restoreWorkspaceChangedNotice);
      return false;
    }
    return true;
  }

  Future<void> _saveWorkspace() async {
    final store = _draftStore;
    if (store == null || _draftSaving || _draftLoading) return;
    setState(() => _draftSaving = true);
    try {
      final revision = await store.save(
        _workspaceDraft(),
        expectedRevision: _draftRevision,
      );
      if (!mounted) return;
      setState(() {
        _draftRevision = revision;
        _draftSaving = false;
      });
      _showDraftNotice(AppLocalizations.of(context)!.savedWorkspaceNotice);
    } catch (_) {
      if (!mounted) return;
      setState(() => _draftSaving = false);
      _showDraftNotice(
        AppLocalizations.of(context)!.saveWorkspaceFailureNotice,
      );
    }
  }

  /// Startup restore: load the committed draft and offer recovery for a
  /// pending revision. Fail-closed: on any error the workspace is left alone
  /// and staging is never discarded silently.
  Future<void> _startDraftRestore() async {
    final before = _workspaceDraft();
    final mutationsBefore = _workspaceMutationCount;
    DraftSnapshot? committed;
    DraftSnapshot? pending;
    String? pendingId;
    var pendingUnknown = false;
    var pendingEmpty = false;
    final WorkspaceDraftStore? store;
    try {
      store = widget.draftStore ?? openProductionWorkspaceDraftStore();
      if (store == null) {
        _draftLoading = false;
        return;
      }
      _draftStore = store;
      try {
        committed = await store.load();
      } on DraftFileStoreException catch (error) {
        // An interrupted first save leaves staging without a committed
        // draft, which load() reports as savePending. Resolve the pending
        // bytes through recovery below instead of disabling encrypted
        // save on every later start.
        if (error.failure != DraftFileFailure.savePending) rethrow;
        committed = null;
      }
      // Identity first, unauthenticated: pendingRevision() works even for
      // malformed staging. Authentication (inspectPending) is attempted
      // separately; its failure must not disable the store or hide the
      // committed draft — the unauthenticated preserve/discard paths
      // remain available below.
      try {
        pendingId = await store.pendingRevision();
      } catch (_) {
        // Staging identity is unavailable (e.g. staging held exclusively
        // or not a regular entry). Pending mutation/recovery stays
        // fail-closed — no preserve/discard/resume is offered — but the
        // already-authenticated committed draft must still be restored
        // below; the staging problem is surfaced separately there.
        pendingUnknown = true;
      }
      if (pendingId != null) {
        try {
          pendingEmpty = await store.pendingIsEmpty();
        } catch (_) {
          pendingEmpty = false;
        }
        try {
          pending = await store.inspectPending();
        } catch (_) {
          pending = null;
        }
        if (pending != null && pending.revision != pendingId) {
          pending = null;
        }
      }
    } catch (_) {
      if (!mounted) return;
      // Never treat a failed load as an empty profile eligible for creation.
      setState(() {
        _draftStore = null;
        _draftLoading = false;
      });
      return;
    }
    if (!mounted) return;
    bool changed() =>
        _workspaceMutationCount != mutationsBefore ||
        !_sameWorkspaceDraft(_workspaceDraft(), before);
    if (changed()) {
      setState(() {
        _draftRevision = committed?.revision;
        _draftLoading = false;
      });
      _showDraftNotice(
        AppLocalizations.of(context)!.draftRecoveryFailureNotice,
      );
      return;
    }
    if (pendingId != null) {
      final committedSnapshot = committed;
      final pendingSnapshot = pending;
      final pendingEmptySnapshot = pendingEmpty;
      final pendingRevision = pendingId;
      setState(() {
        _draftRevision = committedSnapshot?.revision;
        _draftLoading = false;
      });
      final choice = await showDialog<String>(
        context: context,
        barrierDismissible: true,
        builder: (context) {
          final strings = AppLocalizations.of(context)!;
          return AlertDialog(
            title: Text(strings.draftPendingTitle),
            content: Text(strings.draftPendingQuestion),
            actions: [
              // Preserve is defined only with no committed draft and
              // nonempty staging; with a committed draft, dismissing the
              // dialog leaves staging untouched, which is the same
              // keep-for-later outcome without a store call.
              if (committedSnapshot == null && !pendingEmptySnapshot)
                TextButton(
                  key: const ValueKey('draft-preserve'),
                  onPressed: () => Navigator.pop(context, 'preserve'),
                  child: Text(strings.draftPreservePending),
                ),
              // Discard is defined against a committed draft, or for
              // reviewed empty staging with none; otherwise DraftStore
              // never destroys sole pending staging bytes.
              if (committedSnapshot != null || pendingEmptySnapshot)
                TextButton(
                  key: const ValueKey('draft-discard'),
                  onPressed: () => Navigator.pop(context, 'discard'),
                  child: Text(strings.draftDiscardPending),
                ),
              // Resume requires authenticated staging; malformed staging
              // can only be preserved or discarded (see gates above).
              if (pendingSnapshot != null)
                TextButton(
                  key: const ValueKey('draft-resume'),
                  onPressed: () => Navigator.pop(context, 'resume'),
                  child: Text(strings.draftResumePending),
                ),
            ],
          );
        },
      );
      if (!mounted) return;
      if (changed()) {
        _showDraftNotice(
          AppLocalizations.of(context)!.draftRecoveryFailureNotice,
        );
        return;
      }
      try {
        if (choice == 'resume') {
          final revision = await store.resumePending(
            pendingRevision: pendingRevision,
            expectedRevision: committedSnapshot?.revision,
          );
          final snapshot = await store.load();
          if (snapshot == null) throw const DraftConflict();
          if (!mounted) return;
          if (changed()) {
            setState(() => _draftRevision = revision);
            _showDraftNotice(
              AppLocalizations.of(context)!.draftRecoveryFailureNotice,
            );
            return;
          }
          _applySavedDraft(snapshot.draft);
          setState(() => _draftRevision = revision);
          _showDraftNotice(AppLocalizations.of(context)!.restoredDraftNotice);
        } else if (choice == 'discard') {
          await store.discardPending(
            pendingRevision: pendingRevision,
            expectedRevision: committedSnapshot?.revision,
          );
          if (!mounted) return;
          if (changed()) {
            setState(() => _draftRevision = committedSnapshot?.revision);
            _showDraftNotice(
              AppLocalizations.of(context)!.draftRecoveryFailureNotice,
            );
            return;
          }
          if (committedSnapshot != null) {
            _applySavedDraft(committedSnapshot.draft);
            setState(() => _draftRevision = committedSnapshot.revision);
            _showDraftNotice(AppLocalizations.of(context)!.restoredDraftNotice);
          } else {
            // Discarded empty staging with no committed draft; nothing to
            // apply. (Unreachable through the current dialog, which offers
            // Discard only alongside a committed draft.)
            setState(() => _draftRevision = null);
          }
        } else if (choice == 'preserve') {
          await store.preservePending(pendingRevision: pendingRevision);
          if (!mounted) return;
          if (changed()) {
            setState(() => _draftRevision = committedSnapshot?.revision);
            _showDraftNotice(
              AppLocalizations.of(context)!.draftRecoveryFailureNotice,
            );
            return;
          }
          if (committedSnapshot != null) {
            _applySavedDraft(committedSnapshot.draft);
            setState(() => _draftRevision = committedSnapshot.revision);
            _showDraftNotice(AppLocalizations.of(context)!.restoredDraftNotice);
          } else {
            setState(() => _draftRevision = null);
          }
        } else {
          // Dismissed: leave staging untouched for the next start, but
          // still restore any committed draft into the workspace.
          if (committedSnapshot != null) {
            _applySavedDraft(committedSnapshot.draft);
            setState(() => _draftRevision = committedSnapshot.revision);
          } else {
            setState(() => _draftRevision = null);
          }
        }
      } catch (_) {
        if (!mounted) return;
        setState(() => _draftRevision = committedSnapshot?.revision);
        _showDraftNotice(
          AppLocalizations.of(context)!.draftRecoveryFailureNotice,
        );
      }
      return;
    }
    final restored = committed;
    if (restored != null) {
      _applySavedDraft(restored.draft);
      setState(() {
        _draftRevision = restored.revision;
        _draftLoading = false;
      });
      _showDraftNotice(AppLocalizations.of(context)!.restoredDraftNotice);
    } else {
      setState(() => _draftLoading = false);
    }
    if (pendingUnknown && mounted) {
      _showDraftNotice(
        AppLocalizations.of(context)!.draftRecoveryFailureNotice,
      );
    }
  }

  // NOTE: source-import show previously assigned a live dismissal timer
  // even when unmounted (after skipping setState); the holder returns early
  // when unmounted and assigns nothing. Strictly safer and unobservable in
  // tests; dispose still cancels any live timer.
  void _clearSourceImportNotice() => _sourceImportNotice.clear(
    _sourceImportNotice.generation,
    isMounted: () => mounted,
    markDirty: (update) => setState(update),
  );

  void _showSourceImportNotice(String message) => _sourceImportNotice.show(
    message,
    _sourceImportNotice.generation,
    isMounted: () => mounted,
    markDirty: (update) => setState(update),
  );

  bool get _workspaceNeedsReview =>
      _translations.any((card) => card.needsReview);

  Future<bool> _confirmUnreviewedOutput() {
    final strings = AppLocalizations.of(context)!;
    return _confirmAction(
      key: 'unreviewed-output',
      title: strings.reviewOutputTitle,
      description: strings.reviewOutputQuestion,
      confirm: strings.continueAnyway,
    );
  }

  Future<void> _copyTranslation(_TranslationFields fields) async {
    // The rendered button keeps its card; a callback made stale by a removal
    // must no-op before reading a controller at an index that no longer exists.
    if (!_translations.contains(fields)) return;
    final text = fields.bodyText;
    if (text.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(AppLocalizations.of(context)!.emptyTranslationNotice),
        ),
      );
      return;
    }
    await _copyToClipboard(
      content: text,
      needsReview: fields.needsReview,
      successNotice: AppLocalizations.of(context)!.copiedTranslationNotice,
    );
  }

  Future<void> _exportTranslation(_TranslationFields fields) async {
    if (!_translations.contains(fields)) return;
    final strings = AppLocalizations.of(context)!;
    if (fields.bodyText.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(strings.emptyTranslationExportNotice)),
      );
      return;
    }

    await _exportToFile(
      snapshot: () => fields.isDisposed
          ? null
          : (content: fields.bodyText, needsReview: fields.needsReview),
      suggestedName: 'translation.txt',
      successNoticeFor: (_) => strings.exportedTranslationNotice,
      emptyNotice: strings.emptyTranslationExportNotice,
      failureNotice: strings.exportFailureNotice,
    );
  }

  // Every field, including empty bodies and language labels, so an edit guard
  // never treats a language-only change as no change.
  TextWorkspaceDraft _workspaceDraft() => TextWorkspaceDraft(
    sourceLanguage: _sourceLanguage.text,
    sourceText: _sourceText.text,
    translations: [for (final fields in _translations) fields.draft],
  );

  // Snapshot the in-memory fields once for both output routes. Null means
  // no text and no added card to copy or export.
  TextWorkspaceDraft? _nonEmptyWorkspaceDraft() {
    // Any populated field counts, matching restore's unsaved-change check:
    // a language-only workspace round-trips through the export format.
    if (!_workspaceHasWorkspaceContent()) return null;
    return _workspaceDraft();
  }

  bool _workspaceHasWorkspaceContent() =>
      _workspaceHasAnyText() ||
      // The format keeps one entry per card, so cards the user explicitly
      // added are workspace content even while their fields are still blank.
      _translations.length > 1;

  bool _workspaceHasAnyText() =>
      _sourceLanguage.text.isNotEmpty ||
      _sourceText.text.isNotEmpty ||
      _translations.any(
        (fields) =>
            fields.languageText.isNotEmpty || fields.bodyText.isNotEmpty,
      );

  Future<void> _restoreWorkspace() async {
    if (_modelActionsDisabled) return;
    final generation = _restoreNotice.nextGeneration();
    _clearRestoreNotice(generation);
    final strings = AppLocalizations.of(context)!;
    setState(() => _importing = true);
    final guard = _beginGuardedRestore();
    try {
      final file = await pickTextDocument();
      if (!mounted || file == null) return;
      final name = file.name.toLowerCase();
      if (!['.txt', '.md', '.markdown'].any(name.endsWith)) {
        throw const UnsupportedTextDocument();
      }
      final text = utf8.decode(await file.readAsBytes(), allowMalformed: false);
      if (!mounted) return;
      final restored = parseWorkspaceExport(text);
      final editable = normalizeWorkspaceDraftForEditing(restored);
      if (_guardedRestoreChanged(guard)) {
        _showRestoreNotice(strings.restoreWorkspaceChangedNotice, generation);
        return;
      }
      if (editable != null) {
        final accepted = await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            title: Text(strings.restoreWorkspaceSurrogatesTitle),
            content: Text(strings.restoreWorkspaceSurrogatesQuestion),
            actions: [
              TextButton(
                key: const ValueKey('restore-workspace-surrogate-cancel'),
                onPressed: () => Navigator.pop(context, false),
                child: Text(strings.cancelImport),
              ),
              TextButton(
                key: const ValueKey('restore-workspace-surrogate-confirm'),
                onPressed: () => Navigator.pop(context, true),
                child: Text(strings.restoreWorkspaceReplace),
              ),
            ],
          ),
        );
        if (!mounted || accepted != true) return;
        if (_guardedRestoreChanged(guard)) {
          _showRestoreNotice(strings.restoreWorkspaceChangedNotice, generation);
          return;
        }
      }
      if (!await _confirmGuardedRestore(
        guard,
        strings: strings,
        stillCurrent: () => mounted,
        showChanged: (message) => _showRestoreNotice(message, generation),
      )) {
        return;
      }

      final target = editable ?? restored;
      _applySavedDraft(target);
      if (!mounted) return;
      _showRestoreNotice(strings.restoredWorkspaceNotice, generation);
    } on UnsupportedTextDocument {
      if (mounted) {
        _showRestoreNotice(
          strings.restoreWorkspaceUnsupportedTypeNotice,
          generation,
        );
      }
    } on TextDocumentTooLarge {
      if (mounted) {
        _showRestoreNotice(strings.restoreWorkspaceTooLargeNotice, generation);
      }
    } on FormatException {
      if (mounted) {
        _showRestoreNotice(
          strings.restoreWorkspaceUnsupportedNotice,
          generation,
        );
      }
    } on PlatformException catch (e) {
      if (!mounted) return;
      final message = switch (e.code) {
        'too_large' => strings.restoreWorkspaceTooLargeNotice,
        'unsupported_type' => strings.restoreWorkspaceUnsupportedTypeNotice,
        _ => strings.restoreWorkspaceFailureNotice,
      };
      _showRestoreNotice(message, generation);
    } on Exception {
      if (mounted) {
        _showRestoreNotice(strings.restoreWorkspaceFailureNotice, generation);
      }
    } finally {
      _endGuardedRestore(guard);
      if (mounted) setState(() => _importing = false);
    }
  }

  Future<bool?> _confirmNonRestorableExport() async {
    final strings = AppLocalizations.of(context)!;
    return showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(strings.workspaceExportTooLargeTitle),
        content: Text(strings.workspaceExportTooLargeQuestion),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(strings.cancelImport),
          ),
          TextButton(
            key: const ValueKey('workspace-export-too-large-confirm'),
            onPressed: () => Navigator.pop(context, true),
            child: Text(strings.workspaceExportTooLargeContinue),
          ),
        ],
      ),
    );
  }

  Future<void> _exportWorkspace() async {
    final strings = AppLocalizations.of(context)!;
    final draft = _nonEmptyWorkspaceDraft();
    if (draft == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(strings.emptyWorkspaceExportNotice)),
      );
      return;
    }

    final content = formatWorkspaceExport(draft);
    // Restore applies the same bounded reader to every document it accepts.
    // Disclose an over-limit export before saving, but keep the user's text
    // savable as a plain UTF-8 file and report it as non-restorable.
    final tooLarge = utf8.encode(content).length > maxTextImportBytes;
    if (tooLarge) {
      final saveAnyway = await _confirmNonRestorableExport();
      if (!mounted || saveAnyway != true) return;
    }
    final disclosedOverLimit = tooLarge;
    await _exportToFile(
      snapshot: () {
        // The workspace can be cleared while the save picker is open. Write
        // only what exists at write time; an empty workspace writes nothing.
        final current = _nonEmptyWorkspaceDraft();
        return (
          content: current == null ? '' : formatWorkspaceExport(current),
          needsReview: _workspaceNeedsReview,
        );
      },
      confirmBeforeWrite: (written) async {
        if (disclosedOverLimit ||
            utf8.encode(written).length <= maxTextImportBytes) {
          return true;
        }
        final ok = await _confirmNonRestorableExport();
        return mounted && ok == true;
      },
      suggestedName: 'workspace.txt',
      successNoticeFor: (written) =>
          utf8.encode(written).length > maxTextImportBytes
          ? strings.exportedWorkspaceTooLargeNotice
          : strings.exportedWorkspaceNotice,
      emptyNotice: strings.emptyWorkspaceExportNotice,
      failureNotice: strings.workspaceExportFailureNotice,
    );
  }

  /// Asks for the backup passphrase without storing it. Null means the
  /// dialog was dismissed; empty input is returned so the caller can fail
  /// closed with a notice instead of treating it as a cancellation.
  Future<String?> _promptBackupPassphrase() => showDialog<String>(
    context: context,
    builder: (context) => const _BackupPassphraseDialog(),
  );

  // Encrypted-backup controls shared by the desktop and Android routes.
  // No text-export controls are offered on Android.
  Widget _backupControls() {
    final strings = AppLocalizations.of(context)!;
    final backupReady = _backupReady ?? false;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 8),
        Text(strings.exportBackupNotice),
        Align(
          alignment: Alignment.centerLeft,
          child: OutlinedButton.icon(
            key: const ValueKey('export-backup'),
            onPressed: _modelActionsDisabled || _backupBusy || !backupReady
                ? null
                : _exportBackup,
            icon: const Icon(Icons.enhanced_encryption_outlined),
            label: Text(strings.exportBackup),
          ),
        ),
        const SizedBox(height: 8),
        Text(strings.restoreBackupNotice),
        Align(
          alignment: Alignment.centerLeft,
          child: OutlinedButton.icon(
            key: const ValueKey('restore-backup'),
            onPressed: _modelActionsDisabled || _backupBusy || !backupReady
                ? null
                : _restoreBackup,
            icon: const Icon(Icons.restore_outlined),
            label: Text(strings.restoreBackup),
          ),
        ),
        if (_backupNotice.message != null)
          _NoticeBanner(
            message: _backupNotice.message!,
            textKey: const ValueKey('backup-notice'),
          ),
        if (_backupReady == false)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Semantics(
              container: true,
              liveRegion: true,
              label: strings.backupUnavailableNotice,
              excludeSemantics: true,
              child: Text(
                strings.backupUnavailableNotice,
                key: const ValueKey('backup-unavailable-notice'),
              ),
            ),
          ),
      ],
    );
  }

  Future<void> _exportBackup() async {
    if (_modelActionsDisabled || _backupBusy) return;
    final service = _backupService;
    if (service == null) return;
    final strings = AppLocalizations.of(context)!;
    final draft = _nonEmptyWorkspaceDraft();
    if (draft == null) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(strings.emptyBackupExportNotice)));
      return;
    }
    // Claim the single in-flight owner before any prompt, picker or write.
    final operation = ++_backupOperationGeneration;
    setState(() => _backupBusy = true);
    try {
      final passphrase = await _promptBackupPassphrase();
      if (!mounted ||
          operation != _backupOperationGeneration ||
          passphrase == null) {
        return;
      }
      final generation = _backupNotice.nextGeneration();
      _clearBackupNotice(generation);
      late final Stream<Uint8List> envelope;
      try {
        final sealed = await service.sealEnvelope(draft, passphrase);
        if (sealed == null) throw const FormatException('Backup rejected.');
        envelope = sealed;
      } on FormatException {
        if (mounted) {
          _showBackupNotice(strings.backupExportFailureNotice, generation);
        }
        return;
      } on Exception {
        if (mounted) {
          _showBackupNotice(strings.backupExportFailureNotice, generation);
        }
        return;
      }
      if (!mounted || operation != _backupOperationGeneration) return;
      if (!kIsWeb &&
          (defaultTargetPlatform == TargetPlatform.android ||
              defaultTargetPlatform == TargetPlatform.iOS)) {
        final collected = BytesBuilder(copy: false);
        try {
          await for (final chunk in envelope) {
            if (chunk.length >
                maxProductionBackupEnvelopeBytes - collected.length) {
              throw const FormatException('Backup too large.');
            }
            collected.add(chunk);
          }
        } on FormatException {
          if (mounted) {
            _showBackupNotice(strings.backupExportFailureNotice, generation);
          }
          return;
        }
        if (!mounted || operation != _backupOperationGeneration) return;
        final bytes = collected.takeBytes();
        bool saved;
        try {
          saved = await saveMobileBackupEnvelope(
            bytes,
            'workspace.kotoha-backup',
          );
        } on FormatException {
          if (mounted) {
            _showBackupNotice(strings.backupExportFailureNotice, generation);
          }
          return;
        } on Exception {
          if (!mounted) return;
          _showBackupNotice(strings.backupExportFailureNotice, generation);
          return;
        }
        if (!mounted || operation != _backupOperationGeneration) return;
        // A cancelled mobile export is silent, like the desktop save-location
        // cancel path.
        if (!saved) return;
        if (!mounted ||
            operation != _backupOperationGeneration ||
            !_backupNotice.isCurrent(generation)) {
          return;
        }
        _showBackupNotice(strings.exportedBackupNotice, generation);
        return;
      }
      try {
        final location = await FileSelectorPlatform.instance.getSaveLocation(
          acceptedTypeGroups: const [
            XTypeGroup(
              label: 'Kotoha encrypted backup',
              extensions: ['kotoha-backup', 'bin'],
              uniformTypeIdentifiers: ['public.data'],
            ),
          ],
          options: SaveDialogOptions(
            suggestedName: 'workspace.kotoha-backup',
            confirmButtonText: strings.exportFileButton,
          ),
        );
        if (!mounted ||
            operation != _backupOperationGeneration ||
            location == null) {
          return;
        }
        // The workspace can be cleared while the save picker is open. Sealing
        // already captured the draft; only the file write uses fresh state.
        var replaceExisting = false;
        if (File(location.path).existsSync()) {
          final overwrite = await _confirmExportOverwrite();
          if (!mounted ||
              operation != _backupOperationGeneration ||
              overwrite != true) {
            return;
          }
          replaceExisting = true;
        }
        if (!mounted || operation != _backupOperationGeneration) return;
        await widget.exportBackup(location.path, envelope, replaceExisting);
      } on Exception {
        if (!mounted) return;
        _showBackupNotice(strings.backupExportFailureNotice, generation);
        return;
      }
      if (!mounted ||
          operation != _backupOperationGeneration ||
          !_backupNotice.isCurrent(generation)) {
        return;
      }
      _showBackupNotice(strings.exportedBackupNotice, generation);
    } finally {
      // A superseded run must not release a newer owner's flag.
      if (operation == _backupOperationGeneration) {
        if (mounted) {
          setState(() => _backupBusy = false);
        } else {
          _backupBusy = false;
        }
      }
    }
  }

  Future<void> _restoreBackup() async {
    if (_modelActionsDisabled || _backupBusy) return;
    final service = _backupService;
    if (service == null) return;
    // Claim the single in-flight owner before any picker or prompt.
    final operation = ++_backupOperationGeneration;
    final generation = _backupNotice.nextGeneration();
    _clearBackupNotice(generation);
    final strings = AppLocalizations.of(context)!;
    setState(() {
      _backupBusy = true;
      _importing = true;
    });
    final guard = _beginGuardedRestore();
    try {
      final envelope = await pickBackupEnvelope();
      if (!mounted ||
          operation != _backupOperationGeneration ||
          envelope == null) {
        return;
      }
      final passphrase = await _promptBackupPassphrase();
      if (!mounted ||
          operation != _backupOperationGeneration ||
          passphrase == null) {
        return;
      }
      if (_guardedRestoreChanged(guard)) {
        _showBackupNotice(strings.restoreWorkspaceChangedNotice, generation);
        return;
      }
      TextWorkspaceDraft restored;
      try {
        final opened = await service.restoreEnvelope(envelope, passphrase);
        if (opened == null) throw const FormatException('Backup rejected.');
        restored = opened;
      } on TextDocumentTooLarge {
        if (mounted) {
          _showBackupNotice(strings.restoreWorkspaceTooLargeNotice, generation);
        }
        return;
      } on FormatException {
        if (mounted) {
          _showBackupNotice(strings.restoreBackupFailureNotice, generation);
        }
        return;
      } on Exception {
        if (mounted) {
          _showBackupNotice(strings.restoreBackupFailureNotice, generation);
        }
        return;
      }
      if (!mounted || operation != _backupOperationGeneration) return;
      if (_guardedRestoreChanged(guard)) {
        _showBackupNotice(strings.restoreWorkspaceChangedNotice, generation);
        return;
      }
      if (!await _confirmGuardedRestore(
        guard,
        strings: strings,
        stillCurrent: () => mounted && operation == _backupOperationGeneration,
        showChanged: (message) => _showBackupNotice(message, generation),
      )) {
        return;
      }
      _applySavedDraft(restored);
      if (!mounted || operation != _backupOperationGeneration) return;
      _showBackupNotice(strings.restoredBackupNotice, generation);
    } on TextDocumentTooLarge {
      if (mounted) {
        _showBackupNotice(strings.restoreWorkspaceTooLargeNotice, generation);
      }
    } on PlatformException catch (e) {
      if (!mounted) return;
      final message = switch (e.code) {
        'too_large' => strings.restoreWorkspaceTooLargeNotice,
        _ => strings.restoreBackupFailureNotice,
      };
      _showBackupNotice(message, generation);
    } on Exception {
      if (mounted) {
        _showBackupNotice(strings.restoreBackupFailureNotice, generation);
      }
    } finally {
      _endGuardedRestore(guard);
      // A superseded run must not release a newer owner's flags. Watcher
      // cleanup above always runs; only the busy/importing release is
      // owned by the current generation.
      if (operation == _backupOperationGeneration) {
        if (mounted) {
          setState(() {
            _backupBusy = false;
            _importing = false;
          });
        } else {
          _backupBusy = false;
          _importing = false;
        }
      }
    }
  }

  Future<void> _copyWorkspace() async {
    final strings = AppLocalizations.of(context)!;
    final draft = _nonEmptyWorkspaceDraft();
    if (draft == null) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(strings.emptyWorkspaceCopyNotice)));
      return;
    }
    await _copyToClipboard(
      content: formatWorkspaceExport(draft),
      needsReview: _workspaceNeedsReview,
      successNotice: strings.copiedWorkspaceNotice,
    );
  }

  // One owner for the OS clipboard write and its failure contract. Callers
  // decide what to copy and which success notice to report.
  Future<void> _copyToClipboard({
    required String content,
    required bool needsReview,
    required String successNotice,
  }) async {
    // Win32 CF_UNICODETEXT is NUL-terminated, so pasting a raw NUL would
    // silently truncate the text. Workspace copy is escaped by its format.
    if (!kIsWeb &&
        defaultTargetPlatform == TargetPlatform.windows &&
        content.contains('\u0000')) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(AppLocalizations.of(context)!.clipboardNulNotice),
        ),
      );
      return;
    }
    if (needsReview && !await _confirmUnreviewedOutput()) return;
    if (!mounted) return;
    try {
      await Clipboard.setData(ClipboardData(text: content));
    } on Exception {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(AppLocalizations.of(context)!.clipboardFailureNotice),
        ),
      );
      return;
    }
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(successNotice)));
  }

  // The save panel's overwrite behavior is not relied on: an explicit desktop
  // export asks here when the chosen path already has a file.
  Future<bool?> _confirmExportOverwrite() async {
    final strings = AppLocalizations.of(context)!;
    return showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(strings.exportOverwriteTitle),
        content: Text(strings.exportOverwriteQuestion),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(strings.cancelImport),
          ),
          TextButton(
            key: const ValueKey('export-overwrite-confirm'),
            onPressed: () => Navigator.pop(context, true),
            child: Text(strings.exportFileButton),
          ),
        ],
      ),
    );
  }

  // One owner for the save-location, write and notice contract shared by the
  // single-translation and whole-workspace exports.
  Future<void> _exportToFile({
    required ({String content, bool needsReview})? Function() snapshot,
    Future<bool> Function(String content)? confirmBeforeWrite,
    required String suggestedName,
    required String Function(String content) successNoticeFor,
    required String emptyNotice,
    required String failureNotice,
  }) async {
    late final String content;
    try {
      final location = await FileSelectorPlatform.instance.getSaveLocation(
        acceptedTypeGroups: const [
          XTypeGroup(
            extensions: ['txt'],
            uniformTypeIdentifiers: ['public.utf8-plain-text'],
          ),
        ],
        options: SaveDialogOptions(
          suggestedName: suggestedName,
          confirmButtonText: AppLocalizations.of(context)!.exportFileButton,
        ),
      );
      if (!mounted || location == null) return;
      final output = snapshot();
      if (output == null) return;
      content = output.content;
      if (content.isEmpty) {
        if (mounted) {
          ScaffoldMessenger.of(context)
              .showSnackBar(SnackBar(content: Text(emptyNotice)));
        }
        return;
      }
      var replaceExisting = false;
      if (File(location.path).existsSync()) {
        final overwrite = await _confirmExportOverwrite();
        if (!mounted || overwrite != true) return;
        replaceExisting = true;
      }
      if (confirmBeforeWrite != null && !await confirmBeforeWrite(content)) {
        return;
      }
      if (!mounted) return;
      if (output.needsReview && !await _confirmUnreviewedOutput()) return;
      if (!mounted) return;
      await widget.exportText(location.path, content, replaceExisting);
    } on Exception {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(failureNotice)));
      return;
    }
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(successNoticeFor(content))));
  }

  Future<void> _removeTranslation(_TranslationFields fields) async {
    // A rendered Remove button keeps the card it was built for. A stale
    // callback (invoked twice before a rebuild) must be a no-op before any
    // controller is read, not an index into a list that has since shrunk.
    if (_translations.length == 1 || !_translations.contains(fields)) return;
    if (fields.languageText.isNotEmpty || fields.bodyText.isNotEmpty) {
      final strings = AppLocalizations.of(context)!;
      final remove = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(strings.removeTranslationTitle),
          content: Text(strings.removeTranslationQuestion),
          actions: [
            TextButton(
              key: const ValueKey('remove-translation-cancel'),
              onPressed: () => Navigator.pop(context, false),
              child: Text(strings.removeTranslationCancel),
            ),
            TextButton(
              key: const ValueKey('remove-translation-confirm'),
              onPressed: () => Navigator.pop(context, true),
              child: Text(strings.removeTranslationConfirm),
            ),
          ],
        ),
      );
      if (!mounted || remove != true) return;
    }

    final currentIndex = _translations.indexOf(fields);
    if (currentIndex < 0 || _translations.length == 1) return;
    // When a following field shifts into this slot, keep keyboard focus on it
    // so removal does not drop focus back to the enclosing scope. Removing the
    // last field hands focus to the Add button, whose activation adds a card.
    final following = currentIndex + 1 < _translations.length
        ? _translations[currentIndex + 1]
        : null;
    final removed = _translations[currentIndex];
    _workspaceMutationCount++;
    setState(() {
      if (identical(_selectedFindTarget, removed)) {
        if (_findReplaceOpen &&
            _findStatus == _FindStatus.found &&
            _findStatusQuery == _findQuery.text) {
          _removedFoundQuery = _findQuery.text;
        }
        _selectedFindTarget = null;
        _clearFindFeedback();
      }
      _lastRemoval = removed.languageText.isEmpty && removed.bodyText.isEmpty
          ? null
          : _RemovedTranslation(currentIndex, removed);
      _translations.removeAt(currentIndex).dispose();
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (following != null && _translations.contains(following)) {
        following.textFocusNode.requestFocus();
      } else {
        _addTranslationFocusNode.requestFocus();
      }
    });
  }

  void _finishRemoval(_RemovedTranslation removal, {required bool undo}) {
    if (!mounted || !identical(_lastRemoval, removal)) return;
    setState(() {
      _lastRemoval = null;
      if (!undo) return;
      _translations.insert(
        removal.index,
        _TranslationFields.restore(
          removal,
          inputEnabled: () => _appResumed,
          sourceGeneration: _sourceGeneration,
        ),
      );
      _workspaceMutationCount++;
    });
  }

  @override
  Widget build(BuildContext context) {
    final strings = AppLocalizations.of(context)!;
    final scaffold = Scaffold(
      appBar: AppBar(
        title: Text(strings.appTitle),
        actions: [
          PopupMenuButton<Locale>(
            key: const ValueKey('ui-language'),
            tooltip: strings.uiLanguage,
            initialValue: Localizations.localeOf(context),
            onSelected: widget.onLocaleChanged,
            icon: const Icon(Icons.translate),
            itemBuilder: (context) {
              final selectedLocale = Localizations.localeOf(context);
              return [
                CheckedPopupMenuItem<Locale>(
                  value: const Locale('ja'),
                  checked: selectedLocale.languageCode == 'ja',
                  child: Text(strings.japanese),
                ),
                CheckedPopupMenuItem<Locale>(
                  value: const Locale('en'),
                  checked: selectedLocale.languageCode == 'en',
                  child: Text(strings.english),
                ),
              ];
            },
          ),
          Builder(
            builder: (innerContext) => IconButton(
              key: const ValueKey('show-licenses'),
              tooltip: strings.licenses,
              onPressed: () => showLicensePage(context: innerContext),
              icon: const Icon(Icons.info_outline),
            ),
          ),
        ],
      ),
      // Keep offscreen body geometry from reordering traversal around the toolbar.
      body: FocusTraversalGroup(
        child: SafeArea(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 920),
              child: ListView.builder(
                // Let toolbar focus use the standard Page Up/Down scroll actions
                // on desktop too, without overriding text-editing shortcuts.
                primary: true,
                // Lazy children need to be built before Tab can reach them.
                // Scale this bounded cache with the viewport and accessibility text.
                scrollCacheExtent: ScrollCacheExtent.viewport(
                  4 * MediaQuery.textScalerOf(context).scale(1),
                ),
                keyboardDismissBehavior:
                    ScrollViewKeyboardDismissBehavior.onDrag,
                padding: const EdgeInsets.all(20),
                itemCount: _translations.length + 1,
                itemBuilder: (context, index) {
                  if (index == 0) {
                    // Keep the initial fields focusable even when a short
                    // viewport excludes them from the lazy scroll cache.
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          strings.workspaceTitle,
                          style: Theme.of(context).textTheme.headlineMedium,
                        ),
                        const SizedBox(height: 8),
                        Text(
                          strings.manualEditingNotice,
                          style: Theme.of(context).textTheme.bodyLarge,
                        ),
                        const SizedBox(height: 16),
                        const _TemporaryDraftNotice(),
                        const SizedBox(height: 8),
                        if (defaultTargetPlatform == TargetPlatform.android)
                          SwitchListTile(
                            key: const ValueKey(
                              'android-ime-personalized-learning',
                            ),
                            contentPadding: EdgeInsets.zero,
                            focusNode: _imePersonalizedLearningFocusNode,
                            value: _allowImePersonalizedLearning,
                            onChanged: (value) {
                              // Reopen the input connection on the next field focus so
                              // Android receives the updated IME configuration.
                              if (!_imePersonalizedLearningFocusNode.hasFocus) {
                                FocusManager.instance.primaryFocus?.unfocus();
                              }
                              setState(
                                () => _allowImePersonalizedLearning = value,
                              );
                            },
                            title: Text(strings.androidImePersonalizedLearning),
                            subtitle: Text(
                              strings.androidImePersonalizedLearningDescription,
                            ),
                          )
                        else
                          Padding(
                            padding: const EdgeInsets.symmetric(vertical: 8),
                            child: Text(strings.externalKeyboardPrivacyNotice),
                          ),
                        const SizedBox(height: 12),
                        _languageField(
                          _sourceLanguage,
                          strings.sourceLanguage,
                          strings.sourceLanguageHint,
                          key: const ValueKey('source-language'),
                        ),
                        const SizedBox(height: 12),
                        if (!kIsWeb &&
                            (defaultTargetPlatform == TargetPlatform.macOS ||
                                defaultTargetPlatform ==
                                    TargetPlatform.windows ||
                                defaultTargetPlatform ==
                                    TargetPlatform.android ||
                                defaultTargetPlatform == TargetPlatform.iOS))
                          Align(
                            alignment: Alignment.centerLeft,
                            child: OutlinedButton.icon(
                              key: const ValueKey('import-source'),
                              onPressed: _modelActionsDisabled
                                  ? null
                                  : _importSource,
                              icon: const Icon(Icons.file_open_outlined),
                              label: Text(strings.importSource),
                            ),
                          ),
                        if (_sourceImportNotice.message != null)
                          _NoticeBanner(
                            message: _sourceImportNotice.message!,
                            textKey: const ValueKey('source-import-notice'),
                          ),
                        if (!kIsWeb &&
                            defaultTargetPlatform ==
                                TargetPlatform.android) ...[
                          Padding(
                            padding: const EdgeInsets.only(bottom: 4),
                            child: Text(
                              strings.modelFolderProviderNotice,
                              key: const ValueKey(
                                'model-folder-provider-notice',
                              ),
                            ),
                          ),
                          Align(
                            alignment: Alignment.centerLeft,
                            child: OutlinedButton.icon(
                              key: const ValueKey('review-model-terms'),
                              onPressed: _modelActionsDisabled
                                  ? null
                                  : _importModelTerms,
                              icon: const Icon(Icons.policy_outlined),
                              label: Text(strings.reviewModelTerms),
                            ),
                          ),
                          if (_sessionModelAuthorization != null)
                            Padding(
                              padding: const EdgeInsets.only(top: 8),
                              child: Text(
                                strings.modelSessionActive,
                                key: const ValueKey('model-session-active'),
                              ),
                            ),
                          if (_modelRegistry.activeId != null)
                            Padding(
                              padding: const EdgeInsets.only(top: 8),
                              child: Text(
                                strings.modelBindingActive,
                                key: const ValueKey('model-binding-active'),
                              ),
                            ),
                          if (_sessionModelAuthorization != null)
                            Padding(
                              padding: const EdgeInsets.only(top: 8),
                              child: Align(
                                alignment: Alignment.centerLeft,
                                child: OutlinedButton.icon(
                                  key: const ValueKey('clear-model-consent'),
                                  onPressed: _modelActionsDisabled
                                      ? null
                                      : _clearModelConsent,
                                  icon: const Icon(Icons.delete_outline),
                                  label: Text(strings.clearModelConsent),
                                ),
                              ),
                            ),
                          if (_sessionModelAuthorization != null)
                            Padding(
                              padding: const EdgeInsets.only(top: 8),
                              child: Align(
                                alignment: Alignment.centerLeft,
                                child: OutlinedButton.icon(
                                  key: const ValueKey('verify-model-files'),
                                  onPressed: _modelActionsDisabled
                                      ? null
                                      : _verifyModelFiles,
                                  icon: const Icon(Icons.fingerprint_outlined),
                                  label: Text(strings.verifyModelFiles),
                                ),
                              ),
                            ),
                          if (_sessionModelAuthorization != null)
                            Align(
                              alignment: Alignment.centerLeft,
                              child: OutlinedButton.icon(
                                key: const ValueKey('copy-model-package'),
                                onPressed: _modelActionsDisabled
                                    ? null
                                    : _copyModelPackage,
                                icon: const Icon(Icons.copy_outlined),
                                label: Text(strings.copyModelPackage),
                              ),
                            ),
                          Align(
                            alignment: Alignment.centerLeft,
                            child: OutlinedButton.icon(
                              key: const ValueKey('stored-model-packages'),
                              onPressed: _modelActionsDisabled
                                  ? null
                                  : _manageStoredModels,
                              icon: const Icon(Icons.folder_outlined),
                              label: Text(strings.storedModelPackages),
                            ),
                          ),
                          if (_modelStatus != null)
                            Padding(
                              key: _modelStatusVisibilityKey,
                              padding: const EdgeInsets.only(top: 8),
                              child: Semantics(
                                container: true,
                                liveRegion: true,
                                label: _modelStatus!.message,
                                excludeSemantics: true,
                                child: Text(
                                  _modelStatus!.message,
                                  key: _modelStatus!.key,
                                ),
                              ),
                            ),
                        ],
                        _manualTextField(
                          key: const ValueKey('source-text'),
                          controller: _sourceText,
                          contentLanguage: _sourceLanguage,
                          label: strings.sourceText,
                          focusNode: _sourceTextFocusNode,
                          minLines: 5,
                          maxLines: 12,
                        ),
                        DocumentOutline(
                          controller: _sourceText,
                          sourceFocusNode: _sourceTextFocusNode,
                          enableIMEPersonalizedLearning:
                              _allowImePersonalizedLearning,
                        ),
                        const DocumentFormatSupport(),
                        StructuredJsonPanel(
                          controller: _sourceText,
                          sourceRevision: _documentRevision,
                          enableIMEPersonalizedLearning:
                              _allowImePersonalizedLearning,
                        ),
                        const SizedBox(height: 12),
                        // Keep the toggle in normal Tab order; Ctrl/⌘+F is an
                        // additional way to reach the same action.
                        Align(
                          alignment: Alignment.centerLeft,
                          child: Tooltip(
                            message: strings.findReplaceShortcut,
                            child: OutlinedButton.icon(
                              key: const ValueKey('find-replace-toggle'),
                              focusNode: _findToggleFocusNode,
                              onPressed: _toggleFindReplace,
                              icon: const Icon(Icons.search),
                              label: Text(strings.findReplaceTitle),
                            ),
                          ),
                        ),
                        if (_findReplaceOpen) _findReplacePanel(strings),
                        const SizedBox(height: 24),
                        Text(
                          strings.translations,
                          style: Theme.of(context).textTheme.titleLarge,
                        ),
                        const SizedBox(height: 8),
                        Text(strings.clipboardNotice),
                        const SizedBox(height: 8),
                        Text(strings.copyWorkspaceNotice),
                        Align(
                          alignment: Alignment.centerLeft,
                          child: OutlinedButton.icon(
                            key: const ValueKey('copy-workspace'),
                            onPressed: _copyWorkspace,
                            icon: const Icon(Icons.copy_all_outlined),
                            label: Text(strings.copyWorkspace),
                          ),
                        ),
                        const SizedBox(height: 8),
                        Text(strings.restoreWorkspaceNotice),
                        Align(
                          alignment: Alignment.centerLeft,
                          child: OutlinedButton.icon(
                            key: const ValueKey('restore-workspace'),
                            onPressed: _modelActionsDisabled
                                ? null
                                : _restoreWorkspace,
                            icon: const Icon(Icons.restore_outlined),
                            label: Text(strings.restoreWorkspace),
                          ),
                        ),
                        if (_restoreNotice.message != null)
                          _NoticeBanner(
                            message: _restoreNotice.message!,
                            textKey: const ValueKey('restore-notice'),
                          ),
                        Builder(
                          builder: (context) {
                            final draftStore = _draftStore;
                            if (draftStore == null) {
                              return Padding(
                                padding: const EdgeInsets.only(top: 8),
                                child: Text(
                                  AppLocalizations.of(context)!
                                      .draftSaveUnavailableNotice,
                                  key: const ValueKey('draft-save-unavailable'),
                                ),
                              );
                            }
                            return Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                const SizedBox(height: 8),
                                Text(strings.saveWorkspaceNotice),
                                Align(
                                  alignment: Alignment.centerLeft,
                                  child: OutlinedButton.icon(
                                    key: const ValueKey('save-workspace'),
                                    onPressed: (_draftLoading || _draftSaving)
                                        ? null
                                        : _saveWorkspace,
                                    icon: const Icon(Icons.save_outlined),
                                    label: Text(strings.saveWorkspace),
                                  ),
                                ),
                                if (_draftNotice.message != null)
                                  _NoticeBanner(
                                    message: _draftNotice.message!,
                                    textKey: const ValueKey(
                                      'draft-save-notice',
                                    ),
                                  ),
                              ],
                            );
                          },
                        ),
                        if (!kIsWeb &&
                            (defaultTargetPlatform == TargetPlatform.macOS ||
                                defaultTargetPlatform ==
                                    TargetPlatform.windows)) ...[
                          const SizedBox(height: 8),
                          Text(strings.exportTranslationNotice),
                          const SizedBox(height: 8),
                          Text(strings.exportWorkspaceNotice),
                          Align(
                            alignment: Alignment.centerLeft,
                            child: OutlinedButton.icon(
                              key: const ValueKey('export-workspace'),
                              onPressed: _exportWorkspace,
                              icon: const Icon(Icons.file_download_outlined),
                              label: Text(strings.exportWorkspace),
                            ),
                          ),
                          Builder(
                            builder: (context) {
                              final backup = _backupService;
                              if (backup == null) {
                                // Backup unavailable: offer nothing rather
                                // than a dead action.
                                return const SizedBox.shrink();
                              }
                              return _backupControls();
                            },
                          ),
                        ],
                        if (!kIsWeb &&
                            (defaultTargetPlatform == TargetPlatform.android ||
                                defaultTargetPlatform ==
                                    TargetPlatform.iOS)) ...[
                          Builder(
                            builder: (context) {
                              final backup = _backupService;
                              if (backup == null) {
                                // Backup unavailable: offer nothing rather
                                // than a dead action.
                                return const SizedBox.shrink();
                              }
                              return _backupControls();
                            },
                          ),
                        ],
                        const SizedBox(height: 12),
                        _translationSlot(context, 0),
                      ],
                    );
                  }
                  return _translationSlot(context, index);
                },
              ),
            ),
          ),
        ),
      ),
    );
    return _privacyShield(
      CallbackShortcuts(
        bindings: <ShortcutActivator, VoidCallback>{
          const SingleActivator(
            LogicalKeyboardKey.keyF,
            control: true,
            includeRepeats: false,
          ): _findFromShortcut,
          const SingleActivator(
            LogicalKeyboardKey.keyF,
            meta: true,
            includeRepeats: false,
          ): _findFromShortcut,
          if (_findReplaceOpen)
            const SingleActivator(
              LogicalKeyboardKey.escape,
              includeRepeats: false,
            ): _closeFindReplace,
        },
        child: FocusScope(
          node: _workspaceFocusNode,
          autofocus: true,
          skipTraversal: true,
          child: scaffold,
        ),
      ),
      strings,
    );
  }

  void _clearFindFeedback() {
    _findStatus = _FindStatus.none;
    _findStatusQuery = '';
    _findCount = 0;
  }

  /// A programmatic document replacement bypasses TextField.onChanged, so it
  /// must clear find feedback itself. Callers own the surrounding setState.
  void _replaceDocumentText(_DraftController controller, String text) {
    controller.replaceText(text);
    _documentRevision++;
    _clearFindFeedback();
  }

  void _onDocumentChanged() {
    _removedFoundQuery = null;
    if (_findStatus == _FindStatus.none &&
        _findStatusQuery.isEmpty &&
        _findCount == 0) {
      return;
    }
    setState(_clearFindFeedback);
  }

  void _onFindQueryChanged() {
    final text = _findQuery.text;
    if (text == _findQueryText) return;
    _findQueryText = text;
    _removedFoundQuery = null;
    if (_findStatus == _FindStatus.none &&
        _findStatusQuery.isEmpty &&
        _findCount == 0) {
      return;
    }
    // The status listens to _findQuery directly; clearing its data here avoids
    // rebuilding the whole workspace for a query-only edit.
    _clearFindFeedback();
  }

  void _toggleFindReplace() {
    if (!_appResumed) return;
    _removedFoundQuery = null;
    setState(() => _findReplaceOpen = !_findReplaceOpen);
  }

  void _focusFindQuery() {
    _findQuery.selection = TextSelection(
      baseOffset: 0,
      extentOffset: _findQuery.text.length,
    );
    // requestFocus() scrolls a newly focused field into view, but a repeated
    // shortcut on an already focused field produces no focus change, so scroll
    // explicitly for that case.
    if (_findQueryFocusNode.hasPrimaryFocus) {
      final context = _findQueryFocusNode.context;
      if (context != null && context.mounted) {
        Scrollable.ensureVisible(context, alignment: 0.5);
      }
    }
    _findQueryFocusNode.requestFocus();
  }

  void _findFromShortcut() {
    if (!_appResumed) return;
    _removedFoundQuery = null;
    if (!_findReplaceOpen) {
      setState(() => _findReplaceOpen = true);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || !_appResumed || !_findReplaceOpen) return;
        _focusFindQuery();
      });
      return;
    }
    _focusFindQuery();
  }

  void _closeFindReplace() {
    if (!_appResumed || !_findReplaceOpen) return;
    final hasCurrentFind =
        _findStatus == _FindStatus.found && _findStatusQuery == _findQuery.text;
    final hasRemovedFind =
        _selectedFindTarget == null &&
        _removedFoundQuery != null &&
        _removedFoundQuery == _findQuery.text;
    // Only hand focus back while Escape closes a find still owned by the
    // query. A click into another editor already moved focus deliberately.
    final handOffFocus =
        _findQueryFocusNode.hasPrimaryFocus &&
        (hasCurrentFind || hasRemovedFind);
    final foundEditor = handOffFocus
        ? _findTargetEditorFocusNode(_selectedFindTarget)
        : null;
    _removedFoundQuery = null;
    _findQueryFocusNode.unfocus(
      disposition: UnfocusDisposition.previouslyFocusedChild,
    );
    setState(() => _findReplaceOpen = false);
    if (!handOffFocus) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _findReplaceOpen) return;
      final context = foundEditor?.context;
      if (context != null && context.mounted) {
        foundEditor!.requestFocus();
      } else {
        _findToggleFocusNode.requestFocus();
      }
    });
  }

  Object? _currentFindTarget(Object? candidate) {
    if (candidate == _FindTargetSource.source) return candidate;
    if (candidate is _TranslationFields && !candidate.isDisposed) {
      return candidate;
    }
    return null;
  }

  TextEditingController? _findTargetController() {
    final target = _currentFindTarget(_selectedFindTarget);
    if (target == _FindTargetSource.source) return _sourceText;
    return target is _TranslationFields ? target.text : null;
  }

  FocusNode? _findTargetEditorFocusNode(Object? candidate) {
    final target = _currentFindTarget(candidate);
    if (target == _FindTargetSource.source) return _sourceTextFocusNode;
    return target is _TranslationFields ? target.textFocusNode : null;
  }

  void _findOnEnter(bool composing) {
    if (composing || !_appResumed || _findQuery.text.isEmpty) return;
    _runFindNext();
  }

  void _runFindNext() {
    final controller = _findTargetController();
    if (controller == null) return;
    final found = findNext(controller, _findQuery.text);
    setState(() {
      _findCount = 0;
      _findStatusQuery = _findQuery.text;
      _findStatus = found ? _FindStatus.found : _FindStatus.noMatch;
    });
  }

  void _runReplaceSelection() {
    final controller = _findTargetController();
    if (controller == null) return;
    final replaced = replaceSelection(
      controller,
      _findQuery.text,
      _findReplacement.text,
    );
    setState(() {
      _findCount = replaced ? 1 : 0;
      _findStatusQuery = _findQuery.text;
      _findStatus = replaced ? _FindStatus.replaced : _FindStatus.mismatch;
    });
  }

  void _runReplaceAll() {
    final controller = _findTargetController();
    if (controller == null) return;
    final count = replaceAll(
      controller,
      _findQuery.text,
      _findReplacement.text,
      maxOutputLength: replaceAllOutputLimit,
    );
    setState(() {
      _findCount = count < 0 ? 0 : count;
      _findStatusQuery = _findQuery.text;
      _findStatus = switch (count) {
        -1 => _FindStatus.limitExceeded,
        0 => _FindStatus.noMatch,
        _ => _FindStatus.replaced,
      };
    });
  }

  String? _statusForQuery(TextEditingValue query, AppLocalizations strings) {
    if (query.text != _findStatusQuery) return null;
    return switch (_findStatus) {
      _FindStatus.none => null,
      _FindStatus.found => strings.findMatchFound,
      _FindStatus.noMatch => strings.findNoMatch,
      _FindStatus.mismatch => strings.findSelectionMismatch,
      _FindStatus.replaced => strings.findReplacedCount(_findCount),
      _FindStatus.limitExceeded => strings.findLimitExceeded,
    };
  }

  Widget _findReplacePanel(AppLocalizations strings) {
    // Keep selection as row identity; resolve its controller only when an
    // action edits the chosen document.
    final target = _currentFindTarget(_selectedFindTarget);
    final hasTarget = target != null;
    final panel = Column(
      key: const ValueKey('find-replace-panel'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 8),
        // Keep query-driven status updates separate from this menu: typing or
        // moving the query must not rebuild every translation target option.
        Row(
          children: [
            Expanded(
              child: KeyedSubtree(
                key: const ValueKey('find-target'),
                child: DropdownButtonFormField<Object>(
                  key: ValueKey(target ?? 'find-target-none'),
                  focusNode: _findTargetFocusNode,
                  initialValue: target,
                  hint: Text(strings.findTarget),
                  isExpanded: true,
                  decoration: InputDecoration(
                    labelText: strings.findTarget,
                    border: const OutlineInputBorder(),
                  ),
                  items: [
                    DropdownMenuItem<Object>(
                      key: const ValueKey('find-target-source'),
                      value: _FindTargetSource.source,
                      child: Text(strings.findSourceTarget),
                    ),
                    for (var index = 0; index < _translations.length; index++)
                      DropdownMenuItem<Object>(
                        key: ValueKey('find-target-translation-${index + 1}'),
                        value: _translations[index],
                        child: Text(strings.findTranslationTarget(index + 1)),
                      ),
                  ],
                  onChanged: !_appResumed
                      ? null
                      : (value) => setState(() {
                          _selectedFindTarget = _currentFindTarget(value);
                          _removedFoundQuery = null;
                          _clearFindFeedback();
                        }),
                ),
              ),
            ),
            ValueListenableBuilder<TextEditingValue>(
              valueListenable: _findQuery,
              builder: (context, query, _) {
                final status = _statusForQuery(query, strings);
                if (status == null) return const SizedBox.shrink();
                return Flexible(
                  child: Semantics(
                    container: true,
                    liveRegion: true,
                    label: status,
                    excludeSemantics: true,
                    child: Padding(
                      padding: const EdgeInsets.only(left: 8),
                      child: Text(status, key: const ValueKey('find-status')),
                    ),
                  ),
                );
              },
            ),
          ],
        ),
        const SizedBox(height: 8),
        ValueListenableBuilder<TextEditingValue>(
          valueListenable: _findQuery,
          builder: (context, value, _) => CallbackShortcuts(
            bindings: {
              const SingleActivator(LogicalKeyboardKey.enter): () {
                // An Enter that commits an IME candidate must not search on
                // text that the IME has not committed yet.
                _findOnEnter(_findQuery.value.composing.isValid);
              },
            },
            child: TextField(
              key: const ValueKey('find-query'),
              controller: _findQuery,
              focusNode: _findQueryFocusNode,
              readOnly: !_appResumed,
              autofillHints: null,
              enableIMEPersonalizedLearning: _allowImePersonalizedLearning,
              textDirection: firstStrongDirection(value.text),
              keyboardType: TextInputType.text,
              minLines: 1,
              maxLines: 2,
              textInputAction: TextInputAction.search,
              onEditingComplete: () {
                // The submit callback runs after editing completes, so record
                // an in-progress IME candidate before clearing it.
                _findSubmitWasComposing = _findQuery.value.composing.isValid;
                _findQuery.clearComposing();
              },
              onSubmitted: (_) {
                _findOnEnter(_findSubmitWasComposing);
                _findSubmitWasComposing = false;
              },
              decoration: InputDecoration(
                labelText: strings.findQuery,
                border: const OutlineInputBorder(),
              ),
            ),
          ),
        ),
        const SizedBox(height: 8),
        ValueListenableBuilder<TextEditingValue>(
          valueListenable: _findReplacement,
          builder: (context, value, _) => TextField(
            key: const ValueKey('find-replacement'),
            controller: _findReplacement,
            readOnly: !_appResumed,
            autofillHints: null,
            enableIMEPersonalizedLearning: _allowImePersonalizedLearning,
            textDirection: firstStrongDirection(value.text),
            minLines: 1,
            maxLines: 2,
            decoration: InputDecoration(
              labelText: strings.findReplacement,
              border: const OutlineInputBorder(),
            ),
          ),
        ),
        const SizedBox(height: 4),
        Text(strings.findLiteralNotice),
        ValueListenableBuilder<TextEditingValue>(
          valueListenable: _findQuery,
          builder: (context, query, _) {
            final canAct = _appResumed && hasTarget && query.text.isNotEmpty;
            return Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Wrap(
                spacing: 8,
                runSpacing: 4,
                children: [
                  OutlinedButton(
                    key: const ValueKey('find-next'),
                    onPressed: canAct ? _runFindNext : null,
                    child: Text(strings.findNextButton),
                  ),
                  OutlinedButton(
                    key: const ValueKey('replace-selection'),
                    onPressed: canAct ? _runReplaceSelection : null,
                    child: Text(strings.replaceButton),
                  ),
                  OutlinedButton(
                    key: const ValueKey('replace-all'),
                    onPressed: canAct ? _runReplaceAll : null,
                    child: Text(strings.replaceAllButton),
                  ),
                ],
              ),
            );
          },
        ),
      ],
    );
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.escape, includeRepeats: false):
            _closeFindReplace,
      },
      child: panel,
    );
  }

  Widget _privacyShield(Widget child, AppLocalizations strings) => Stack(
    fit: StackFit.expand,
    children: [
      Focus(
        key: const ValueKey('workspace-keyboard-shield'),
        skipTraversal: true,
        onKeyEvent: (_, _) =>
            _appResumed ? KeyEventResult.ignored : KeyEventResult.handled,
        child: AbsorbPointer(
          key: const ValueKey('workspace-input-shield'),
          absorbing: !_appResumed,
          child: ExcludeSemantics(
            key: const ValueKey('workspace-semantics-shield'),
            excluding: !_appResumed,
            child: child,
          ),
        ),
      ),
      if (!_appResumed)
        Positioned.fill(
          child: ColoredBox(
            color: Theme.of(context).colorScheme.surface,
            child: Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Text(
                  strings.inactiveDraftNotice,
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.bodyLarge,
                ),
              ),
            ),
          ),
        ),
    ],
  );

  Widget _translationSlot(BuildContext context, int index) {
    final strings = AppLocalizations.of(context)!;
    final child = index < _translations.length
        ? _translationCard(context, index)
        : Align(
            alignment: Alignment.centerLeft,
            child: OutlinedButton.icon(
              focusNode: _addTranslationFocusNode,
              onPressed: _addTranslation,
              icon: const Icon(Icons.add),
              label: Text(strings.addTranslation),
            ),
          );
    final removal = _lastRemoval;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (removal != null && removal.index == index)
          Wrap(
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Semantics(
                liveRegion: true,
                child: Text(strings.translationRemoved),
              ),
              TextButton(
                key: const ValueKey('undo-translation-removal'),
                onPressed: () => _finishRemoval(removal, undo: true),
                child: Text(strings.undoTranslationRemoval),
              ),
              IconButton(
                tooltip: strings.dismissTranslationRemoval,
                onPressed: () => _finishRemoval(removal, undo: false),
                icon: const Icon(Icons.close),
              ),
            ],
          ),
        child,
      ],
    );
  }

  Widget _translationCard(BuildContext context, int index) {
    assert(() {
      _debugTranslationCardBuildCount++;
      return true;
    }());
    final strings = AppLocalizations.of(context)!;
    final fields = _translations[index];
    return Card(
      key: ObjectKey(fields),
      margin: const EdgeInsets.only(bottom: 12),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: _languageField(
                    fields.language,
                    strings.targetLanguageNumber(index + 1),
                    strings.targetLanguageHint,
                    key: ValueKey('target-language-$index'),
                  ),
                ),
                IconButton(
                  key: ValueKey('copy-translation-$index'),
                  tooltip: strings.copyTranslationNumber(index + 1),
                  onPressed: () => _copyTranslation(fields),
                  icon: const Icon(Icons.content_copy),
                ),
                if (!kIsWeb &&
                    (defaultTargetPlatform == TargetPlatform.macOS ||
                        defaultTargetPlatform == TargetPlatform.windows))
                  IconButton(
                    key: ValueKey('export-translation-$index'),
                    tooltip: strings.exportTranslationNumber(index + 1),
                    onPressed: () => _exportTranslation(fields),
                    icon: const Icon(Icons.file_download_outlined),
                  ),
                if (_translations.length > 1)
                  IconButton(
                    key: ValueKey('remove-translation-$index'),
                    tooltip: strings.removeTranslationNumber(index + 1),
                    onPressed: () => _removeTranslation(fields),
                    icon: const Icon(Icons.delete_outline),
                  ),
              ],
            ),
            ListenableBuilder(
              listenable: Listenable.merge([
                _sourceGeneration,
                fields.text,
                fields.language,
              ]),
              builder: (context, _) => !fields.needsReview
                  ? const SizedBox.shrink()
                  : Wrap(
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Semantics(
                          liveRegion: true,
                          child: Text(
                            strings.translationNeedsReview(index + 1),
                          ),
                        ),
                        TextButton(
                          key: ValueKey('mark-reviewed-$index'),
                          onPressed: () => setState(() {
                            fields.markReviewed();
                            _workspaceMutationCount++;
                          }),
                          child: Text(strings.markReviewed),
                        ),
                      ],
                    ),
            ),
            const SizedBox(height: 12),
            _manualTextField(
              key: ValueKey('translation-text-$index'),
              controller: fields.text,
              contentLanguage: fields.language,
              focusNode: fields.textFocusNode,
              label: strings.manualTranslationNumber(index + 1),
              minLines: 4,
              maxLines: 10,
            ),
          ],
        ),
      ),
    );
  }

  Widget _languageField(
    TextEditingController controller,
    String label,
    String hint, {
    required ValueKey<String> key,
  }) => ValueListenableBuilder<TextEditingValue>(
    valueListenable: controller,
    builder: (context, value, _) => Semantics(
      identifier: key.value,
      child: TextField(
        key: key,
        controller: controller,
        readOnly: !_appResumed,
        autofillHints: null,
        enableIMEPersonalizedLearning: _allowImePersonalizedLearning,
        textDirection: firstStrongDirection(value.text),
        minLines: 1,
        maxLines: 2,
        decoration: InputDecoration(
          labelText: label,
          hintText: hint,
          border: const OutlineInputBorder(),
        ),
      ),
    ),
  );

  Widget _manualTextField({
    required ValueKey<String> key,
    required TextEditingController controller,
    required String label,
    required int minLines,
    required int maxLines,
    TextEditingController? contentLanguage,
    FocusNode? focusNode,
  }) {
    Widget field(Locale? locale) => ValueListenableBuilder<TextEditingValue>(
      valueListenable: controller,
      builder: (context, value, _) {
        // Attribute the exact value the field already exposes, so native
        // accessibility reads of the text stay byte-identical; only the voice
        // hint changes. Empty fields are left untouched.
        final attributedValue = locale == null || value.text.isEmpty
            ? null
            : AttributedString(
                value.text,
                attributes: [
                  LocaleStringAttribute(
                    range: TextRange(start: 0, end: value.text.length),
                    locale: locale,
                  ),
                ],
              );
        return Semantics(
          identifier: key.value,
          attributedValue: attributedValue,
          child: TextField(
            key: key,
            controller: controller,
            focusNode: focusNode,
            onChanged: (_) => _onDocumentChanged(),
            readOnly: !_appResumed,
            autofillHints: null,
            enableIMEPersonalizedLearning: _allowImePersonalizedLearning,
            textDirection: firstStrongDirection(value.text),
            minLines: minLines,
            maxLines: maxLines,
            decoration: InputDecoration(
              labelText: label,
              alignLabelWithHint: true,
              border: const OutlineInputBorder(),
            ),
          ),
        );
      },
    );
    if (contentLanguage == null) return field(null);
    return ValueListenableBuilder<TextEditingValue>(
      valueListenable: contentLanguage,
      builder: (context, language, _) =>
          field(parseContentLocale(language.text)),
    );
  }
}

enum _FindStatus { none, found, noMatch, mismatch, replaced, limitExceeded }

enum _FindTargetSource { source }

class _TemporaryDraftNotice extends StatelessWidget {
  const _TemporaryDraftNotice();

  @override
  Widget build(BuildContext context) {
    final notice = AppLocalizations.of(context)!.temporaryDraftNotice;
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

// A null baseline means the card has never contained text. A null generation
// means review is pending, even if a clear temporarily hides the reminder.
typedef _ReviewBaseline = ({int? generation, bool explicit});

// Unlike a saved draft, undo retains review history even for a cleared body.
final class _RemovedTranslation {
  _RemovedTranslation(this.index, _TranslationFields fields)
    : language = fields.languageText,
      body = fields.bodyText,
      baseline = fields._baseline;

  final int index;
  final String language;
  final String body;
  final _ReviewBaseline? baseline;
}

class _TranslationFields {
  _TranslationFields({
    required this.inputEnabled,
    required this.languageText,
    required this.bodyText,
    required this.sourceGeneration,
    required bool needsReview,
  }) : _baseline = bodyText.isEmpty && !needsReview
           ? null
           : (
               generation: needsReview ? null : sourceGeneration.value,
               explicit: bodyText.isNotEmpty && !needsReview,
             );

  _TranslationFields.restore(
    _RemovedTranslation removal, {
    required this.inputEnabled,
    required this.sourceGeneration,
  }) : languageText = removal.language,
       bodyText = removal.body,
       _baseline = removal.baseline;

  final ValueListenable<int> sourceGeneration;
  _ReviewBaseline? _baseline;
  bool get needsReview =>
      bodyText.isNotEmpty && _baseline?.generation != sourceGeneration.value;
  ManualTranslationDraft get draft => ManualTranslationDraft(
    targetLanguage: languageText,
    text: bodyText,
    needsReview: bodyText.isNotEmpty
        ? needsReview
        : _baseline != null && _baseline!.generation != sourceGeneration.value,
  );
  void markReviewed() =>
      _baseline = (generation: sourceGeneration.value, explicit: true);

  final bool Function() inputEnabled;
  String languageText;
  String bodyText;
  _DraftController? _language;
  _DraftController? _text;
  FocusNode? _textFocusNode;

  static int _materializedInstances = 0;

  bool _countedAsMaterialized = false;
  bool _isDisposed = false;

  bool get isDisposed => _isDisposed;

  void _recordMaterialization() {
    if (_countedAsMaterialized) return;
    _countedAsMaterialized = true;
    _materializedInstances++;
  }

  Iterable<_DraftController> get materializedControllers sync* {
    if (_language != null) yield language;
    if (_text != null) yield text;
  }

  _DraftController get language {
    _recordMaterialization();
    return _language ??= _DraftController(inputEnabled, text: languageText)
      ..addListener(() {
        final next = _language!.text;
        if (next == languageText) return;
        languageText = next;
        if (_baseline != null &&
            _baseline!.generation == sourceGeneration.value) {
          _baseline = (generation: null, explicit: false);
        }
      });
  }

  _DraftController get text {
    _recordMaterialization();
    return _text ??= _DraftController(inputEnabled, text: bodyText)
      ..addListener(() {
        final next = _text!.text;
        if (next == bodyText) return;
        bodyText = next;
        if (_baseline == null) {
          _baseline = (generation: sourceGeneration.value, explicit: false);
        } else if (_baseline!.explicit) {
          _baseline = (generation: null, explicit: false);
        }
      });
  }

  FocusNode get textFocusNode {
    _recordMaterialization();
    return _textFocusNode ??= FocusNode();
  }

  void dispose() {
    if (_isDisposed) return;
    _isDisposed = true;
    _language?.dispose();
    _text?.dispose();
    _textFocusNode?.dispose();
    if (_countedAsMaterialized) _materializedInstances--;
  }
}

int _debugTranslationCardBuildCount = 0;

/// Number of translation cards built by the lazy list in debug/test runs.
@visibleForTesting
int get debugTranslationCardBuildCount => _debugTranslationCardBuildCount;

/// Number of translation rows whose controllers or focus nodes exist.
///
/// Exposed only so a bounded widget regression can prove restore does not
/// eagerly materialize every off-screen editor.
@visibleForTesting
int get debugMaterializedTranslationFieldCount =>
    _TranslationFields._materializedInstances;

class _DraftController extends TextEditingController {
  _DraftController(this.inputEnabled, {super.text});

  final bool Function() inputEnabled;

  @override
  set value(TextEditingValue newValue) {
    if (inputEnabled()) super.value = newValue;
  }

  // File import is a programmatic replacement, not incoming user input.
  void replaceText(String text) {
    super.value = TextEditingValue(text: text);
  }
}
