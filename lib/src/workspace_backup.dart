part of '../main.dart';

mixin _BackupInteractions on State<TextWorkspacePage> {
  bool get _modelActionsDisabled;
  set _importing(bool value);
  void _applyWorkspaceDraft(TextWorkspaceDraft draft);
  TextWorkspaceDraft? _nonEmptyWorkspaceDraft();
  Future<bool?> _confirmExportOverwrite();
  _RestoreGuard _beginGuardedRestore();
  bool _guardedRestoreChanged(_RestoreGuard guard);
  void _endGuardedRestore(_RestoreGuard guard);
  Future<bool> _confirmGuardedRestore(
    _RestoreGuard guard, {
    required bool Function() stillCurrent,
    required void Function(String message) showChanged,
    required AppLocalizations strings,
  });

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

  void initBackup() {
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
  }

  void disposeBackup() {
    _backupNotice.dispose();
  }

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
      if (_guardedRestoreChanged(guard)) {
        _showBackupNotice(strings.restoreWorkspaceChangedNotice, generation);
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
      _applyWorkspaceDraft(restored);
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
}
