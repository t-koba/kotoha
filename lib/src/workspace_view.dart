part of '../main.dart';

typedef _TranslationDispatch = ({
  int generation,
  String sourceLanguage,
  String targetLanguage,
  String targetText,
});

mixin _WorkspaceView on State<TextWorkspacePage>
    implements
        _FindReplaceInteractions,
        _BackupInteractions,
        _DraftPersistence,
        _WorkspaceTransfer,
        _WorkspaceLayout {
  FocusNode get _imePersonalizedLearningFocusNode;
  @override
  bool get _allowImePersonalizedLearning;
  set _allowImePersonalizedLearning(bool value);
  void _onModelBusyChanged(bool busy);
  FocusScopeNode get _workspaceFocusNode;
  @override
  bool get _modelActionsDisabled;
  @override
  bool get _appResumed;
  @override
  ValueNotifier<int> get _sourceGeneration;
  @override
  _DraftController get _sourceText;
  @override
  _DraftController get _sourceLanguage;
  @override
  List<_TranslationFields> get _translations;
  @override
  List<GlossaryTerm> get _glossary;

  @override
  late final ModelSession _modelSession = widget.modelSession ?? ModelSession();

  late final LocalTranslation _localTranslation = LocalTranslation(
    promptingByModelId: widget.promptingByModelId,
  );

  final Map<_TranslationFields, AndroidEvidenceTranslationOperation>
  _translationJobs =
      <_TranslationFields, AndroidEvidenceTranslationOperation>{};
  final Map<_TranslationFields, _TranslationDispatch> _translationDispatches =
      <_TranslationFields, _TranslationDispatch>{};
  final Map<_TranslationFields, VoidCallback> _translationLanguageListeners =
      <_TranslationFields, VoidCallback>{};
  final Set<_TranslationFields> _cancelledTranslations = <_TranslationFields>{};
  bool _translationWatchersRegistered = false;

  // Caller-owned input snapshot generations for the in-memory workspace
  // source. Storage integration will own persistent segment snapshot ids
  // later; until then the workspace mints one random 64-hex id per source
  // generation (see [_inputSnapshotForDispatch]).
  final Random _snapshotRandom = Random.secure();
  int _snapshotMintedGeneration = -1;
  String? _currentInputSnapshot;

  /// The snapshot id for the current source generation. Identical text
  /// reached via an edit back (A-B-A) is a new snapshot with a new id;
  /// dispatches within one generation share the id across cards and
  /// target languages.
  String _inputSnapshotForDispatch() {
    final generation = _sourceGeneration.value;
    final existing = _currentInputSnapshot;
    if (existing != null && _snapshotMintedGeneration == generation) {
      return existing;
    }
    final minted = List<String>.generate(
      32,
      (_) => _snapshotRandom.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ).join();
    _currentInputSnapshot = minted;
    _snapshotMintedGeneration = generation;
    return minted;
  }

  bool _csvTableOpen = false;
  bool _xmlValuesOpen = false;

  void _toggleCsvTable() {
    setState(() => _csvTableOpen = !_csvTableOpen);
  }

  void _toggleXmlValues() {
    setState(() => _xmlValuesOpen = !_xmlValuesOpen);
  }

  /// Whether the on-device translate action for card [index] may start:
  /// an accepted authorization with live runtime-use consent, no card
  /// already translating, no model action in flight, and source text plus
  /// both languages present. The Android consumer itself still decides
  /// admission and prompting support at dispatch.
  @override
  bool _localTranslationAvailable(int index) {
    final session = _modelSession;
    final authorization = session.authorization;
    return authorization != null &&
        session.registry.activeId == authorization.manifestDigest &&
        _localTranslation.supportsModel(authorization.modelId) &&
        session.runtimeTranslationAllowed &&
        _appResumed &&
        !_translationJobs.containsKey(_translations[index]) &&
        !_modelActionsDisabled &&
        _sourceText.text.trim().isNotEmpty &&
        _sourceLanguage.text.trim().isNotEmpty &&
        _translations[index].languageText.trim().isNotEmpty;
  }

  /// Translates the workspace source into card [index] on device. The
  /// result lands in the card's editable field and stays memory-only
  /// until the user copies, exports or saves it like any manual text.
  @override
  Future<void> _translateOnDevice(int index) async {
    final fields = _translations[index];
    final authorization = _modelSession.authorization;
    if (authorization == null || _translationJobs.containsKey(fields)) {
      return;
    }
    _ensureTranslationWatchers();
    final strings = AppLocalizations.of(context)!;
    final sourceLanguage = _sourceLanguage.text;
    final targetLanguage = fields.languageText;
    final dispatch = (
      generation: _sourceGeneration.value,
      sourceLanguage: sourceLanguage,
      targetLanguage: targetLanguage,
      targetText: fields.text.text,
    );
    final input = TranslationBatchInput(
      translationChunkParts(_sourceText.text),
    );
    final snapshotId = _inputSnapshotForDispatch();
    _translationDispatches[fields] = dispatch;
    fields.language.addListener(_cancelStaleTranslations);
    _translationLanguageListeners[fields] = _cancelStaleTranslations;
    setState(() {});
    try {
      final request = PlanRequest(
        inputType: 'text',
        outputType: 'translations',
        sourceLanguage: sourceLanguage,
        targetLanguage: targetLanguage,
        storageBudgetBytes: authorization.capabilities.resources.storageBytes,
        hostBudgetBytes: resourceHostMemoryBudgetBytes,
        acceleratorBudgetBytes: resourceAcceleratorMemoryBudgetBytes,
      );
      final glossaryTerms = directionalPromptTerms(
        _glossary,
        sourceLanguage: sourceLanguage,
        targetLanguage: targetLanguage,
      );
      Future<String> retryChunk(TranslationChunk part) async {
        if (_cancelledTranslations.contains(fields)) return '';
        final job = _localTranslation.translate(
          consents: _modelSession.consents,
          registry: _modelSession.registry,
          authorization: authorization,
          request: request,
          now: DateTime.now().toUtc(),
          sourceText: part.text,
          inputSnapshot: snapshotId,
          glossary: glossaryTerms,
        );
        _translationJobs[fields] = job;
        try {
          return '${await job.result}${part.separatorAfter}';
        } on PlatformException catch (error) {
          if (error.code != 'output_truncated') rethrow;
          final halves = halvedChunk(part);
          if (halves == null) rethrow;
          if (_cancelledTranslations.contains(fields)) return '';
          final first = await retryChunk(halves[0]);
          if (_cancelledTranslations.contains(fields)) return '';
          final second = await retryChunk(halves[1]);
          return '$first$second';
        }
      }

      final buffer = StringBuffer();
      while (input.hasNext) {
        if (_cancelledTranslations.contains(fields)) return;
        final batchJob = _localTranslation.translateBatch(
          consents: _modelSession.consents,
          registry: _modelSession.registry,
          authorization: authorization,
          request: request,
          now: DateTime.now().toUtc(),
          input: input,
          inputSnapshot: snapshotId,
          glossary: glossaryTerms,
        );
        _translationJobs[fields] = batchJob;
        final outputs = await batchJob.result;
        final parts = batchJob.chunks;
        if (outputs.length != parts.length) {
          throw StateError('Missing native translation output');
        }
        if (_cancelledTranslations.contains(fields)) return;

        for (var i = 0; i < parts.length; i++) {
          if (_cancelledTranslations.contains(fields)) return;
          final part = parts[i];
          final output = outputs[i];
          if (output != null) {
            buffer.write(output);
            buffer.write(part.separatorAfter);
            continue;
          }
          final halves = halvedChunk(part);
          if (halves == null) {
            throw PlatformException(
              code: 'output_truncated',
              message: 'The translation output was truncated.',
            );
          }
          buffer.write(await retryChunk(halves[0]));
          if (_cancelledTranslations.contains(fields)) return;
          buffer.write(await retryChunk(halves[1]));
        }
      }
      if (mounted &&
          !_cancelledTranslations.contains(fields) &&
          _dispatchIsCurrent(fields, dispatch)) {
        fields.text.replaceText(buffer.toString());
      }
    } on PlatformException catch (error) {
      if (mounted && !_cancelledTranslations.contains(fields)) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              error.code == 'output_truncated' ||
                      error.code == 'request_too_large'
                  ? strings.translateOnDeviceTooLong
                  : strings.translateOnDeviceFailed,
            ),
          ),
        );
      }
    } on LocalTranslationException {
      if (mounted && !_cancelledTranslations.contains(fields)) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(strings.translateOnDeviceUnavailable)),
        );
      }
    } catch (_) {
      if (mounted && !_cancelledTranslations.contains(fields)) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(strings.translateOnDeviceFailed)),
        );
      }
    } finally {
      _translationJobs.remove(fields);
      _translationDispatches.remove(fields);
      final listener = _translationLanguageListeners.remove(fields);
      if (listener != null) {
        fields.language.removeListener(listener);
      }
      _cancelledTranslations.remove(fields);
      if (mounted) setState(() {});
    }
  }

  bool _dispatchIsCurrent(
    _TranslationFields fields,
    _TranslationDispatch dispatch,
  ) {
    return dispatch.generation == _sourceGeneration.value &&
        dispatch.sourceLanguage == _sourceLanguage.text &&
        dispatch.targetLanguage == fields.languageText &&
        dispatch.targetText == fields.text.text;
  }

  void _ensureTranslationWatchers() {
    if (_translationWatchersRegistered) return;
    _translationWatchersRegistered = true;
    _sourceGeneration.addListener(_cancelStaleTranslations);
    _modelSession.addListener(_cancelTranslationsWithoutConsent);
  }

  void _cancelStaleTranslations() {
    for (final fields in _translationJobs.keys.toList()) {
      final dispatch = _translationDispatches[fields];
      if (dispatch == null ||
          dispatch.generation != _sourceGeneration.value ||
          dispatch.targetLanguage != fields.languageText) {
        _cancelTranslation(fields);
      }
    }
  }

  void _cancelTranslationsWithoutConsent() {
    if (!_modelSession.runtimeTranslationAllowed) {
      _cancelAllTranslations();
    }
  }

  @override
  bool _isTranslating(_TranslationFields fields) =>
      _translationJobs.containsKey(fields);

  @override
  void _cancelTranslation(_TranslationFields fields) {
    final job = _translationJobs[fields];
    if (job == null) return;
    _cancelledTranslations.add(fields);
    unawaited(job.cancel());
  }

  void _cancelAllTranslations() {
    for (final fields in _translationJobs.keys.toList()) {
      _cancelTranslation(fields);
    }
  }

  /// Back on the workspace route. The workspace is the app's only page, so a
  /// confirmed pop exits the app.
  Future<void> _onPopInvoked(bool didPop, Object? result) async {
    if (didPop) return;
    if (!await _confirmDiscardWorkspace()) return;
    if (!mounted) return;
    await SystemNavigator.pop();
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
                    // viewport excludes them from the lazy scroll cache, and
                    // keep the page-lifetime model session and JSON edits
                    // alive when the source section scrolls out of the cache.
                    final header = Column(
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
                        _TemporaryDraftNotice(canSave: _draftStore != null),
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
                            defaultTargetPlatform == TargetPlatform.android)
                          _ModelManagementPanel(
                            trustedModelManifestKeysJson:
                                widget.trustedModelManifestKeysJson,
                            disabled: _modelActionsDisabled,
                            onBusyChanged: _onModelBusyChanged,
                            session: _modelSession,
                          ),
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
                        Wrap(
                          spacing: 8,
                          children: [
                            OutlinedButton.icon(
                              key: const ValueKey('structured-csv-toggle'),
                              onPressed: _toggleCsvTable,
                              icon: const Icon(Icons.table_chart_outlined),
                              label: Text(strings.structuredCsvOpen),
                            ),
                            OutlinedButton.icon(
                              key: const ValueKey('structured-xml-toggle'),
                              onPressed: _toggleXmlValues,
                              icon: const Icon(Icons.code),
                              label: Text(strings.structuredXmlOpen),
                            ),
                          ],
                        ),
                        if (_csvTableOpen)
                          StructuredCsvPanel(
                            controller: _sourceText,
                            sourceRevision: _documentRevision,
                            enableIMEPersonalizedLearning:
                                _allowImePersonalizedLearning,
                            initiallyExpanded: true,
                          ),
                        if (_xmlValuesOpen)
                          StructuredXmlPanel(
                            controller: _sourceText,
                            sourceRevision: _documentRevision,
                            enableIMEPersonalizedLearning:
                                _allowImePersonalizedLearning,
                            initiallyExpanded: true,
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
                        _GlossaryPanel(
                          terms: _glossary,
                          enabled: _appResumed,
                          onAdd: _addGlossaryTerm,
                          onEdit: _editGlossaryTerm,
                          onDelete: _deleteGlossaryTerm,
                          onPasteTerms: _pasteGlossaryTerms,
                          onCopyTerms: _copyGlossaryTerms,
                        ),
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
                              final strings = AppLocalizations.of(context)!;
                              final restoreFailed = _draftRestoreFailed;
                              return Padding(
                                padding: const EdgeInsets.only(top: 8),
                                child: Text(
                                  restoreFailed
                                      ? strings.draftRestoreFailureNotice
                                      : strings.draftSaveUnavailableNotice,
                                  key: ValueKey(
                                    restoreFailed
                                        ? 'draft-restore-failure'
                                        : 'draft-save-unavailable',
                                  ),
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
                    return _WorkspaceSetupKeepAlive(child: header);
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
      PopScope(
        // The workspace is the app's only route, so a pop leaves the app.
        // canPop stays false: unsaved state is judged when the exit happens,
        // not from a build-time flag that typing does not refresh.
        canPop: false,
        onPopInvokedWithResult: _onPopInvoked,
        child: CallbackShortcuts(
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
      ),
      strings,
    );
  }
}
