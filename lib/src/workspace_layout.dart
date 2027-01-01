part of '../main.dart';

/// A card's cached review hints and the exact inputs they came from.
class _ReviewHint {
  const _ReviewHint(this.key, this.missing, this.missingTerms);

  final Object key;
  final List<StructureItem> missing;
  final List<GlossaryTerm> missingTerms;
}

mixin _WorkspaceLayout on State<TextWorkspacePage>
    implements
        _FindReplaceInteractions,
        _DraftPersistence,
        _WorkspaceTransfer,
        _WorkspaceBatch {
  ValueNotifier<int> get _sourceGeneration;
  FocusNode get _addTranslationFocusNode;
  _RemovedTranslation? get _lastRemoval;

  @override
  ModelSession get _modelSession;
  PlanRequest? _localTranslationRequest(_TranslationFields fields);
  bool _isTranslating(_TranslationFields fields);
  void _cancelTranslation(_TranslationFields fields);
  Future<void> _translateOnDevice(_TranslationFields fields);

  void _addTranslation();
  Future<void> _removeTranslation(_TranslationFields fields);
  void _finishRemoval(_RemovedTranslation removal, {required bool undo});

  @override
  List<GlossaryTerm> get _glossary;
  @override
  set _glossary(List<GlossaryTerm> value);
  @override
  DraftController get _sourceLanguage;

  Future<GlossaryTerm?> _showGlossaryTermDialog(GlossaryTerm initial) =>
      _showWorkspaceEditor<GlossaryTerm>(
        (_) => _GlossaryTermDialog(
          initial: initial,
          defaultSourceLanguage: _sourceLanguage.text,
          enableIMEPersonalizedLearning: _allowImePersonalizedLearning,
        ),
      );

  Future<void> _addGlossaryTerm() async {
    final term = await _showGlossaryTermDialog(const GlossaryTerm(term: ''));
    if (!mounted || term == null) return;
    setState(() => _glossary = [..._glossary, term]);
  }

  Future<void> _editGlossaryTerm(int index) async {
    if (index < 0 || index >= _glossary.length) return;
    final term = await _showGlossaryTermDialog(_glossary[index]);
    if (!mounted || term == null || index >= _glossary.length) return;
    setState(() => _glossary = [..._glossary]..[index] = term);
  }

  void _deleteGlossaryTerm(int index) {
    if (index < 0 || index >= _glossary.length) return;
    setState(() => _glossary = [..._glossary]..removeAt(index));
  }

  Future<void> _pasteGlossaryTerms() async {
    final strings = AppLocalizations.of(context)!;
    final terms = await _showWorkspaceEditor<List<GlossaryTerm>>(
      (_) => _GlossaryPasteDialog(
        enableIMEPersonalizedLearning: _allowImePersonalizedLearning,
      ),
    );
    if (!mounted || terms == null || terms.isEmpty) return;
    final existing = _glossary.toSet();
    final added = [
      for (final term in terms)
        if (!existing.contains(term)) term,
    ];
    if (added.isEmpty) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(strings.glossaryPasteNothingNew)));
      return;
    }
    setState(() => _glossary = [..._glossary, ...added]);
  }

  Future<void> _copyGlossaryTerms() async {
    if (_glossary.isEmpty) return;
    await _copyToClipboard(
      content: formatGlossaryTsv(_glossary),
      needsReview: false,
      successNotice: AppLocalizations.of(context)!.glossaryCopied,
    );
  }

  Widget _translationSlot(BuildContext context, int index) {
    final strings = AppLocalizations.of(context)!;
    final child = index < _translations.length
        ? _translationCard(context, index)
        : Align(
            alignment: Alignment.centerLeft,
            child: OutlinedButton.icon(
              focusNode: _addTranslationFocusNode,
              onPressed: _addTranslation,
              icon: const Icon(Icons.add),
              label: Text(strings.addTranslation),
            ),
          );
    final removal = _lastRemoval;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (removal != null && removal.index == index)
          Wrap(
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Semantics(
                liveRegion: true,
                child: Text(strings.translationRemoved),
              ),
              TextButton(
                key: const ValueKey('undo-translation-removal'),
                onPressed: () => _finishRemoval(removal, undo: true),
                child: Text(strings.undoTranslationRemoval),
              ),
              IconButton(
                tooltip: strings.dismissTranslationRemoval,
                onPressed: () => _finishRemoval(removal, undo: false),
                icon: const Icon(Icons.close),
              ),
            ],
          ),
        child,
        if (index >= _translations.length && _supportsBatchDocuments)
          Padding(
            padding: const EdgeInsets.only(top: 24),
            child: _batchSection(context),
          ),
      ],
    );
  }

  /// Opens the per-segment editor for one translation. The card text is the
  /// only stored state: segments or subtitle cues are split from it and
  /// joined back into it.
  Future<void> _editTranslationSegments(_TranslationFields fields) async {
    final strings = AppLocalizations.of(context)!;
    // A subtitle source edits cue texts and keeps each cue's timing; any
    // other source edits document blocks.
    final subtitle = parseSubtitleDocument(_sourceText.text);
    final segments = subtitle == null ? sourceSegments(_sourceText.text) : null;
    final count = subtitle?.cues.length ?? segments?.length;
    if (count == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(strings.segmentTranslationTooLarge)),
      );
      return;
    }
    if (count < 2) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(strings.segmentTranslationSingle)));
      return;
    }
    final generation = _sourceGeneration.value;
    final language = fields.languageText;
    final original = fields.bodyText;
    final initial = subtitle == null
        ? splitTranslation(original, count)
        : splitSubtitleTranslation(original, count);
    await _showWorkspaceEditor<void>(
      (context) => _TranslationSegmentsDialog(
        labels: subtitle == null
            ? [for (final segment in segments!) segment.text]
            : [
                for (final cue in subtitle.cues)
                  subtitleCueLabel(cue, format: subtitle.format),
              ],
        initial: initial ?? [original, ...List.filled(count - 1, '')],
        enableIMEPersonalizedLearning: _allowImePersonalizedLearning,
        notice: initial == null ? strings.segmentTranslationUnaligned : null,
        apply: (edited) {
          // A restore or inference may have completed behind the dialog.
          if (!mounted ||
              fields.isDisposed ||
              generation != _sourceGeneration.value ||
              language != fields.languageText ||
              original != fields.bodyText) {
            return false;
          }
          final text = subtitle == null
              ? joinSegments(edited)
              : applySubtitleTranslation(subtitle, edited);
          if (text != original) {
            setState(() {
              fields.text.text = text;
              _workspaceMutationCount++;
            });
            _onDocumentChanged();
          }
          return true;
        },
      ),
    );
  }

  Future<void> _editSubtitleTimings() async {
    final strings = AppLocalizations.of(context)!;
    final original = _sourceText.text;
    final document = parseSubtitleDocument(original);
    if (document == null || document.cues.isEmpty) return;
    final generation = _sourceGeneration.value;
    final cues = await _showWorkspaceEditor<List<SubtitleCue>>(
      (_) => _SubtitleTimingDialog(
        document: document,
        enableIMEPersonalizedLearning: _allowImePersonalizedLearning,
      ),
    );
    if (!mounted || cues == null) return;
    if (generation != _sourceGeneration.value || _sourceText.text != original) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(strings.subtitleTimingChanged)));
      return;
    }
    var cuesChanged = cues.length != document.cues.length;
    if (!cuesChanged) {
      for (var index = 0; index < cues.length; index++) {
        final editedCue = cues[index];
        final sourceCue = document.cues[index];
        if (editedCue.start != sourceCue.start ||
            editedCue.end != sourceCue.end ||
            editedCue.text != sourceCue.text ||
            editedCue.identifier != sourceCue.identifier ||
            editedCue.settings != sourceCue.settings) {
          cuesChanged = true;
          break;
        }
      }
    }
    if (!cuesChanged) return;
    final edited = formatSubtitleDocument(
      document.format,
      cues,
      header: document.header,
      headerSuffix: document.headerSuffix,
    );
    if (edited.length > maxSubtitleSourceLength) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(strings.subtitleTimingTooLarge)));
      return;
    }
    if (edited == original) return;
    setState(() {
      _sourceText.text = edited;
      _workspaceMutationCount++;
    });
    _onDocumentChanged();
  }

  Widget _translationCard(BuildContext context, int index) {
    assert(() {
      _debugTranslationCardBuildCount++;
      return true;
    }());
    final strings = AppLocalizations.of(context)!;
    final fields = _translations[index];
    // Preserve completion for callers awaiting the native panel transaction.
    // An inline closure contextually typed as VoidCallback erases the Future.
    Future<void> export() => _exportTranslation(fields);

    return Card(
      key: ObjectKey(fields),
      margin: const EdgeInsets.only(bottom: 12),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: _languageField(
                    fields.language,
                    strings.targetLanguageNumber(index + 1),
                    strings.targetLanguageHint,
                    key: ValueKey('target-language-$index'),
                  ),
                ),
                IconButton(
                  key: ValueKey('segment-translation-$index'),
                  tooltip: strings.segmentTranslationButton,
                  onPressed: appResumed
                      ? () => _editTranslationSegments(fields)
                      : null,
                  icon: const Icon(Icons.segment),
                ),
                if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android)
                  ListenableBuilder(
                    listenable: Listenable.merge([
                      _modelSession,
                      _sourceGeneration,
                      fields.language,
                    ]),
                    builder: (context, _) {
                      final translating = _isTranslating(fields);
                      return IconButton(
                        key: ValueKey('translate-on-device-$index'),
                        tooltip: translating
                            ? strings.cancelTranslation
                            : strings.translateOnDevice,
                        onPressed: translating
                            ? () => _cancelTranslation(fields)
                            : _localTranslationRequest(fields) != null
                            ? () => _translateOnDevice(fields)
                            : null,
                        icon: Icon(translating ? Icons.stop : Icons.translate),
                      );
                    },
                  ),
                IconButton(
                  key: ValueKey('copy-translation-$index'),
                  tooltip: strings.copyTranslationNumber(index + 1),
                  onPressed: () => _copyTranslation(fields),
                  icon: const Icon(Icons.content_copy),
                ),
                if (!kIsWeb &&
                    (defaultTargetPlatform == TargetPlatform.macOS ||
                        defaultTargetPlatform == TargetPlatform.windows))
                  IconButton(
                    key: ValueKey('export-translation-$index'),
                    tooltip: strings.exportTranslationNumber(index + 1),
                    onPressed: export,
                    icon: const Icon(Icons.file_download_outlined),
                  ),
                if (_translations.length > 1)
                  IconButton(
                    key: ValueKey('remove-translation-$index'),
                    tooltip: strings.removeTranslationNumber(index + 1),
                    onPressed: () => _removeTranslation(fields),
                    icon: const Icon(Icons.delete_outline),
                  ),
              ],
            ),
            ListenableBuilder(
              listenable: Listenable.merge([
                _sourceGeneration,
                fields.text,
                fields.language,
              ]),
              builder: (context, _) {
                final hint = _reviewHint(fields);
                final missing = hint.missing;
                final missingTerms = hint.missingTerms;
                final f01ReviewNote = fields.needsReview
                    ? switch ((
                        PlamoPrompting.modelLanguageCode(_sourceLanguage.text),
                        PlamoPrompting.modelLanguageCode(fields.languageText),
                      )) {
                        ('en', 'ja') => strings.f01EnJaReviewNote,
                        ('ja', 'en') => strings.f01JaEnReviewNote,
                        _ => null,
                      }
                    : null;
                if (!fields.needsReview &&
                    missing.isEmpty &&
                    missingTerms.isEmpty) {
                  return const SizedBox.shrink();
                }
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (fields.needsReview)
                      Wrap(
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Semantics(
                            liveRegion: true,
                            child: Text(
                              strings.translationNeedsReview(index + 1),
                            ),
                          ),
                          TextButton(
                            key: ValueKey('mark-reviewed-$index'),
                            onPressed: () => setState(() {
                              fields.markReviewed();
                              _workspaceMutationCount++;
                            }),
                            child: Text(strings.markReviewed),
                          ),
                        ],
                      ),
                    if (f01ReviewNote != null)
                      Padding(
                        padding: const EdgeInsets.only(top: 4),
                        child: Text(
                          f01ReviewNote,
                          key: ValueKey('f01-review-hint-$index'),
                        ),
                      ),
                    if (missing.isNotEmpty)
                      _structureReviewHint(context, index, missing),
                    if (missingTerms.isNotEmpty)
                      _glossaryReviewHint(context, index, missingTerms),
                  ],
                );
              },
            ),
            const SizedBox(height: 12),
            _manualTextField(
              key: ValueKey('translation-text-$index'),
              controller: fields.text,
              contentLanguage: fields.language,
              focusNode: fields.textFocusNode,
              label: strings.translationNumber(index + 1),
              minLines: 4,
              maxLines: 10,
            ),
          ],
        ),
      ),
    );
  }

  /// The last review-hint result per card, reused while its inputs are
  /// unchanged: the text controller also notifies on caret, selection and
  /// composing changes, which must not rescan the document.
  final Expando<_ReviewHint> _reviewHints = Expando<_ReviewHint>();

  _ReviewHint _reviewHint(_TranslationFields fields) {
    // The glossary list is replaced on every change, so its identity is its
    // revision; the source generation covers every source-side edit.
    final key = (
      fields.bodyText,
      fields.languageText,
      _sourceGeneration.value,
      _glossary,
      _sourceLanguage.text,
    );
    final cached = _reviewHints[fields];
    if (cached != null && cached.key == key) return cached;
    assert(() {
      _debugReviewHintComputeCount++;
      return true;
    }());
    final missing = fields.bodyText.isEmpty
        ? const <StructureItem>[]
        : _sourceStructure().missingFrom(fields.bodyText);
    final missingTerms = fields.bodyText.isEmpty
        ? const <GlossaryTerm>[]
        : _sourceGlossary().missingFrom(
            fields.bodyText,
            sourceLanguage: _sourceLanguage.text,
            targetLanguage: fields.languageText,
          );
    return _reviewHints[fields] = _ReviewHint(key, missing, missingTerms);
  }

  (int, List<GlossaryTerm>)? _glossaryKey;
  late GlossaryInventory _glossarySource;

  GlossaryInventory _sourceGlossary() {
    final key = (_sourceGeneration.value, _glossary);
    if (_glossaryKey != key) {
      _glossarySource = GlossaryInventory.fromSource(
        _glossary,
        _sourceText.text,
      );
      _glossaryKey = key;
    }
    return _glossarySource;
  }

  int? _structureSourceGeneration;
  StructureInventory? _structureSource;

  /// The source side of the preservation hint, read once per source change
  /// rather than once per translation keystroke.
  StructureInventory _sourceStructure() {
    final generation = _sourceGeneration.value;
    if (_structureSource == null || _structureSourceGeneration != generation) {
      _structureSourceGeneration = generation;
      _structureSource = StructureInventory.fromSource(_sourceText.text);
    }
    return _structureSource!;
  }

  Widget _structureReviewHint(
    BuildContext context,
    int index,
    List<StructureItem> missing,
  ) {
    final strings = AppLocalizations.of(context)!;
    const displayLimit = 5;
    final details = [
      for (final item in missing.take(displayLimit))
        switch (item.kind) {
          StructureItemKind.number => strings.documentReviewNumberNamed(
            item.text,
          ),
          StructureItemKind.link => strings.documentReviewLinkNamed(item.text),
          StructureItemKind.placeholder =>
            strings.documentReviewPlaceholderNamed(item.text),
          StructureItemKind.code => strings.documentReviewCodeNamed(item.text),
          StructureItemKind.heading => strings.documentReviewHeadingLevel(
            item.text,
          ),
          StructureItemKind.listItem => strings.documentReviewListItem,
          StructureItemKind.codeBlock => strings.documentReviewCodeBlock,
          StructureItemKind.tabSeparator => strings.documentReviewTabSeparator,
        },
    ];
    if (missing.length > displayLimit) details.add('…');
    final theme = Theme.of(context);
    return Padding(
      key: ValueKey('structure-review-$index'),
      padding: const EdgeInsets.only(top: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            Icons.report_outlined,
            size: 16,
            color: theme.colorScheme.onSurfaceVariant,
          ),
          const SizedBox(width: 4),
          Expanded(
            child: Text(
              strings.structureReviewHint(details.join(', ')),
              style: theme.textTheme.bodySmall,
            ),
          ),
        ],
      ),
    );
  }

  Widget _glossaryReviewHint(
    BuildContext context,
    int index,
    List<GlossaryTerm> missing,
  ) {
    final strings = AppLocalizations.of(context)!;
    const displayLimit = 3;
    final details = [
      for (final term in missing.take(displayLimit))
        '${term.term} → ${term.rendering}',
    ];
    if (missing.length > displayLimit) details.add('…');
    final theme = Theme.of(context);
    return Padding(
      key: ValueKey('glossary-review-$index'),
      padding: const EdgeInsets.only(top: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            Icons.menu_book_outlined,
            size: 16,
            color: theme.colorScheme.onSurfaceVariant,
          ),
          const SizedBox(width: 4),
          Expanded(
            child: Text(
              strings.glossaryReviewHint(details.join(', ')),
              style: theme.textTheme.bodySmall,
            ),
          ),
        ],
      ),
    );
  }

  bool get _usesMacOSExternalFieldLabels =>
      defaultTargetPlatform == TargetPlatform.macOS;

  Widget _withFieldLabel(String label, String identifier, Widget field) {
    if (!_usesMacOSExternalFieldLabels) return field;
    return Builder(
      builder: (context) => MergeSemantics(
        child: Semantics(
          identifier: identifier,
          label: label,
          textField: true,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.only(left: 12, bottom: 4),
                child: ExcludeSemantics(
                  child: Text(
                    label,
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ),
              ),
              field,
            ],
          ),
        ),
      ),
    );
  }

  Widget _languageField(
    TextEditingController controller,
    String label,
    String hint, {
    required ValueKey<String> key,
  }) {
    final field = ValueListenableBuilder<TextEditingValue>(
      valueListenable: controller,
      builder: (context, value, _) => Semantics(
        identifier: _usesMacOSExternalFieldLabels ? null : key.value,
        label: _usesMacOSExternalFieldLabels ? null : label,
        child: TextField(
          key: key,
          controller: controller,
          readOnly: !appResumed,
          autofillHints: null,
          enableIMEPersonalizedLearning: _allowImePersonalizedLearning,
          textDirection: firstStrongDirection(value.text),
          minLines: 1,
          maxLines: 2,
          decoration: InputDecoration(
            label: _usesMacOSExternalFieldLabels
                ? null
                : ExcludeSemantics(child: Text(label)),
            hintText: hint,
            border: const OutlineInputBorder(),
          ),
        ),
      ),
    );
    return _withFieldLabel(label, key.value, field);
  }

  Widget _manualTextField({
    required ValueKey<String> key,
    required TextEditingController controller,
    required String label,
    required int minLines,
    required int maxLines,
    TextEditingController? contentLanguage,
    FocusNode? focusNode,
  }) {
    Widget field(Locale? locale) {
      final editor = ValueListenableBuilder<TextEditingValue>(
        valueListenable: controller,
        builder: (context, value, _) {
          // Attribute the exact value the field already exposes, so native
          // accessibility reads of the text stay byte-identical; only the voice
          // hint changes. Empty fields are left untouched.
          final attributedValue = locale == null || value.text.isEmpty
              ? null
              : AttributedString(
                  value.text,
                  attributes: [
                    LocaleStringAttribute(
                      range: TextRange(start: 0, end: value.text.length),
                      locale: locale,
                    ),
                  ],
                );
          return Semantics(
            identifier: _usesMacOSExternalFieldLabels ? null : key.value,
            label: _usesMacOSExternalFieldLabels ? null : label,
            attributedValue: attributedValue,
            child: TextField(
              key: key,
              controller: controller,
              focusNode: focusNode,
              onChanged: (_) => _onDocumentChanged(),
              readOnly: !appResumed,
              autofillHints: null,
              enableIMEPersonalizedLearning: _allowImePersonalizedLearning,
              textDirection: firstStrongDirection(value.text),
              minLines: minLines,
              maxLines: maxLines,
              decoration: InputDecoration(
                label: _usesMacOSExternalFieldLabels
                    ? null
                    : ExcludeSemantics(child: Text(label)),
                alignLabelWithHint: true,
                border: const OutlineInputBorder(),
              ),
            ),
          );
        },
      );
      return _withFieldLabel(label, key.value, editor);
    }

    if (contentLanguage == null) return field(null);
    return ValueListenableBuilder<TextEditingValue>(
      valueListenable: contentLanguage,
      builder: (context, language, _) =>
          field(parseContentLocale(language.text)),
    );
  }
}
