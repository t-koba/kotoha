part of '../main.dart';

mixin _DraftPersistence on State<TextWorkspacePage> {
  DraftController get _sourceText;
  DraftController get _sourceLanguage;
  List<_TranslationFields> get _translations;
  set _translations(List<_TranslationFields> value);
  List<GlossaryTerm> get _glossary;
  set _glossary(List<GlossaryTerm> value);
  Object? get _selectedFindTarget;
  set _selectedFindTarget(Object? value);
  set _lastRemoval(_RemovedTranslation? value);
  bool get _hasEditedBatchOutput;
  _TranslationFields _newTranslation([ManualTranslationDraft? draft]);
  void _replaceSourceDocument(String text);
  // Restore feedback lives in the workspace panel: one holder owns the
  // message, timer and generation.
  final _restoreNotice = _TimedNotice();
  // The revision belongs to the same store for the lifetime of this page.
  WorkspaceDraftStore? _draftStore;
  String? _draftRevision;
  bool _draftLoading = true;
  bool _draftSaving = false;
  bool _draftRestoreFailed = false;
  bool _draftFormatUnsupported = false;
  // The last draft known to be in the encrypted store: applied at startup or
  // written by a successful save. Compared by value, so an edit that is
  // reverted is not reported as unsaved. Null means nothing persisted yet.
  TextWorkspaceDraft? _persistedDraft;
  // Single-flight exit confirmation shared by back and window close.
  Future<bool>? _discardPrompt;
  // Draft-save feedback: one holder; calls use its current generation.
  final _draftNotice = _TimedNotice();
  // Monotonic record of user edits while a restore is in flight. A field
  // can be typed into and reverted, so the draft alone cannot tell an
  // editor raced the picker/read from one that never changed.
  int _workspaceMutationCount = 0;
  // Increment only for whole-source replacements: structured panels use this
  // to discard pending edits when another document has identical bytes.
  int _documentRevision = 0;

  void disposeDraft() {
    _restoreNotice.dispose();
    _draftNotice.dispose();
  }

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

  void _showDraftNotice(String message) => _draftNotice.show(
    message,
    _draftNotice.generation,
    isMounted: () => mounted,
    markDirty: (update) => setState(update),
  );

  void _applyWorkspaceDraft(TextWorkspaceDraft draft) {
    setState(() {
      _sourceLanguage.replaceText(draft.sourceLanguage);
      _replaceSourceDocument(draft.sourceText);
      for (final old in _translations) {
        if (identical(_selectedFindTarget, old)) {
          _selectedFindTarget = null;
        }
        old.dispose();
      }
      _lastRemoval = null;
      _translations = draft.translations.map(_newTranslation).toList();
      _glossary = draft.glossary;
    });
  }

  /// Applies the exact snapshot known to be committed in the encrypted store.
  void _applySavedDraft(TextWorkspaceDraft draft) {
    _applyWorkspaceDraft(draft);
    _persistedDraft = draft;
  }

  /// Resolves a startup load that completed after the user began editing.
  /// The loaded snapshot and the live workspace remain distinct until the user
  /// explicitly chooses which one to keep.
  Future<void> _resolveStartupDraftConflict(DraftSnapshot committed) async {
    final strings = AppLocalizations.of(context)!;
    final guard = _beginGuardedRestore();
    try {
      final useSaved = await showDialog<bool>(
        context: context,
        barrierDismissible: false,
        builder: (context) => PopScope(
          canPop: false,
          child: AlertDialog(
            title: Text(strings.draftLoadConflictTitle),
            content: Text(strings.draftLoadConflictQuestion),
            actions: [
              TextButton(
                key: const ValueKey('draft-conflict-keep-current'),
                onPressed: () => Navigator.pop(context, false),
                child: Text(strings.draftLoadConflictKeepCurrent),
              ),
              TextButton(
                key: const ValueKey('draft-conflict-use-saved'),
                onPressed: () => Navigator.pop(context, true),
                child: Text(strings.draftLoadConflictUseSaved),
              ),
            ],
          ),
        ),
      );
      if (!mounted) return;
      if (_guardedRestoreChanged(guard)) {
        setState(() {
          _persistedDraft = committed.draft;
          _draftRevision = committed.revision;
          _draftLoading = false;
        });
        _showDraftNotice(strings.restoreWorkspaceChangedNotice);
        return;
      }
      if (useSaved == true) {
        _applySavedDraft(committed.draft);
        setState(() {
          _draftRevision = committed.revision;
          _draftLoading = false;
        });
        _showDraftNotice(strings.restoredDraftNotice);
      } else {
        setState(() {
          _persistedDraft = committed.draft;
          _draftRevision = committed.revision;
          _draftLoading = false;
        });
        _showDraftNotice(strings.draftLoadConflictKeptNotice);
      }
    } finally {
      _endGuardedRestore(guard);
    }
  }

  // Dialog edits aren't in the workspace snapshot until the user applies
  // them. Don't replace their backing document or stack a restore prompt.
  bool _editingDialog = false;

  Future<T?> _showWorkspaceEditor<T>(WidgetBuilder builder) async {
    if (_editingDialog) return null;
    _editingDialog = true;
    try {
      return await showDialog<T>(context: context, builder: builder);
    } finally {
      _editingDialog = false;
    }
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
    final watched = <DraftController>[
      _sourceLanguage,
      _sourceText,
      for (final fields in _translations)
        for (final controller in fields.materializedControllers) controller,
    ];
    final watchers = <({DraftController controller, VoidCallback listener})>[];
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
      _editingDialog ||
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

  /// Saves the workspace; true means the encrypted store holds it.
  Future<bool> _saveWorkspace() async {
    final store = _draftStore;
    if (store == null || _draftSaving || _draftLoading) return false;
    final draft = _workspaceDraft();
    setState(() => _draftSaving = true);
    try {
      final revision = await store.save(
        draft,
        expectedRevision: _draftRevision,
      );
      if (!mounted) return true;
      setState(() {
        _draftRevision = revision;
        _draftSaving = false;
        _persistedDraft = draft;
      });
      final strings = AppLocalizations.of(context)!;
      final current = !_workspaceHasUnsavedChanges;
      _showDraftNotice(
        current
            ? strings.savedWorkspaceNotice
            : strings.savedEarlierWorkspaceNotice,
      );
      return current;
    } catch (_) {
      if (!mounted) return false;
      setState(() => _draftSaving = false);
      _showDraftNotice(
        AppLocalizations.of(context)!.saveWorkspaceFailureNotice,
      );
      return false;
    }
  }

  /// True when leaving now would silently drop content: the workspace
  /// differs from what the encrypted store holds, or holds content that was
  /// never saved at all.
  bool get _workspaceHasUnsavedChanges {
    final persisted = _persistedDraft;
    if (persisted == null) return _workspaceHasWorkspaceContent();
    return !_sameWorkspaceDraft(_workspaceDraft(), persisted);
  }

  /// Asks before unsaved edits are lost; true means the caller may leave.
  Future<bool> _confirmDiscardWorkspace() {
    final hasWorkspaceChanges = _workspaceHasUnsavedChanges;
    final hasBatchEdits = _hasEditedBatchOutput;
    if (!hasWorkspaceChanges && !hasBatchEdits) return Future.value(true);
    return _discardPrompt ??= _showDiscardPrompt(
      hasWorkspaceChanges: hasWorkspaceChanges,
      hasBatchEdits: hasBatchEdits,
    ).whenComplete(() => _discardPrompt = null);
  }

  Future<bool> _showDiscardPrompt({
    required bool hasWorkspaceChanges,
    required bool hasBatchEdits,
  }) async {
    final strings = AppLocalizations.of(context)!;
    // Saving the ordinary draft never saves memory-only batch output.
    final canSave =
        hasWorkspaceChanges &&
        _draftStore != null &&
        !_draftSaving &&
        !_draftLoading;
    final question = hasBatchEdits
        ? hasWorkspaceChanges
              ? '${strings.unsavedWorkspaceQuestion}\n\n${strings.batchOutputExitQuestion}'
              : strings.batchOutputExitQuestion
        : strings.unsavedWorkspaceQuestion;
    final choice = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(strings.unsavedWorkspaceTitle),
        content: Text(question),
        actions: [
          TextButton(
            key: const ValueKey('unsaved-workspace-cancel'),
            onPressed: () => Navigator.pop(context),
            child: Text(strings.cancelImport),
          ),
          if (canSave)
            TextButton(
              key: ValueKey(
                hasBatchEdits
                    ? 'unsaved-workspace-save-and-discard-batch'
                    : 'unsaved-workspace-save',
              ),
              onPressed: () => Navigator.pop(context, 'save'),
              child: Text(
                hasBatchEdits
                    ? strings.saveWorkspaceDiscardBatchExit
                    : strings.saveAndExit,
              ),
            ),
          TextButton(
            key: ValueKey(
              hasBatchEdits
                  ? hasWorkspaceChanges
                        ? 'unsaved-workspace-discard-with-batch'
                        : 'batch-discard-exit'
                  : 'unsaved-workspace-discard',
            ),
            onPressed: () => Navigator.pop(context, 'discard'),
            child: Text(
              hasBatchEdits
                  ? hasWorkspaceChanges
                        ? strings.discardWorkspaceBatchExit
                        : strings.discardBatchAndExit
                  : strings.discardWorkspace,
            ),
          ),
        ],
      ),
    );
    if (choice == 'save') {
      // Leave only if the saved snapshot still matches the live workspace.
      return await _saveWorkspace();
    }
    return choice == 'discard';
  }

  /// Startup restore: load the committed draft and offer recovery for a
  /// pending revision. Fail-closed: on any error the workspace is left alone
  /// and staging is never discarded silently.
  Future<void> _startDraftRestore({
    TextWorkspaceDraft? startingDraft,
    int? startingMutationCount,
  }) async {
    final before = startingDraft ?? _workspaceDraft();
    final mutationsBefore = startingMutationCount ?? _workspaceMutationCount;
    DraftSnapshot? committed;
    DraftSnapshot? pending;
    String? pendingId;
    var pendingUnknown = false;
    var pendingEmpty = false;
    final WorkspaceDraftStore? store;
    try {
      store = widget.draftStore;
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
    } catch (error) {
      if (!mounted) return;
      // Never treat a failed load as an empty profile eligible for creation.
      setState(() {
        _draftStore = null;
        _draftLoading = false;
        _draftRestoreFailed = true;
        _draftFormatUnsupported = error is UnsupportedWorkspaceFormat;
      });
      return;
    }
    if (!mounted) return;
    bool changed() =>
        _workspaceMutationCount != mutationsBefore ||
        !_sameWorkspaceDraft(_workspaceDraft(), before);
    if (changed()) {
      final loaded = committed;
      if (loaded == null) {
        setState(() {
          _draftRevision = null;
          _draftLoading = false;
        });
      } else {
        await _resolveStartupDraftConflict(loaded);
      }
      return;
    }
    if (pendingId != null) {
      final committedSnapshot = committed;
      final pendingSnapshot = pending;
      final pendingEmptySnapshot = pendingEmpty;
      final pendingRevision = pendingId;
      setState(() => _draftRevision = committedSnapshot?.revision);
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
        if (committedSnapshot != null) {
          await _resolveStartupDraftConflict(committedSnapshot);
        } else {
          setState(() => _draftLoading = false);
          _showDraftNotice(
            AppLocalizations.of(context)!.draftRecoveryFailureNotice,
          );
        }
        return;
      }
      try {
        if (choice == 'resume') {
          await store.resumePending(
            pendingRevision: pendingRevision,
            expectedRevision: committedSnapshot?.revision,
          );
          final snapshot = await store.load();
          if (snapshot == null) throw const DraftConflict();
          final pendingAfterLoad = await store.pendingRevision();
          if (!mounted) return;
          if (changed()) {
            await _resolveStartupDraftConflict(snapshot);
            return;
          }
          if (pendingAfterLoad != null) {
            // A new save may have staged while recovery resumed. Recheck it
            // before applying a snapshot that may no longer be current.
            await _startDraftRestore(
              startingDraft: before,
              startingMutationCount: mutationsBefore,
            );
            return;
          }
          _applySavedDraft(snapshot.draft);
          setState(() {
            _draftRevision = snapshot.revision;
            _draftLoading = false;
          });
          _showDraftNotice(AppLocalizations.of(context)!.restoredDraftNotice);
        } else if (choice == 'discard') {
          await store.discardPending(
            pendingRevision: pendingRevision,
            expectedRevision: committedSnapshot?.revision,
          );
          if (!mounted) return;
          if (changed()) {
            if (committedSnapshot != null) {
              await _resolveStartupDraftConflict(committedSnapshot);
            } else {
              setState(() => _draftLoading = false);
              _showDraftNotice(
                AppLocalizations.of(context)!.draftRecoveryFailureNotice,
              );
            }
            return;
          }
          if (committedSnapshot != null) {
            _applySavedDraft(committedSnapshot.draft);
            setState(() {
              _draftRevision = committedSnapshot.revision;
              _draftLoading = false;
            });
            _showDraftNotice(AppLocalizations.of(context)!.restoredDraftNotice);
          } else {
            // Discarded empty staging with no committed draft; nothing to
            // apply. (Unreachable through the current dialog, which offers
            // Discard only alongside a committed draft.)
            setState(() {
              _draftRevision = null;
              _draftLoading = false;
            });
          }
        } else if (choice == 'preserve') {
          await store.preservePending(pendingRevision: pendingRevision);
          if (!mounted) return;
          if (changed()) {
            if (committedSnapshot != null) {
              await _resolveStartupDraftConflict(committedSnapshot);
            } else {
              setState(() => _draftLoading = false);
              _showDraftNotice(
                AppLocalizations.of(context)!.draftRecoveryFailureNotice,
              );
            }
            return;
          }
          if (committedSnapshot != null) {
            _applySavedDraft(committedSnapshot.draft);
            setState(() {
              _draftRevision = committedSnapshot.revision;
              _draftLoading = false;
            });
            _showDraftNotice(AppLocalizations.of(context)!.restoredDraftNotice);
          } else {
            setState(() {
              _draftRevision = null;
              _draftLoading = false;
            });
          }
        } else {
          // Dismissed: leave staging untouched for the next start, but
          // still restore any committed draft into the workspace.
          if (committedSnapshot != null) {
            _applySavedDraft(committedSnapshot.draft);
            setState(() {
              _draftRevision = committedSnapshot.revision;
              _draftLoading = false;
            });
          } else {
            setState(() {
              _draftRevision = null;
              _draftLoading = false;
            });
          }
        }
      } catch (_) {
        if (!mounted) return;
        setState(() {
          _draftRevision = committedSnapshot?.revision;
          _persistedDraft = committedSnapshot?.draft;
          _draftLoading = false;
        });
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

  TextWorkspaceDraft _workspaceDraft() => TextWorkspaceDraft(
    sourceLanguage: _sourceLanguage.text,
    sourceText: _sourceText.text,
    translations: [for (final fields in _translations) fields.draft],
    glossary: _glossary,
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
      _glossary.isNotEmpty ||
      _translations.any(
        (fields) =>
            fields.languageText.isNotEmpty || fields.bodyText.isNotEmpty,
      );
}
