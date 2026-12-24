part of '../main.dart';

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

typedef _StoredModelAction = (ModelPackageIdentity, bool delete);

/// Workspace-owned volatile model session: the accepted authorization,
/// the installed-binding registry and the runtime-use consent receipts,
/// shared by this panel and the translation surface over
/// [LocalTranslation]. It persists nothing; a fresh session starts empty
/// and fail-closed. The authorization's lifecycle owns its receipt:
/// replacing or clearing the authorization revokes it (see the
/// authorization setter), so withdrawing acceptance withdraws runtime
/// permission and re-acceptance never silently restores it.
final class ModelSession extends ChangeNotifier {
  ModelRegistry registry = ModelRegistry();
  final ConsentStore consents = ConsentStore();

  EphemeralModelAuthorization? _authorization;

  /// The session's accepted authorization. Assigning a new one — or
  /// clearing it, as the panel does on consent clear, re-review and
  /// disposal — revokes the previous authorization's runtime-use receipt.
  EphemeralModelAuthorization? get authorization => _authorization;
  set authorization(EphemeralModelAuthorization? value) {
    final previousReceiptId = _runtimeUseReceiptId;
    _authorization = value;
    if (previousReceiptId != null) {
      consents.revoke(previousReceiptId);
    }
    notifyListeners();
  }

  static const _runtimeTranslationCapability = 'translation.text';
  static const _localParty = 'kotoha.local';

  String? get _runtimeUseReceiptId {
    final accepted = authorization;
    if (accepted == null) return null;
    return 'runtime-use-${accepted.manifestDigest.substring(0, 16)}';
  }

  /// Whether a live runtime-use receipt covers the session authorization.
  bool get runtimeTranslationAllowed {
    final accepted = authorization;
    if (accepted == null) return false;
    return consents.activeFor(
          accepted.manifestDigest,
          accepted.termsDigest,
          ConsentPurpose.translation,
          _runtimeTranslationCapability,
          accepted.modelId,
          _localParty,
        ) !=
        null;
  }

  /// Mints the runtime-use receipt for the current authorization. Callers
  /// must already have shown the distinct runtime-use confirmation; with
  /// no authorization this grants nothing.
  void grantRuntimeTranslationUse(DateTime now) {
    final accepted = authorization;
    final receiptId = _runtimeUseReceiptId;
    if (accepted == null || receiptId == null) return;
    consents.grant(
      ConsentReceipt(
        id: receiptId,
        manifestDigest: accepted.manifestDigest,
        termsDigest: accepted.termsDigest,
        purpose: ConsentPurpose.translation,
        scope: ConsentScope(
          modelId: accepted.modelId,
          capabilityIds: const {_runtimeTranslationCapability},
        ),
        partyId: _localParty,
        grantedAt: now,
      ),
      now: now,
    );
    notifyListeners();
  }

  /// Withdraws the runtime-use receipt for the current authorization.
  bool revokeRuntimeTranslationUse() {
    final receiptId = _runtimeUseReceiptId;
    final revoked = receiptId != null && consents.revoke(receiptId);
    if (revoked) notifyListeners();
    return revoked;
  }
}

class _ModelManagementPanel extends StatefulWidget {
  const _ModelManagementPanel({
    required this.trustedModelManifestKeysJson,
    required this.disabled,
    required this.onBusyChanged,
    required this.session,
  });

  final String trustedModelManifestKeysJson;
  final bool disabled;
  final ValueChanged<bool> onBusyChanged;
  final ModelSession session;

  @override
  State<_ModelManagementPanel> createState() => _ModelManagementPanelState();
}

class _ModelManagementPanelState extends State<_ModelManagementPanel> {
  bool _busy = false;
  EphemeralModelAuthorization? get _sessionModelAuthorization =>
      widget.session.authorization;
  set _sessionModelAuthorization(EphemeralModelAuthorization? value) =>
      widget.session.authorization = value;
  ModelRegistry get _modelRegistry => widget.session.registry;
  _ModelStatus? _modelStatus;
  Timer? _modelStatusTimer;
  int _modelStatusGeneration = 0;
  final GlobalKey _modelStatusVisibilityKey = GlobalKey(
    debugLabel: 'model-status-visibility',
  );

  bool get _actionsDisabled => widget.disabled || _busy;

  ModelTermsImport get _modelTermsImporter =>
      ModelTermsImport(trustedKeysJson: widget.trustedModelManifestKeysJson);

  void _setBusy(bool busy) {
    if (_busy == busy) return;
    setState(() => _busy = busy);
    widget.onBusyChanged(busy);
  }

