part of '../main.dart';

mixin _WorkspaceLifecycle on State<TextWorkspacePage>
    implements
        WidgetsBindingObserver,
        _FindReplaceInteractions,
        _BackupInteractions,
        _DraftPersistence,
        _WorkspaceTransfer,
        _WorkspaceLayout,
        _WorkspaceView {
  LifecycleResourceBridge get _lifecycleResourceBridge;
  set _appResumed(bool value);

  // Window close and app quit ask before unsaved edits are dropped.
  late final AppLifecycleListener _exitListener;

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
    initFindReplace();
    WidgetsBinding.instance.addObserver(this);
    _exitListener = AppLifecycleListener(onExitRequested: _onExitRequested);
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    if (lifecycle != null) {
      _appResumed = lifecycle == AppLifecycleState.resumed;
    }
    initBackup();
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

  /// Window close or app quit on desktop: answer from the live workspace.
  Future<AppExitResponse> _onExitRequested() async {
    final leave = await _confirmDiscardWorkspace();
    return leave ? AppExitResponse.exit : AppExitResponse.cancel;
  }

  @override
  void dispose() {
    _exitListener.dispose();
    WidgetsBinding.instance.removeObserver(this);
    _sourceImportNotice.dispose();
    disposeDraft();
    disposeBackup();
    _sourceLanguage.dispose();
    _sourceText.dispose();
    _sourceGeneration.dispose();
    _glossaryTerms.dispose();
    _translationJob?.cancel();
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
          inputEnabled: () => _appResumed,
          sourceGeneration: _sourceGeneration,
        ),
      );
      _workspaceMutationCount++;
    });
  }
}
