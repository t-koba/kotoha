part of '../main.dart';

mixin _WorkspaceTransfer on State<TextWorkspacePage>
    implements _DraftPersistence {
  set _sourcePdfLayout(PdfDocumentLayout? value);

  bool get _modelActionsDisabled;
  set _importing(bool value);
  _TimedNotice get _sourceImportNotice;

  // All import and restore exits release the shared busy state here so a
  // share deferred during the operation is reconsidered after it ends.
  void _finishImporting({bool audioTextImporting = false}) {
    if (mounted) {
      setState(() {
        _importing = false;
        _audioTextImporting = audioTextImporting;
      });
    } else {
      _importing = false;
      _audioTextImporting = audioTextImporting;
    }
    _drainPendingSharedText();
  }

  void _drainPendingSharedText() {
    // The deferred slot holds a captured share; the flag tracks a later native
    // notification that may still have another payload to consume.
    if ((_sharedTextDeliveryPending || _deferredSharedText != null) &&
        mounted &&
        !_receivingSharedText &&
        !_modelActionsDisabled) {
      unawaited(_consumeSharedText());
    }
  }

  int _audioTextRequestSequence = 0;
  String? _activeAudioTextRequestId;
  String? _cancelledAudioTextRequestId;
  bool _audioTextImporting = false;
  bool _audioTextFeatureEnabled = false;
  bool _receivingSharedText = false;
  bool _sharedTextDeliveryPending = false;
  bool _sharedTextReady = false;
  String? _deferredSharedText;

  Future<void> _onSharedTextAvailable() {
    _sharedTextDeliveryPending = true;
    return _consumeSharedText();
  }

  Future<void> _loadAudioTextFeatureEnabled() async {
    final enabled = await isAudioTextEnabled();
    if (mounted) setState(() => _audioTextFeatureEnabled = enabled);
  }

  /// Picks and decodes one source document through the shared import path.
  /// Returns null when the picker or PDF review is cancelled.
  Future<String?> _pickSourceDocumentText({
    bool imageText = false,
    bool audioText = false,
    bool audioSubtitles = false,
    String? audioRequestId,
    String? pdfOcrSourceLanguage,
    void Function()? onPdfOcrStarted,
    void Function(PdfDocumentLayout)? onPdfLayout,
  }) async {
    if (imageText) {
      final text = await recognizeImageText(
        sourceLanguage: _sourceLanguage.text,
      );
      if (!mounted) return null;
      return text;
    }
    if (audioText) {
      final requestId = audioRequestId;
      if (requestId == null) return null;
      final text = audioSubtitles
          ? await recognizeAudioSubtitles(
              sourceLanguage: _sourceLanguage.text,
              requestId: requestId,
            )
          : await recognizeAudioText(
              sourceLanguage: _sourceLanguage.text,
              requestId: requestId,
            );
      if (!mounted || _cancelledAudioTextRequestId == requestId) return null;
      return text;
    }
    final file = await pickTextDocument(extensions: sourceImportExtensions);
    if (!mounted || file == null) return null;
    // The OS filter is advisory. Reject unsupported names before reading.
    final name = file.name.toLowerCase();
    if (!hasDocumentExtension(name, sourceImportExtensions)) {
      throw const UnsupportedTextDocument();
    }
    // Desktop reads in place; mobile returns only in-memory bytes.
    final bytes = await file.readAsBytes();
    if (!mounted) return null;
    if (name.endsWith('.pdf')) {
      var layout = await decodePdfDocumentLayout(bytes);
      if (!mounted) return null;
      final pdfPageOcrAvailable =
          !kIsWeb &&
          (defaultTargetPlatform == TargetPlatform.iOS ||
              defaultTargetPlatform == TargetPlatform.macOS);
      if (layout.needsOrderReview ||
          (pdfPageOcrAvailable && layout.pages.any((page) => page.needsOcr))) {
        final reviewed = await showDialog<PdfDocumentLayout>(
          context: context,
          builder: (context) => PdfReadingOrderDialog(
            layout: layout,
            recognizePage: pdfPageOcrAvailable
                ? (page) async {
                    onPdfOcrStarted?.call();
                    return recognizePdfPageText(
                      bytes: bytes,
                      page: page,
                      sourceLanguage:
                          pdfOcrSourceLanguage ?? _sourceLanguage.text,
                    );
                  }
                : null,
          ),
        );
        if (!mounted || reviewed == null) return null;
        layout = reviewed;
      }
      onPdfLayout?.call(layout);
      return layout.text;
    }
    final text = await decodeSourceDocument(name, bytes);
    if (!mounted) return null;
    return text;
  }

  Future<void> _importSource() => _importSourceDocument(imageText: false);

  Future<void> _importImageText() => _importSourceDocument(imageText: true);

  Future<void> _importAudioText() => _importSourceDocument(audioText: true);

  Future<void> _importAudioSubtitles() =>
      _importSourceDocument(audioText: true, audioSubtitles: true);

  Future<void> _cancelAudioTextImport() async {
    final requestId = _activeAudioTextRequestId;
    if (requestId == null) return;
    _cancelledAudioTextRequestId = requestId;
    await cancelAudioTextRecognition(requestId: requestId);
  }

  Future<void> _importSourceDocument({
    bool imageText = false,
    bool audioText = false,
    bool audioSubtitles = false,
    String? sharedText,
  }) async {
    if (_modelActionsDisabled) {
      return;
    }
    _clearSourceImportNotice();
    final audioRequestId = audioText
        ? 'audio-${++_audioTextRequestSequence}'
        : null;
    if (audioRequestId != null) _activeAudioTextRequestId = audioRequestId;
    setState(() {
      _importing = true;
      _audioTextImporting = audioText;
    });
    // Watch text edits, not selection/focus changes caused by the OS dialog.
    final snapshot = _sourceText.text;
    final sourceLanguageSnapshot = _sourceLanguage.text;
    var sourceChanged = false;
    var sourceLanguageChanged = false;
    var pdfOcrUsed = false;
    void watchSource() {
      if (_sourceText.text != snapshot) sourceChanged = true;
    }

    void watchSourceLanguage() {
      if (_sourceLanguage.text != sourceLanguageSnapshot) {
        sourceLanguageChanged = true;
      }
    }

    bool importChanged() =>
        sourceChanged ||
        _sourceText.text != snapshot ||
        ((imageText || audioText || pdfOcrUsed) &&
            (sourceLanguageChanged ||
                _sourceLanguage.text != sourceLanguageSnapshot));

    void showChangedNotice() {
      final strings = AppLocalizations.of(context)!;
      _showSourceImportNotice(
        imageText
            ? strings.imageTextChangedNotice
            : audioText
            ? strings.audioTextChangedNotice
            : strings.importSourceChangedNotice,
      );
    }

    _sourceText.addListener(watchSource);
    _sourceLanguage.addListener(watchSourceLanguage);
    PdfDocumentLayout? importedPdfLayout;
    try {
      final text =
          sharedText ??
          await _pickSourceDocumentText(
            imageText: imageText,
            audioText: audioText,
            audioSubtitles: audioSubtitles,
            audioRequestId: audioRequestId,
            pdfOcrSourceLanguage: sourceLanguageSnapshot,
            onPdfOcrStarted: () => pdfOcrUsed = true,
            onPdfLayout: (layout) => importedPdfLayout = layout,
          );
      if (!mounted || text == null) return;
      if (importChanged()) {
        showChangedNotice();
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
      if (importChanged()) {
        showChangedNotice();
        return;
      }
      setState(() {
        _replaceSourceDocument(text);
        _sourcePdfLayout = importedPdfLayout;
      });
    } on ImageRecognitionLanguageUnavailable {
      if (mounted) {
        _showSourceImportNotice(
          AppLocalizations.of(context)!.imageTextLanguageUnavailableNotice,
        );
      }
    } on ImageTextNotRecognized {
      if (mounted) {
        _showSourceImportNotice(
          AppLocalizations.of(context)!.imageTextNoTextNotice,
        );
      }
    } on ImageRecognitionFileTooLarge {
      if (mounted) {
        _showSourceImportNotice(
          AppLocalizations.of(context)!.imageTextTooLargeNotice,
        );
      }
    } on ImageRecognitionFailed {
      if (mounted) {
        _showSourceImportNotice(
          AppLocalizations.of(context)!.imageTextFailureNotice,
        );
      }
    } on AudioSubtitleTimingUnavailable {
      if (mounted) {
        _showSourceImportNotice(
          AppLocalizations.of(context)!.audioSubtitleTimingUnavailableNotice,
        );
      }
    } on AudioRecognitionLanguageUnavailable {
      if (mounted) {
        _showSourceImportNotice(
          AppLocalizations.of(context)!.audioTextLanguageUnavailableNotice,
        );
      }
    } on AudioRecognitionUnavailable {
      if (mounted) {
        _showSourceImportNotice(
          AppLocalizations.of(context)!.audioTextUnavailableNotice,
        );
      }
    } on AudioSpeechPermissionDenied {
      if (mounted) {
        _showSourceImportNotice(
          AppLocalizations.of(context)!.audioTextPermissionNotice,
        );
      }
    } on AudioTextNotRecognized {
      if (mounted) {
        _showSourceImportNotice(
          AppLocalizations.of(context)!.audioTextNoSpeechNotice,
        );
      }
    } on AudioRecognitionFileTooLarge {
      if (mounted) {
        _showSourceImportNotice(
          AppLocalizations.of(context)!.audioTextTooLargeNotice,
        );
      }
    } on AudioRecognitionFailed {
      if (mounted) {
        _showSourceImportNotice(
          AppLocalizations.of(context)!.audioTextFailureNotice,
        );
      }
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
      _sourceLanguage.removeListener(watchSourceLanguage);
      if (_activeAudioTextRequestId == audioRequestId) {
        _activeAudioTextRequestId = null;
      }
      if (_cancelledAudioTextRequestId == audioRequestId) {
        _cancelledAudioTextRequestId = null;
      }
      _finishImporting();
    }
  }

  Future<void> _enableSharedTextAfterRestore(Future<void> restore) async {
    await restore;
    if (!mounted) return;
    _sharedTextReady = true;
    await _consumeSharedText();
  }

  Future<void> _consumeSharedText() async {
    // Drain the native one-shot while busy; the deferred slot protects it from
    // a later share, while the replacement UI still waits for an idle workspace.
    if (!_sharedTextReady || _receivingSharedText) {
      _sharedTextDeliveryPending = true;
      return;
    }
    _receivingSharedText = true;
    try {
      do {
        if (_deferredSharedText == null) _sharedTextDeliveryPending = false;
        try {
          final text = _deferredSharedText ?? await takeSharedText();
          _deferredSharedText = null;
          if (!mounted) return;
          if (text != null && _modelActionsDisabled) {
            _deferredSharedText = text;
          } else if (text != null) {
            await _importSourceDocument(sharedText: text);
          }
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
        }
      } while (_sharedTextDeliveryPending && mounted && !_modelActionsDisabled);
    } finally {
      _receivingSharedText = false;
      _drainPendingSharedText();
    }
  }

  // Only this screen's notice is retired; unrelated SnackBars are untouched.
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
      context: context,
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
      suggestedName: 'translation${subtitleFileExtension(fields.bodyText)}',
      successNoticeFor: (_) => strings.exportedTranslationNotice,
      emptyNotice: strings.emptyTranslationExportNotice,
      failureNotice: strings.exportFailureNotice,
    );
  }

  Future<void> _restoreWorkspace() async {
    if (_modelActionsDisabled) return;
    final generation = _restoreNotice.nextGeneration();
    _clearRestoreNotice(generation);
    final strings = AppLocalizations.of(context)!;
    setState(() => _importing = true);
    final guard = _beginGuardedRestore();
    try {
      final file = await pickTextDocument(
        extensions: workspaceDocumentExtensions,
      );
      if (!mounted || file == null) return;
      final name = file.name.toLowerCase();
      if (!hasDocumentExtension(name, workspaceDocumentExtensions)) {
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
      _applyWorkspaceDraft(target);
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
      _finishImporting();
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
      // The save type follows the suggested name, so a subtitle translation is
      // not forced back to .txt by the panel's filter.
      final extension = suggestedName.split('.').last;
      final location = await FileSelectorPlatform.instance.getSaveLocation(
        acceptedTypeGroups: [
          XTypeGroup(
            extensions: [extension],
            uniformTypeIdentifiers: const ['public.utf8-plain-text'],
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
}
