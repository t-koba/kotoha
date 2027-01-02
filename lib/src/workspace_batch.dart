part of '../main.dart';

bool get _supportsBatchDocuments =>
    !kIsWeb &&
    (defaultTargetPlatform == TargetPlatform.macOS ||
        defaultTargetPlatform == TargetPlatform.windows ||
        defaultTargetPlatform == TargetPlatform.android ||
        defaultTargetPlatform == TargetPlatform.iOS);

enum _BatchDocumentStatus { waiting, translating, completed, stopped, failed }

final class _BatchDocument {
  _BatchDocument({required this.sourceText, required this.inputSnapshot});

  final String sourceText;
  final String inputSnapshot;
  final TextEditingController outputController = TextEditingController();
  _BatchDocumentStatus status = _BatchDocumentStatus.waiting;
  bool needsReview = false;
  String? _generatedOutput;

  bool get hasEditedOutput =>
      status == _BatchDocumentStatus.completed &&
      _generatedOutput != null &&
      output != _generatedOutput;

  String get output => outputController.text;

  set output(String value) {
    outputController.value = TextEditingValue(
      text: value,
      selection: TextSelection.collapsed(offset: value.length),
    );
  }

  void dispose() => outputController.dispose();
}

final class _BatchIdentity {
  _BatchIdentity({
    required this.sourceLanguage,
    required this.targetLanguage,
    required List<GlossaryTerm> glossary,
    required this.manifestDigest,
    required this.termsDigest,
    required this.modelId,
    required this.provenance,
    required this.signatureSha256,
  }) : glossary = List<GlossaryTerm>.unmodifiable(glossary);

  final String sourceLanguage;
  final String targetLanguage;
  final List<GlossaryTerm> glossary;
  final String manifestDigest;
  final String termsDigest;
  final String modelId;
  final ModelPackageProvenance provenance;
  final String? signatureSha256;
}

