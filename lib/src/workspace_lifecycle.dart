part of '../main.dart';

mixin _WorkspaceLifecycle on State<TextWorkspacePage>
    implements
        WidgetsBindingObserver,
        _FindReplaceInteractions,
        _BackupInteractions,
        _DraftPersistence,
        _WorkspaceTransfer,
        _WorkspaceLayout,
        _WorkspaceView,
        _WorkspaceBatch {
  LifecycleResourceBridge get _lifecycleResourceBridge;
  @override
  ResourceController get _resourceController;
  @override
  LocalTranslation get _localTranslation;

  Timer? _resourceIdleReleaseTimer;
  Future<void>? _nativeModelRelease;
  bool _nativeModelReleaseFailed = false;

  @override
  void _cancelResourceIdleRelease() {
    _resourceIdleReleaseTimer?.cancel();
    _resourceIdleReleaseTimer = null;
  }

  @override
  Future<void> _requestNativeModelRelease() {
    _cancelResourceIdleRelease();
    final current = _nativeModelRelease;
    if (current != null) return current;
    final release = _localTranslation.releaseResidentModel();
    _nativeModelRelease = release;
    unawaited(
      release.then<void>(
        (_) {
          if (identical(_nativeModelRelease, release)) {
            _nativeModelRelease = null;
          }
        },
        onError: (Object _, StackTrace _) {
          _nativeModelReleaseFailed = true;
        },
      ),
    );
    return release;
  }

  @override
  Future<void> _awaitNativeModelRelease() async {
    final pending = _nativeModelRelease;
    if (pending != null) await pending;
    if (_nativeModelReleaseFailed) {
      throw Exception('Native model release failed.');
    }
  }

  void _scheduleResourceIdleRelease() {
    _cancelResourceIdleRelease();
    if (!mounted ||
        _resourceController.state != ResourceState.active ||
        _resourceController.queuedJobs != 0 ||
        !_resourceController.holdsModelReference) {
      return;
    }
    final idleDuration = _resourceController.config.idleDuration;
    _resourceIdleReleaseTimer = Timer(idleDuration, () {
      _resourceIdleReleaseTimer = null;
      if (!mounted) return;
      try {
        if (_resourceController.observeIdle(idleDuration) ==
            ResourceDecision.release) {
          unawaited(_requestNativeModelRelease());
        }
      } on ResourceException {
        // A stale timer cannot authorize a release or a later reload.
      }
    });
  }

  @override
  void _completeResourceJob(ResourceJobHandle handle) {
    final decision = _resourceController.completeJob(handle);
    if (decision == ResourceDecision.release) {
      unawaited(_requestNativeModelRelease());
    } else {
      _scheduleResourceIdleRelease();
    }
  }

  // Window close and app quit ask before unsaved edits are dropped.
  late final AppLifecycleListener _exitListener;

  @override
  void initState() {
    super.initState();
    unawaited(_loadAudioTextFeatureEnabled());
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
    initFindReplace();
    WidgetsBinding.instance.addObserver(this);
    _exitListener = AppLifecycleListener(onExitRequested: _onExitRequested);
    _modelSession.addListener(_onModelSessionChanged);
    initBackup();
    _logAccessibilityState('init');
    final draftRestore = _startDraftRestore();
    setSharedTextDeliveryHandler(_onSharedTextAvailable);
    unawaited(_enableSharedTextAfterRestore(draftRestore));
  }

  void _onModelSessionChanged() {
    if (!mounted) return;
    if (!_modelSession.runtimeTranslationAllowed) {
      unawaited(_requestNativeModelRelease());
    }
    setState(() {});
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    setState(() {});
    _logAccessibilityState('lifecycle-${state.name}');
    _lifecycleResourceBridge.onLifecycleChange(state);
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden ||
        state == AppLifecycleState.detached) {
      unawaited(_requestNativeModelRelease());
    }
  }

  @override
  void didHaveMemoryPressure() {
    if (_resourceController.requestRetreat() == ResourceDecision.release) {
      unawaited(_requestNativeModelRelease());
    }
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
      'appResumed=$appResumed '
      'semanticsEnabled=${binding.platformDispatcher.semanticsEnabled}',
    );
  }

  /// Window close or app quit on desktop: answer from the live workspace.
  Future<AppExitResponse> _onExitRequested() async {
    final leave = await _confirmDiscardWorkspace();
    return leave ? AppExitResponse.exit : AppExitResponse.cancel;
  }

  @override
  void dispose() {
    setSharedTextDeliveryHandler(null);
    _exitListener.dispose();
    WidgetsBinding.instance.removeObserver(this);
    _modelSession.removeListener(_onModelSessionChanged);
    _sourceImportNotice.dispose();
    disposeDraft();
    disposeBackup();
    _sourceLanguage.dispose();
    _sourceText.dispose();
    _sourceGeneration.dispose();
    _glossaryTerms.dispose();
    _translationJob?.cancel();
    _disposeBatch();
    _cancelResourceIdleRelease();
    if (_resourceController.holdsModelReference ||
        _resourceController.queuedJobs != 0) {
      unawaited(_requestNativeModelRelease());
    }
    _modelSession.dispose();
    disposeFindReplace();
    _addTranslationFocusNode.dispose();
    _sourceTextFocusNode.dispose();
    _imePersonalizedLearningFocusNode.dispose();
    _workspaceFocusNode.dispose();
    for (final translation in _translations) {
      translation.dispose();
    }
    super.dispose();
  }

  @override
  void _addTranslation() {
    _workspaceMutationCount++;
    setState(() => _translations.add(_newTranslation()));
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _addTranslationFocusNode.requestFocus();
    });
  }

  @override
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

    _cancelTranslation(fields);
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
      _findTargetRemoved(removed);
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

  @override
  void _finishRemoval(_RemovedTranslation removal, {required bool undo}) {
    if (!mounted || !identical(_lastRemoval, removal)) return;
    setState(() {
      _lastRemoval = null;
      if (!undo) return;
      _translations.insert(
        removal.index,
        _TranslationFields.restore(
          removal,
          sourceGeneration: _sourceGeneration,
        ),
      );
      _workspaceMutationCount++;
    });
  }
}
