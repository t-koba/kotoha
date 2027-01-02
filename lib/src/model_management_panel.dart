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
  /// clearing it — revokes the previous authorization's runtime-use receipt.
  /// Session disposal revokes and clears it without notifying listeners.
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
    if (accepted == null || registry.releaseFailed) return false;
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
    if (accepted == null || receiptId == null || registry.releaseFailed) return;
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

  @override
  void dispose() {
    final receiptId = _runtimeUseReceiptId;
    _authorization = null;
    if (receiptId != null) consents.revoke(receiptId);
    super.dispose();
  }
}

class _ModelManagementPanel extends StatefulWidget {
  const _ModelManagementPanel({
    required this.trustedModelManifestKeysJson,
    required this.disabled,
    required this.onBusyChanged,
    required this.session,
    required this.resourceController,
    required this.translation,
  });

  final String trustedModelManifestKeysJson;
  final bool disabled;
  final ValueChanged<bool> onBusyChanged;
  final ModelSession session;
  final ResourceController resourceController;
  final LocalTranslation translation;

  @override
  State<_ModelManagementPanel> createState() => _ModelManagementPanelState();
}

enum _Transfer { localImport, verify, copy }

class _ModelManagementPanelState extends State<_ModelManagementPanel> {
  bool _busy = false;
  _Transfer? _transfer;
  Future<void>? _earlyRelease;

  Future<bool> _stream(_Transfer action, Future<bool> Function() run) async {
    if (!mounted) return false;
    setState(() => _transfer = action);
    try {
      final success = await run();
      // A committed copy wins the native rename/cancel race. A check that
      // finished while cancellation was in flight must not grant approval.
      return success && (action == _Transfer.copy || _earlyRelease == null);
    } finally {
      if (mounted) setState(() => _transfer = null);
    }
  }

  Future<void> _releaseSelection() async {
    try {
      await (_earlyRelease ?? AndroidPackageReader.release());
    } finally {
      _earlyRelease = null;
    }
  }

  Widget _transferButton(
    _Transfer action,
    String key,
    IconData icon,
    String label,
    VoidCallback start,
  ) {
    final streaming = _transfer == action;
    final strings = AppLocalizations.of(context)!;
    void cancel() {
      if (_transfer != action || _earlyRelease != null) return;
      // Releasing the temporary tree cancels its pending native operation.
      // Observe any failure in the owning action's finally, even if the
      // release reply arrives before the stream reply.
      setState(() {
        _earlyRelease = AndroidPackageReader.release()..ignore();
      });
    }

    return Align(
      alignment: Alignment.centerLeft,
      child: OutlinedButton.icon(
        key: ValueKey(streaming ? 'cancel-model-transfer' : key),
        onPressed: streaming
            ? (_earlyRelease == null ? cancel : null)
            : (_actionsDisabled ? null : start),
        icon: Icon(streaming ? Icons.cancel_outlined : icon),
        label: Text(
          streaming
              ? (action == _Transfer.copy
                    ? strings.cancelModelCopy
                    : strings.cancelModelCheck)
              : label,
        ),
      ),
    );
  }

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