mixin _WorkspaceBatch on State<TextWorkspacePage>
    implements _WorkspaceTransfer {
  ModelSession get _modelSession;
  ResourceController get _resourceController;
  LocalTranslation get _localTranslation;
  void _cancelResourceIdleRelease();
  Future<void> _awaitNativeModelRelease();
  Future<void> _requestNativeModelRelease();
  void _completeResourceJob(ResourceJobHandle handle);
  @override
  DraftController get _sourceLanguage;
  ValueNotifier<List<GlossaryTerm>> get _glossaryTerms;
  @override
  List<GlossaryTerm> get _glossary;
  @override
  List<_TranslationFields> get _translations;
  @override
  bool get _modelActionsDisabled;
  bool get _cardTranslationActive;
  bool get _allowImePersonalizedLearning;
  @override
  set _importing(bool value);
  PlanRequest? _batchTranslationRequest({
    required String sourceLanguage,
    required String targetLanguage,
  });

  final List<_BatchDocument> _batchDocuments = [];
  final Random _batchSnapshotRandom = Random.secure();
  final _batchNotice = _TimedNotice();
  _BatchIdentity? _batchIdentity;
  int? _batchPausedIndex;
  AndroidLocalTranslationOperation? _batchOperation;
  Future<bool>? _clearBatchPrompt;
  bool _running = false;
  bool _batchStopRequested = false;

  bool get _batchRunning => _running;

  @override
  bool get _hasEditedBatchOutput =>
      _batchDocuments.any((document) => document.hasEditedOutput);

  void _disposeBatchDocuments() {
    for (final document in _batchDocuments) {
      document.dispose();
    }
    _batchDocuments.clear();
  }

  void _disposeBatch() {
    _batchStopRequested = true;
    _batchOperation?.cancel();
    _batchOperation = null;
    if (!_running) _disposeBatchDocuments();
    _batchNotice.dispose();
  }

  void _clearBatchNotice() => _batchNotice.clear(
    _batchNotice.generation,
    isMounted: () => mounted,
    markDirty: (update) => setState(update),
  );

  void _showBatchNotice(String message) {
    if (!mounted) return;
    _batchNotice.show(
      message,
      _batchNotice.generation,
      isMounted: () => mounted,
      markDirty: (update) => setState(update),
    );
  }

  Future<void> _addBatchDocument() async {
    if (_running ||
        _modelActionsDisabled ||
        _cardTranslationActive ||
        _translations.isEmpty ||
        _batchTranslationRequest(
              sourceLanguage: _sourceLanguage.text,
              targetLanguage: _translations.first.languageText,
            ) ==
            null) {
      return;
    }
    _clearBatchNotice();
    setState(() => _importing = true);
    try {
      final text = await _pickSourceDocumentText();
      if (!mounted || text == null) return;
      if (text.trim().isEmpty) {
        _showBatchNotice(
          AppLocalizations.of(context)!.batchEmptyDocumentNotice,
        );
        return;
      }
      setState(() {
        _batchDocuments.add(
          _BatchDocument(
            sourceText: text,
            inputSnapshot: _newInputSnapshot(_batchSnapshotRandom),
          ),
        );
      });
    } on TextDocumentTooLarge {
      if (mounted) {
        _showBatchNotice(
          AppLocalizations.of(context)!.importSourceTooLargeNotice,
        );
      }
    } on Exception {
      if (mounted) {
        _showBatchNotice(AppLocalizations.of(context)!.importFailureNotice);
      }
    } finally {
      _finishImporting();
    }
  }

  Future<void> _clearBatch() async {
    if (_running || _batchDocuments.isEmpty) return;
    if (_hasEditedBatchOutput && !await _confirmClearEditedBatch()) return;
    if (!mounted || _running || _batchDocuments.isEmpty) return;
    _batchOperation?.cancel();
    _batchOperation = null;
    _clearBatchNotice();
    setState(() {
      _disposeBatchDocuments();
      _batchIdentity = null;
      _batchPausedIndex = null;
      _batchStopRequested = false;
    });
  }

  Future<bool> _confirmClearEditedBatch() =>
      _clearBatchPrompt ??= _showClearEditedBatchPrompt().whenComplete(() {
        _clearBatchPrompt = null;
      });

  Future<bool> _showClearEditedBatchPrompt() async {
    final strings = AppLocalizations.of(context)!;
    return await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            title: Text(strings.clearEditedBatchTitle),
            content: Text(strings.clearEditedBatchQuestion),
            actions: [
              TextButton(
                key: const ValueKey('clear-batch-cancel'),
                onPressed: () => Navigator.pop(context, false),
                child: Text(strings.cancelImport),
              ),
              TextButton(
                key: const ValueKey('clear-batch-confirm'),
                onPressed: () => Navigator.pop(context, true),
                child: Text(strings.clearBatch),
              ),
            ],
          ),
        ) ??
        false;
  }

  int? _firstIncompleteBatchIndex() {
    for (var i = 0; i < _batchDocuments.length; i++) {
      if (_batchDocuments[i].status != _BatchDocumentStatus.completed) {
        return i;
      }
    }
    return null;
  }

  _BatchIdentity _captureBatchIdentity(
    EphemeralModelAuthorization authorization,
  ) => _BatchIdentity(
    sourceLanguage: _sourceLanguage.text,
    targetLanguage: _translations.isEmpty
        ? ''
        : _translations.first.languageText,
    glossary: _glossary,
    manifestDigest: authorization.manifestDigest,
    termsDigest: authorization.termsDigest,
    modelId: authorization.modelId,
    provenance: authorization.provenance,
    signatureSha256: authorization.signatureSha256,
  );

  bool _batchIdentityMatches(_BatchIdentity identity) {
    final session = _modelSession;
    final authorization = session.authorization;
    if (authorization == null ||
        session.registry.activeId != identity.manifestDigest) {
      return false;
    }
    if (identity.sourceLanguage != _sourceLanguage.text) return false;
    final targetLanguage = _translations.isEmpty
        ? ''
        : _translations.first.languageText;
    if (identity.targetLanguage != targetLanguage) return false;
    if (!listEquals(identity.glossary, _glossary)) return false;
    return identity.manifestDigest == authorization.manifestDigest &&
        identity.termsDigest == authorization.termsDigest &&
        identity.modelId == authorization.modelId &&
        identity.provenance == authorization.provenance &&
        identity.signatureSha256 == authorization.signatureSha256;
  }

  bool _batchCancelled() {
    if (_batchStopRequested || !mounted) return true;
    final identity = _batchIdentity;
    if (identity == null || !_batchIdentityMatches(identity)) return true;
    return !_modelSession.runtimeTranslationAllowed;
  }

  void _showBatchInterruption(AppLocalizations strings) {
    if (!mounted) return;
    final identity = _batchIdentity;
    if (identity != null && !_batchIdentityMatches(identity)) {
      _showBatchNotice(strings.batchIdentityChangedNotice);
    } else if (!_modelSession.runtimeTranslationAllowed) {
      _showBatchNotice(strings.translateOnDeviceUnavailable);
    }
  }

  Future<({ResourceJobHandle? handle, bool batterySaverBlocked})>
  _admitTranslationResourceJob() async {
    if (!mounted) return (handle: null, batterySaverBlocked: false);
    _cancelResourceIdleRelease();
    try {
      await _awaitNativeModelRelease();
    } catch (_) {
      return (handle: null, batterySaverBlocked: false);
    }
    if (!mounted) return (handle: null, batterySaverBlocked: false);
    ResourceObservation observation;
    try {
      observation = await _localTranslation.observeResources();
    } on Exception {
      observation = const ResourceObservation();
    }
    if (!mounted) return (handle: null, batterySaverBlocked: false);
    ({ResourceJobHandle? handle, bool batterySaverBlocked}) refused() => (
      handle: null,
      batterySaverBlocked: _resourceController.wouldRetreatForBatterySaver(
        observation,
      ),
    );
    try {
      var admission = _resourceController.requestJob(
        requiresModel: true,
        observation: observation,
      );
      if (admission.decision == ResourceDecision.release) {
        unawaited(_requestNativeModelRelease());
        return refused();
      }
      if (admission.decision == ResourceDecision.reloadNeeded) {
        // Native teardown must have succeeded before this cold-load permission.
        try {
          await _awaitNativeModelRelease();
        } catch (_) {
          return (handle: null, batterySaverBlocked: false);
        }
        // Acknowledge permission to attempt a cold native load; this state
        // change is not evidence that the model loaded successfully.
        _resourceController.acknowledgeReload();
        admission = _resourceController.requestJob(
          requiresModel: true,
          observation: observation,
        );
      }
      if (admission.decision == ResourceDecision.release) {
        unawaited(_requestNativeModelRelease());
        return refused();
      }
      return admission.decision == ResourceDecision.admit
          ? (handle: admission.handle, batterySaverBlocked: false)
          : refused();
    } on ResourceException {
      return (handle: null, batterySaverBlocked: false);
    }
  }

  Future<void> _startBatch() async {
    if (_running ||
        _modelActionsDisabled ||
        _cardTranslationActive ||
        !appResumed) {
      return;
    }
    final strings = AppLocalizations.of(context)!;
    final authorization = _modelSession.authorization;
    if (authorization == null) {
      _showBatchNotice(strings.translateOnDeviceUnavailable);
      return;
    }
    final existingIdentity = _batchIdentity;
    if (existingIdentity != null && !_batchIdentityMatches(existingIdentity)) {
      _showBatchNotice(strings.batchIdentityChangedNotice);
      return;
    }
    final startIndex = _firstIncompleteBatchIndex();
    if (startIndex == null) return;
    final identity = existingIdentity ?? _captureBatchIdentity(authorization);
    final request = _batchTranslationRequest(
      sourceLanguage: identity.sourceLanguage,
      targetLanguage: identity.targetLanguage,
    );
    if (request == null) {
      _showBatchNotice(strings.translateOnDeviceUnavailable);
      return;
    }
    if (_resourceController.state != ResourceState.active) {
      _showBatchNotice(strings.translateInterrupted);
      return;
    }
    _clearBatchNotice();
    _batchIdentity = identity;
    await _runBatch(startIndex, identity);
  }

  Future<void> _resumeBatch() async {
    if (_running ||
        _modelActionsDisabled ||
        _cardTranslationActive ||
        !appResumed) {
      return;
    }
    final strings = AppLocalizations.of(context)!;
    final identity = _batchIdentity;
    final startIndex = _batchPausedIndex;
    if (identity == null ||
        startIndex == null ||
        startIndex < 0 ||
        startIndex >= _batchDocuments.length) {
      return;
    }
    if (!_batchIdentityMatches(identity)) {
      _showBatchNotice(strings.batchIdentityChangedNotice);
      return;
    }
    final request = _batchTranslationRequest(
      sourceLanguage: identity.sourceLanguage,
      targetLanguage: identity.targetLanguage,
    );
    if (request == null) {
      _showBatchNotice(strings.translateOnDeviceUnavailable);
      return;
    }
    if (_resourceController.state != ResourceState.active) {
      _showBatchNotice(strings.translateInterrupted);
      return;
    }
    _clearBatchNotice();
    await _runBatch(startIndex, identity);
  }

  void _stopBatch() {
    if (!_running) return;
    _batchStopRequested = true;
    _batchOperation?.cancel();
  }

  Future<void> _runBatch(int startIndex, _BatchIdentity identity) async {
    _running = true;
    _batchStopRequested = false;
    _batchPausedIndex = startIndex;
    final strings = AppLocalizations.of(context)!;
    final targetField = _translations.first;
    final inputs = Listenable.merge([
      _sourceLanguage,
      _glossaryTerms,
      _modelSession,
      targetField.language,
    ]);
    void onInputsChanged() {
      if (!_running) return;
      final currentIdentity = _batchIdentity;
      if (currentIdentity == null ||
          !_batchIdentityMatches(currentIdentity) ||
          !_modelSession.runtimeTranslationAllowed) {
        _batchStopRequested = true;
        _batchOperation?.cancel();
      }
    }

    inputs.addListener(onInputsChanged);
    if (mounted) setState(() {});
    try {
      var index = startIndex;
      while (index < _batchDocuments.length) {
        final document = _batchDocuments[index];
        _batchPausedIndex = index;
        if (_batchStopRequested) {
          if (document.status != _BatchDocumentStatus.completed) {
            document.status = _BatchDocumentStatus.stopped;
            document.output = '';
            document.needsReview = false;
          }
          _showBatchInterruption(strings);
          break;
        }
        if (!_batchIdentityMatches(identity) ||
            !_modelSession.runtimeTranslationAllowed) {
          document.status = _BatchDocumentStatus.stopped;
          document.output = '';
          document.needsReview = false;
          _showBatchInterruption(strings);
          break;
        }
        if (_resourceController.state == ResourceState.background ||
            !appResumed) {
          document.status = _BatchDocumentStatus.stopped;
          document.output = '';
          document.needsReview = false;
          _showBatchNotice(strings.translateInterrupted);
          break;
        }
        final authorization = _modelSession.authorization;
        final request = authorization == null
            ? null
            : _batchTranslationRequest(
                sourceLanguage: identity.sourceLanguage,
                targetLanguage: identity.targetLanguage,
              );
        if (authorization == null || request == null) {
          document.status = _BatchDocumentStatus.stopped;
          document.output = '';
          document.needsReview = false;
          final currentIdentity = _batchIdentity;
          if (currentIdentity != null &&
              !_batchIdentityMatches(currentIdentity)) {
            _showBatchNotice(strings.batchIdentityChangedNotice);
          } else {
            _showBatchNotice(strings.translateOnDeviceUnavailable);
          }
          break;
        }
        final resourceAdmission = await _admitTranslationResourceJob();
        final handle = resourceAdmission.handle;
        if (handle == null) {
          document.status = _BatchDocumentStatus.stopped;
          document.output = '';
          document.needsReview = false;
          if (_resourceController.state == ResourceState.background) {
            _showBatchNotice(strings.translateInterrupted);
          } else if (_batchCancelled()) {
            _showBatchInterruption(strings);
          } else if (resourceAdmission.batterySaverBlocked) {
            _showBatchNotice(strings.batterySaverTranslationPausedNotice);
          } else {
            _showBatchNotice(strings.translateResourcesExhausted);
          }
          break;
        }
        document.status = _BatchDocumentStatus.translating;
        document.output = '';
        document.needsReview = false;
        _batchOperation = null;
        if (mounted) setState(() {});
        var interruptedByBackground = false;
        var interruptedByResourcePressure = false;
        var interruptedByBatterySaver = false;
        try {
          final result = await _translateLocalText(
            translation: _localTranslation,
            consents: _modelSession.consents,
            registry: _modelSession.registry,
            authorization: authorization,
            request: request,
            sourceText: document.sourceText,
            sourceLanguage: identity.sourceLanguage,
            targetLanguage: identity.targetLanguage,
            glossaryTerms: directionalPromptTerms(
              identity.glossary,
              sourceLanguage: identity.sourceLanguage,
              targetLanguage: identity.targetLanguage,
            ),
            inputSnapshot: document.inputSnapshot,
            onActive: (operation) => _batchOperation = operation,
            isCancelled: _batchCancelled,
            beforeDispatch: () async {
              if (!_resourceController.canContinueModelJob(handle)) {
                interruptedByBackground = true;
                _batchStopRequested = true;
                return false;
              }
              if (_batchCancelled()) return false;
              ResourceObservation observation;
              try {
                observation = await _localTranslation.observeResources();
              } on Exception {
                observation = const ResourceObservation();
              }
              if (!_resourceController.canContinueModelJob(handle)) {
                interruptedByBackground = true;
                _batchStopRequested = true;
                return false;
              }
              if (_batchCancelled()) return false;
              if (_resourceController.observe(observation) ==
                  ResourceDecision.retreat) {
                interruptedByBatterySaver = _resourceController
                    .wouldRetreatForBatterySaver(observation);
                _resourceController.requestRetreat();
                interruptedByResourcePressure = true;
                _batchStopRequested = true;
                return false;
              }
              return !_batchCancelled();
            },
          );
          if (result == null) {
            document.status = _BatchDocumentStatus.stopped;
            document.output = '';
            document.needsReview = false;
            if (mounted) {
              final currentIdentity = _batchIdentity;
              if (currentIdentity != null &&
                  !_batchIdentityMatches(currentIdentity)) {
                _showBatchNotice(strings.batchIdentityChangedNotice);
              } else if (interruptedByBackground) {
                _showBatchNotice(strings.translateInterrupted);
              } else if (interruptedByBatterySaver) {
                _showBatchNotice(strings.batterySaverTranslationPausedNotice);
              } else if (interruptedByResourcePressure) {
                _showBatchNotice(strings.translateResourcesExhausted);
              } else {
                _showBatchInterruption(strings);
              }
            }
            break;
          }
          if (_batchCancelled()) {
            document.status = _BatchDocumentStatus.stopped;
            document.output = '';
            document.needsReview = false;
            _showBatchInterruption(strings);
            break;
          }
          document.output = result;
          document._generatedOutput = result;
          document.status = _BatchDocumentStatus.completed;
          document.needsReview = true;
          index++;
        } on PlatformException catch (error) {
          document.output = '';
          document.needsReview = false;
          if (_modelSession.registry.releaseFailed) {
            _modelSession.revokeRuntimeTranslationUse();
            _showBatchNotice(strings.modelReleaseFailed);
            document.status = _BatchDocumentStatus.failed;
          } else if (!_batchStopRequested && !_batchCancelled()) {
            _showBatchNotice(_translationFailureNotice(strings, error.code));
            document.status = _BatchDocumentStatus.failed;
          } else {
            document.status = _BatchDocumentStatus.stopped;
            _showBatchInterruption(strings);
          }
          break;
        } on LocalTranslationException {
          document.output = '';
          document.needsReview = false;
          if (!_batchStopRequested && !_batchCancelled()) {
            _showBatchNotice(strings.translateOnDeviceUnavailable);
            document.status = _BatchDocumentStatus.failed;
          } else {
            document.status = _BatchDocumentStatus.stopped;
            _showBatchInterruption(strings);
          }
          break;
        } catch (_) {
          document.output = '';
          document.needsReview = false;
          if (!_batchStopRequested && !_batchCancelled()) {
            _showBatchNotice(strings.translateOnDeviceFailed);
            document.status = _BatchDocumentStatus.failed;
          } else {
            document.status = _BatchDocumentStatus.stopped;
            _showBatchInterruption(strings);
          }
          break;
        } finally {
          _batchOperation = null;
          try {
            _completeResourceJob(handle);
          } on ResourceException {
            // The handle came from this controller for this admitted job.
          }
        }
      }
      if (index >= _batchDocuments.length) _batchPausedIndex = null;
    } finally {
      inputs.removeListener(onInputsChanged);
      _batchOperation = null;
      _running = false;
      _batchStopRequested = false;
      if (mounted) {
        setState(() {});
      } else {
        _disposeBatchDocuments();
      }
    }
  }

  void _batchOutputChanged(_BatchDocument document) {
    if (!_batchDocuments.contains(document) ||
        document.status != _BatchDocumentStatus.completed ||
        document.needsReview) {
      return;
    }
    setState(() => document.needsReview = true);
  }

  void _markBatchReviewed(int index) {
    if (index < 0 || index >= _batchDocuments.length) return;
    final document = _batchDocuments[index];
    if (document.status != _BatchDocumentStatus.completed ||
        !document.needsReview) {
      return;
    }
    setState(() => document.needsReview = false);
  }

  Future<void> _exportBatchDocument(int index) async {
    if (index < 0 || index >= _batchDocuments.length) return;
    final document = _batchDocuments[index];
    if (document.status != _BatchDocumentStatus.completed) return;
    final strings = AppLocalizations.of(context)!;
    if (document.output.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(strings.emptyTranslationExportNotice)),
      );
      return;
    }
    await _exportToFile(
      snapshot: () {
        if (index >= _batchDocuments.length ||
            !identical(_batchDocuments[index], document) ||
            document.status != _BatchDocumentStatus.completed) {
          return null;
        }
        return (content: document.output, needsReview: document.needsReview);
      },
      suggestedName: 'translation-${index + 1}.txt',
      successNoticeFor: (_) => strings.exportedBatchDocumentNotice,
      emptyNotice: strings.emptyTranslationExportNotice,
      failureNotice: strings.exportFailureNotice,
    );
  }

  Widget _batchSection(BuildContext context) {
    final strings = AppLocalizations.of(context)!;
    final firstLanguage = _translations.isEmpty
        ? null
        : _translations.first.language;
    final listenable = Listenable.merge([
      _modelSession,
      _sourceLanguage,
      _glossaryTerms,
      ?firstLanguage,
    ]);
    return ListenableBuilder(
      listenable: listenable,
      builder: (context, _) {
        final routeAvailable =
            _translations.isNotEmpty &&
            _batchTranslationRequest(
                  sourceLanguage: _sourceLanguage.text,
                  targetLanguage: _translations.first.languageText,
                ) !=
                null;
        final identity = _batchIdentity;
        final identityChanged =
            identity != null && !_batchIdentityMatches(identity);
        if (_batchDocuments.isEmpty && !routeAvailable) {
          return const SizedBox.shrink();
        }
        final completed = _batchDocuments
            .where(
              (document) => document.status == _BatchDocumentStatus.completed,
            )
            .length;
        final Widget control;
        if (_running) {
          control = OutlinedButton.icon(
            key: const ValueKey('stop-batch'),
            onPressed: _stopBatch,
            icon: const Icon(Icons.stop),
            label: Text(strings.stopBatch),
          );
        } else if (_batchPausedIndex != null) {
          control = OutlinedButton.icon(
            key: const ValueKey('resume-batch'),
            onPressed:
                _modelActionsDisabled ||
                    _cardTranslationActive ||
                    !routeAvailable ||
                    identityChanged
                ? null
                : _resumeBatch,
            icon: const Icon(Icons.play_arrow_outlined),
            label: Text(strings.resumeBatch),
          );
        } else if (_batchDocuments.any(
          (document) => document.status != _BatchDocumentStatus.completed,
        )) {
          control = OutlinedButton.icon(
            key: const ValueKey('start-batch'),
            onPressed:
                _modelActionsDisabled ||
                    _cardTranslationActive ||
                    !routeAvailable ||
                    identityChanged
                ? null
                : _startBatch,
            icon: const Icon(Icons.play_arrow_outlined),
            label: Text(strings.startBatch),
          );
        } else {
          control = const SizedBox.shrink();
        }
        final String? blockedNotice = identityChanged
            ? strings.batchIdentityChangedNotice
            : !routeAvailable
            ? strings.translateOnDeviceUnavailable
            : null;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              strings.batchTitle,
              style: Theme.of(context).textTheme.titleLarge,
            ),
            const SizedBox(height: 4),
            Text(strings.batchNotice),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                OutlinedButton.icon(
                  key: const ValueKey('add-batch-document'),
                  onPressed:
                      _running ||
                          _modelActionsDisabled ||
                          _cardTranslationActive ||
                          !routeAvailable ||
                          identityChanged
                      ? null
                      : _addBatchDocument,
                  icon: const Icon(Icons.library_add_outlined),
                  label: Text(strings.addBatchDocument),
                ),
                TextButton(
                  key: const ValueKey('clear-batch'),
                  onPressed: _running || _batchDocuments.isEmpty
                      ? null
                      : _clearBatch,
                  child: Text(strings.clearBatch),
                ),
              ],
            ),
            if (_batchNotice.message != null)
              _NoticeBanner(
                message: _batchNotice.message!,
                textKey: const ValueKey('batch-notice'),
              ),
            if (blockedNotice != null)
              Text(blockedNotice, key: const ValueKey('batch-route-status')),
            if (_batchDocuments.isNotEmpty) ...[
              const SizedBox(height: 8),
              Text(
                strings.batchProgress(completed, _batchDocuments.length),
                key: const ValueKey('batch-progress'),
              ),
              const SizedBox(height: 8),
              control,
            ],
            for (var i = 0; i < _batchDocuments.length; i++)
              _batchDocumentCard(context, i),
          ],
        );
      },
    );
  }

  Widget _batchDocumentCard(BuildContext context, int index) {
    final strings = AppLocalizations.of(context)!;
    final document = _batchDocuments[index];
    final status = switch (document.status) {
      _BatchDocumentStatus.waiting => strings.batchStatusWaiting,
      _BatchDocumentStatus.translating => strings.batchStatusTranslating,
      _BatchDocumentStatus.completed => strings.batchStatusCompleted,
      _BatchDocumentStatus.stopped => strings.batchStatusStopped,
      _BatchDocumentStatus.failed => strings.batchStatusFailed,
    };
    final canExport =
        !kIsWeb &&
        (defaultTargetPlatform == TargetPlatform.macOS ||
            defaultTargetPlatform == TargetPlatform.windows);
    return Card(
      key: ValueKey('batch-document-$index'),
      margin: const EdgeInsets.only(top: 8),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              strings.batchDocumentNumber(index + 1),
              style: Theme.of(context).textTheme.titleMedium,
            ),
            Text(status, key: ValueKey('batch-status-$index')),
            ExpansionTile(
              key: ValueKey('batch-source-toggle-$index'),
              tilePadding: EdgeInsets.zero,
              title: Text(strings.sourceText),
              children: [
                ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 240),
                  child: SingleChildScrollView(
                    child: SelectableText(
                      document.sourceText,
                      key: ValueKey('batch-source-$index'),
                    ),
                  ),
                ),
              ],
            ),
            if (document.status == _BatchDocumentStatus.completed) ...[
              if (document.needsReview)
                Wrap(
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      strings.batchOutputNeedsReview,
                      key: ValueKey('batch-review-$index'),
                    ),
                    TextButton(
                      key: ValueKey('batch-mark-reviewed-$index'),
                      onPressed: () => _markBatchReviewed(index),
                      child: Text(strings.markReviewed),
                    ),
                  ],
                ),
              const SizedBox(height: 8),
              Semantics(
                identifier: 'batch-output-$index',
                child: TextField(
                  key: ValueKey('batch-output-$index'),
                  controller: document.outputController,
                  onChanged: (_) => _batchOutputChanged(document),
                  readOnly: !appResumed,
                  autofillHints: null,
                  enableIMEPersonalizedLearning: _allowImePersonalizedLearning,
                  textDirection: firstStrongDirection(document.output),
                  minLines: 2,
                  maxLines: 8,
                  decoration: InputDecoration(
                    labelText: strings.translationNumber(index + 1),
                    alignLabelWithHint: true,
                    border: const OutlineInputBorder(),
                  ),
                ),
              ),
              if (canExport) ...[
                const SizedBox(height: 8),
                Align(
                  alignment: Alignment.centerLeft,
                  child: OutlinedButton.icon(
                    key: ValueKey('batch-export-$index'),
                    onPressed: () => _exportBatchDocument(index),
                    icon: const Icon(Icons.file_download_outlined),
                    label: Text(strings.exportTranslationNumber(index + 1)),
                  ),
                ),
              ],
            ],
          ],
        ),
      ),
    );
  }
}
