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

Future<bool> _confirmAction({
  required BuildContext context,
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

class _ModelManagementPanel extends StatefulWidget {
  const _ModelManagementPanel({
    required this.trustedModelManifestKeysJson,
    required this.disabled,
    required this.onBusyChanged,
  });

  final String trustedModelManifestKeysJson;
  final bool disabled;
  final ValueChanged<bool> onBusyChanged;

  @override
  State<_ModelManagementPanel> createState() => _ModelManagementPanelState();
}

class _ModelManagementPanelState extends State<_ModelManagementPanel> {
  bool _busy = false;
  EphemeralModelAuthorization? _sessionModelAuthorization;
  final ModelRegistry _modelRegistry = ModelRegistry();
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
    if (_actionsDisabled) {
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
    _setBusy(true);
    setState(() {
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