  Future<bool> _reviewModelTerms(VerifiedTerms review) async {
    if (!mounted) return false;
    return await showDialog<bool>(
          context: context,
          builder: (context) => _ModelTermsReviewDialog(
            review: review,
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
    if (!await _confirmModelFileIntegrity() || !mounted) return;
    final importer = _modelTermsImporter;
    const reader = AndroidSelectedPackageReader();
    await _reviewSelectedModel(
      select: AndroidPackageReader.select,
      import: () => importer.runUserLocalPlamo(
        reader,
        (files) => _stream(
          _Transfer.localImport,
          () => ModelFileIntegrity(policy: _modelFilePolicy).verify(files),
        ),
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
          _earlyRelease == null
              ? AppLocalizations.of(context)!.modelPackageFailure
              : AppLocalizations.of(context)!.modelIntegrityFailure,
        );
      }
    } finally {
      try {
        await _releaseSelection();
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

  // Only the app-private store can supply weights to the native runtime.
  bool _activateCopy(EphemeralModelAuthorization accepted) {
    try {
      if (_modelRegistry.activeId == accepted.manifestDigest &&
          identical(accepted, _sessionModelAuthorization)) {
        return true;
      }
      if (!_forgetModelBinding()) return false;
      _sessionModelAuthorization = accepted;
      _modelRegistry.install(accepted);
      _modelRegistry.activate(accepted.manifestDigest);
      return true;
    } on ModelRegistryException {
      return false;
    }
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

  Future<void> _grantRuntimeUse(String directions) async {
    final accepted = _sessionModelAuthorization;
    if (accepted == null || _actionsDisabled) return;
    final strings = AppLocalizations.of(context)!;
    if (!await _confirmAction(
          context: context,
          key: 'model-runtime-use',
          title: strings.allowModelRuntimeUse,
          description:
              '${strings.allowModelRuntimeUseBody(accepted.modelId)}\n\n$directions',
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
    var released = false;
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
      copied = await _stream(
        _Transfer.copy,
        () => AndroidPackageReader.store(accepted, _modelFilePolicy),
      );
      message = copied ? strings.modelCopySuccess : strings.modelCopyFailure;
    } on PlatformException catch (error) {
      message =
          error.code == AndroidPackageReader.unsupportedStoreFormatErrorCode
          ? strings.modelStoredUnsupportedFormat
          : strings.modelCopyFailure;
    } catch (_) {
      message = strings.modelCopyFailure;
    } finally {
      if (selectionRequested) {
        try {
          await _releaseSelection();
          released = true;
        } catch (_) {
          message = copied
              ? strings.modelCopyReleaseFailure
              : strings.modelCopyFailure;
        }
      }
      if (mounted) {
        if (copied &&
            released &&
            identical(accepted, _sessionModelAuthorization) &&
            !_activateCopy(accepted)) {
          message = strings.modelBindingFailed;
        }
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
          final accepted = await _modelTermsImporter.runStored(
            AndroidPackageReader(storedManifestDigest: package.manifestDigest),
            package,
            _reviewModelTerms,
          );
          if (!mounted || accepted == null) return;
          _removeCurrentModelStatus();
          if (!_activateCopy(accepted)) _showModelBindingFailure();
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
  void _failModelVerification() {
    if (!_forgetModelBinding()) {
      _showModelBindingFailure();
      return;
    }
    // The keyed indicator reads the registry's active binding.
    if (mounted) setState(() {});
    widget.session.revokeRuntimeTranslationUse();
    _showModelIntegrityResult(false);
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
          // manifest and terms. Reverify its metadata and require the
          // exact reviewed identity before treating its files as this model.
          final verified = await _verifySelectedAuthorization(authorization);
          if (!identical(authorization, _sessionModelAuthorization) ||
              verified.identity != authorization.identity) {
            checkFailed = true;
          } else {
            matched = await _stream(
              _Transfer.verify,
              () =>
                  ModelFileIntegrity(policy: _modelFilePolicy)
                      .verify(authorization.declaredFiles),
            );
          }
        }
      } on Exception {
        checkFailed = true;
      } finally {
        // A match is reported only after the temporary selection is released.
        try {
          await _releaseSelection();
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
    _showModelIntegrityResult(true);
  }

  @override
  Widget build(BuildContext context) {
    final strings = AppLocalizations.of(context)!;
    if (_modelRegistry.releaseFailed) {
      return Text(strings.modelReleaseFailed);
    }
    final accepted = _sessionModelAuthorization;
    final allowed = widget.session.runtimeTranslationAllowed;
    final resourceController = widget.resourceController;
    final routes = accepted == null
        ? ''
        : widget.translation
              .deployedRoutes(accepted)
              .map((route) => '${route.source} → ${route.target}')
              .join(', ');
    final directions = routes.isEmpty
        ? null
        : strings.modelTranslationDirections(routes);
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
          child: Text(
            strings.modelLocalImportDescription(userLocalPlamoFiles.join('\n')),
          ),
        ),
        _transferButton(
          _Transfer.localImport,
          'import-local-plamo',
          Icons.folder_open_outlined,
          strings.importLocalPlamo,
          _importLocalPlamo,
        ),
        if (accepted != null)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
              strings.modelSessionActive(accepted.modelId),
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
        if (directions != null)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(directions),
          ),
        if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: SwitchListTile(
              key: const ValueKey('battery-saver-translation-policy'),
              contentPadding: EdgeInsets.zero,
              title: Text(strings.batterySaverPolicyTitle),
              subtitle: Text(
                resourceController.batterySaverPolicyLocked
                    ? strings.batterySaverPolicyEnforced
                    : strings.batterySaverPolicyDescription,
              ),
              value:
                  resourceController.batterySaverPolicy ==
                  BatterySaverPolicy.pauseNewTranslation,
              onChanged: resourceController.batterySaverPolicyLocked
                  ? null
                  : (pause) {
                      setState(() {
                        resourceController.setBatterySaverPolicy(
                          pause
                              ? BatterySaverPolicy.pauseNewTranslation
                              : BatterySaverPolicy.allowRequestedTranslation,
                        );
                      });
                    },
            ),
          ),
        if (allowed) ...[
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
              strings.modelRuntimeUseActive,
              key: const ValueKey('model-runtime-use-active'),
            ),
          ),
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
        ] else if (accepted != null && directions == null)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(strings.translateOnDeviceUnavailable),
          )
        else if (accepted != null &&
            directions != null &&
            _modelRegistry.activeId == accepted.manifestDigest)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Align(
              alignment: Alignment.centerLeft,
              child: OutlinedButton.icon(
                key: const ValueKey('allow-model-runtime-use'),
                onPressed: _actionsDisabled
                    ? null
                    : () => _grantRuntimeUse(directions),
                icon: const Icon(Icons.translate_outlined),
                label: Text(strings.allowModelRuntimeUse),
              ),
            ),
          ),
        if (accepted != null) ...[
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
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: _transferButton(
              _Transfer.verify,
              'verify-model-files',
              Icons.fingerprint_outlined,
              strings.verifyModelFiles,
              _verifyModelFiles,
            ),
          ),
          _transferButton(
            _Transfer.copy,
            'copy-model-package',
            Icons.copy_outlined,
            strings.copyModelPackage,
            _copyModelPackage,
          ),
        ],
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