  @override
  void dispose() {
    _forgetModelBinding();
    _sessionModelAuthorization = null;
    _modelStatusTimer?.cancel();
    if (_busy) {
      // Release the page action lock without calling setState during unmount.
      final onBusyChanged = widget.onBusyChanged;
      WidgetsBinding.instance.addPostFrameCallback((_) => onBusyChanged(false));
    }
    super.dispose();
  }

  Future<void> _showCoveredFiles(BuildContext context, TermsDocument document) {
    return showDialog<void>(
      context: context,
      builder: (context) => _CoveredFilesDialog(document: document),
    );
  }

  Future<bool> _reviewModelTerms(
    VerifiedTerms review, {
    bool inspectOnly = false,
  }) async {
    return await showDialog<bool>(
          context: context,
          builder: (context) => _ModelTermsReviewDialog(
            review: review,
            inspectOnly: inspectOnly,
            onShowCoveredFiles: _showCoveredFiles,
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
    if (_actionsDisabled) return;
    final importer = _modelTermsImporter;
    if (!importer.hasValidTrustConfiguration) {
      if (!_forgetModelBinding()) {
        _showModelStatus(
          _modelBindingInUseKey,
          AppLocalizations.of(context)!.modelBindingInUse,
        );
        return;
      }
      setState(() => _sessionModelAuthorization = null);
      _showModelStatus(
        _modelConsentStatusKey,
        AppLocalizations.of(context)!.modelTrustUnavailable,
      );
      return;
    }
    await _reviewSelectedModel(
      select: AndroidPackageReader.select,
      import: () =>
          importer.run(const AndroidPackageReader(), _reviewModelTerms),
    );
  }

  Future<void> _importLocalPlamo() async {
    if (_actionsDisabled) return;
    final importer = _modelTermsImporter;
    const reader = AndroidSelectedPackageReader();
    await _reviewSelectedModel(
      select: AndroidPackageReader.select,
      import: () => importer.runUserLocalPlamo(
        reader,
        (files) => ModelFileIntegrity(policy: _modelFilePolicy).verify(files),
        _reviewModelTerms,
      ),
    );
  }

  Future<void> _reviewSelectedModel({
    required Future<bool> Function() select,
    required Future<EphemeralModelAuthorization?> Function() import,
  }) async {
    if (!_forgetModelBinding()) {
      _showModelStatus(
        _modelBindingInUseKey,
        AppLocalizations.of(context)!.modelBindingInUse,
      );
      return;
    }
    _removeCurrentModelStatus();
    _setBusy(true);
    setState(() => _sessionModelAuthorization = null);
    var reviewed = false;
    var accepted = false;
    var failed = false;
    var releaseFailed = false;
    try {
      if (!await select() || !mounted) return;
      reviewed = true;
      final authorization = await import();
      if (!mounted) return;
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
        _setBusy(false);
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

  Future<VerifiedTerms> _verifySelectedAuthorization(
    EphemeralModelAuthorization authorization,
  ) {
    final importer = _modelTermsImporter;
    if (authorization.provenance == ModelPackageProvenance.userLocal) {
      return importer.verifyUserLocalPlamo(
        const AndroidSelectedPackageReader(),
      );
    }
    return importer.verify(const AndroidPackageReader());
  }

  Future<VerifiedTerms> _verifyStoredPackage(
    ModelPackageIdentity package,
    PackageReader reader,
  ) {
    final importer = _modelTermsImporter;
    if (package.provenance == ModelPackageProvenance.userLocal) {
      return importer.verifyStoredUserLocalPlamo(reader);
    }
    return importer.verify(reader);
  }

  /// Withdraws the volatile digest binding after explicit user action. Only
  /// in-memory session state changes; no engine, file, network or persisted
  /// authorization is involved.
  void _clearModelConsent() {
    if (_actionsDisabled) return;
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

  Future<void> _grantRuntimeUse() async {
    final accepted = _sessionModelAuthorization;
    if (accepted == null || _actionsDisabled) return;
    final strings = AppLocalizations.of(context)!;
    if (!await _confirmAction(
          context: context,
          key: 'model-runtime-use',
          title: strings.allowModelRuntimeUse,
          description: strings.allowModelRuntimeUseBody(accepted.modelId),
          confirm: strings.allowModelRuntimeUse,
        ) ||
        !mounted ||
        !identical(accepted, _sessionModelAuthorization)) {
      return;
    }
    setState(
      () => widget.session.grantRuntimeTranslationUse(DateTime.now().toUtc()),
    );
  }

  void _revokeRuntimeUse() {
    if (_actionsDisabled) return;
    setState(() => widget.session.revokeRuntimeTranslationUse());
  }

  Future<void> _copyModelPackage() async {
    final accepted = _sessionModelAuthorization;
    if (accepted == null || _actionsDisabled) return;
    final strings = AppLocalizations.of(context)!;
    if (!_modelFilePolicy.allowsFiles(accepted.allDeclaredFiles)) {
      _showModelStatus(
        _modelStorageStatusKey,
        strings.modelCopyPolicyUnavailable,
      );
      return;
    }
    _setBusy(true);
    var copied = false;
    var selectionRequested = false;
    String? message;
    try {
      if (!await _confirmAction(
            context: context,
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
      final verified = await _verifySelectedAuthorization(accepted);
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
        _setBusy(false);
        if (message != null) _showModelStatus(_modelStorageStatusKey, message);
      }
    }
  }

  Future<void> _manageStoredModels() async {
    if (_actionsDisabled) return;
    final strings = AppLocalizations.of(context)!;
    _setBusy(true);
    try {
      final choice = await showDialog<_StoredModelAction>(
        context: context,
        builder: (_) => const _StoredModelsDialog(),
      );
      if (!mounted || choice == null) return;
      final (package, delete) = choice;
      if (!delete) {
        try {
          final verified = await _verifyStoredPackage(
            package,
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
              context: context,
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
      if (mounted) _setBusy(false);
    }
  }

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
    if (authorization == null || _actionsDisabled) {
      return;
    }
    if (!await _confirmModelFileIntegrity() || !mounted) return;
    _setBusy(true);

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
          final verified = await _verifySelectedAuthorization(authorization);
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
      if (mounted) _setBusy(false);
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

  @override
  Widget build(BuildContext context) {
    final strings = AppLocalizations.of(context)!;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Padding(
          padding: const EdgeInsets.only(bottom: 4),
          child: Text(
            strings.modelFolderProviderNotice,
            key: const ValueKey('model-folder-provider-notice'),
          ),
        ),
        Align(
          alignment: Alignment.centerLeft,
          child: OutlinedButton.icon(
            key: const ValueKey('review-model-terms'),
            onPressed: _actionsDisabled ? null : _importModelTerms,
            icon: const Icon(Icons.policy_outlined),
            label: Text(strings.reviewModelTerms),
          ),
        ),
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Text(strings.modelLocalImportDescription),
        ),
        Align(
          alignment: Alignment.centerLeft,
          child: OutlinedButton.icon(
            key: const ValueKey('import-local-plamo'),
            onPressed: _actionsDisabled ? null : _importLocalPlamo,
            icon: const Icon(Icons.folder_open_outlined),
            label: Text(strings.importLocalPlamo),
          ),
        ),
        if (_sessionModelAuthorization != null)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
              strings.modelSessionActive(_sessionModelAuthorization!.modelId),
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
        if (_sessionModelAuthorization != null &&
            widget.session.runtimeTranslationAllowed)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
              strings.modelRuntimeUseActive,
              key: const ValueKey('model-runtime-use-active'),
            ),
          ),
        if (_sessionModelAuthorization != null &&
            widget.session.runtimeTranslationAllowed)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Align(
              alignment: Alignment.centerLeft,
              child: OutlinedButton.icon(
                key: const ValueKey('revoke-model-runtime-use'),
                onPressed: _actionsDisabled ? null : _revokeRuntimeUse,
                icon: const Icon(Icons.block_outlined),
                label: Text(strings.revokeModelRuntimeUse),
              ),
            ),
          ),
        if (_sessionModelAuthorization != null &&
            _modelRegistry.activeId ==
                _sessionModelAuthorization!.manifestDigest &&
            !widget.session.runtimeTranslationAllowed)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Align(
              alignment: Alignment.centerLeft,
              child: OutlinedButton.icon(
                key: const ValueKey('allow-model-runtime-use'),
                onPressed: _actionsDisabled ? null : _grantRuntimeUse,
                icon: const Icon(Icons.translate_outlined),
                label: Text(strings.allowModelRuntimeUse),
              ),
            ),
          ),
        if (_sessionModelAuthorization != null)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Align(
              alignment: Alignment.centerLeft,
              child: OutlinedButton.icon(
                key: const ValueKey('clear-model-consent'),
                onPressed: _actionsDisabled ? null : _clearModelConsent,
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
                onPressed: _actionsDisabled ? null : _verifyModelFiles,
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
              onPressed: _actionsDisabled ? null : _copyModelPackage,
              icon: const Icon(Icons.copy_outlined),
              label: Text(strings.copyModelPackage),
            ),
          ),
        Align(
          alignment: Alignment.centerLeft,
          child: OutlinedButton.icon(
            key: const ValueKey('stored-model-packages'),
            onPressed: _actionsDisabled ? null : _manageStoredModels,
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
              child: Text(_modelStatus!.message, key: _modelStatus!.key),
            ),
          ),
      ],
    );
  }
}
