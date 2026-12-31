part of '../main.dart';

mixin _FindReplaceInteractions on State<TextWorkspacePage> {
  bool get _allowImePersonalizedLearning;
  DraftController get _sourceText;
  FocusNode get _sourceTextFocusNode;
  PdfDocumentLayout? get _sourcePdfLayout;
  set _sourcePdfLayout(PdfDocumentLayout? value);
  List<_TranslationFields> get _translations;

  late final _findQuery = DraftController();
  late final _findReplacement = DraftController();
  bool _findReplaceOpen = false;
  Object? _selectedFindTarget;
  int _findCount = 0;
  _FindStatus _findStatus = _FindStatus.none;
  String _findStatusQuery = '';
  // Keep a removed match's query so Escape can still hand focus to a stable
  // widget after the selected translation has disappeared.
  String? _removedFoundQuery;
  String _findQueryText = '';
  bool _findSubmitWasComposing = false;
  final FocusNode _findQueryFocusNode = FocusNode();
  final FocusNode _findTargetFocusNode = FocusNode();
  final FocusNode _findToggleFocusNode = FocusNode();

  void initFindReplace() {
    _findQuery.addListener(_onFindQueryChanged);
    _selectedFindTarget ??= _FindTargetSource.source;
  }

  void disposeFindReplace() {
    _findQuery.removeListener(_onFindQueryChanged);
    _findQuery.dispose();
    _findReplacement.dispose();
    _findQueryFocusNode.dispose();
    _findTargetFocusNode.dispose();
    _findToggleFocusNode.dispose();
  }

  void _clearFindFeedback() {
    _findStatus = _FindStatus.none;
    _findStatusQuery = '';
    _findCount = 0;
  }

  void _onDocumentChanged() {
    final pdfLayout = _sourcePdfLayout;
    if (pdfLayout != null && pdfLayout.text != _sourceText.text) {
      _sourcePdfLayout = null;
    }
    _removedFoundQuery = null;
    if (_findStatus == _FindStatus.none &&
        _findStatusQuery.isEmpty &&
        _findCount == 0) {
      return;
    }
    setState(_clearFindFeedback);
  }

  void _onFindQueryChanged() {
    final text = _findQuery.text;
    if (text == _findQueryText) return;
    _findQueryText = text;
    _removedFoundQuery = null;
    if (_findStatus == _FindStatus.none &&
        _findStatusQuery.isEmpty &&
        _findCount == 0) {
      return;
    }
    // The status listens to _findQuery directly; clearing its data here avoids
    // rebuilding the whole workspace for a query-only edit.
    _clearFindFeedback();
  }

  void _toggleFindReplace() {
    if (!appResumed) return;
    _removedFoundQuery = null;
    setState(() => _findReplaceOpen = !_findReplaceOpen);
  }

  void _focusFindQuery() {
    _findQuery.selection = TextSelection(
      baseOffset: 0,
      extentOffset: _findQuery.text.length,
    );
    // requestFocus() scrolls a newly focused field into view, but a repeated
    // shortcut on an already focused field produces no focus change, so scroll
    // explicitly for that case.
    if (_findQueryFocusNode.hasPrimaryFocus) {
      final context = _findQueryFocusNode.context;
      if (context != null && context.mounted) {
        Scrollable.ensureVisible(context, alignment: 0.5);
      }
    }
    _findQueryFocusNode.requestFocus();
  }

  void _findFromShortcut() {
    if (!appResumed) return;
    _removedFoundQuery = null;
    if (!_findReplaceOpen) {
      setState(() => _findReplaceOpen = true);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || !appResumed || !_findReplaceOpen) return;
        _focusFindQuery();
      });
      return;
    }
    _focusFindQuery();
  }

  void _closeFindReplace() {
    if (!appResumed || !_findReplaceOpen) return;
    final hasCurrentFind =
        _findStatus == _FindStatus.found && _findStatusQuery == _findQuery.text;
    final hasRemovedFind =
        _selectedFindTarget == null &&
        _removedFoundQuery != null &&
        _removedFoundQuery == _findQuery.text;
    // Only hand focus back while Escape closes a find still owned by the
    // query. A click into another editor already moved focus deliberately.
    final handOffFocus =
        _findQueryFocusNode.hasPrimaryFocus &&
        (hasCurrentFind || hasRemovedFind);
    final foundEditor = handOffFocus
        ? _findTargetEditorFocusNode(_selectedFindTarget)
        : null;
    _removedFoundQuery = null;
    _findQueryFocusNode.unfocus(
      disposition: UnfocusDisposition.previouslyFocusedChild,
    );
    setState(() => _findReplaceOpen = false);
    if (!handOffFocus) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _findReplaceOpen) return;
      final context = foundEditor?.context;
      if (context != null && context.mounted) {
        foundEditor!.requestFocus();
      } else {
        _findToggleFocusNode.requestFocus();
      }
    });
  }

  void _findTargetRemoved(_TranslationFields removed) {
    if (!identical(_selectedFindTarget, removed)) return;
    if (_findReplaceOpen &&
        _findStatus == _FindStatus.found &&
        _findStatusQuery == _findQuery.text) {
      _removedFoundQuery = _findQuery.text;
    }
    _selectedFindTarget = null;
    _clearFindFeedback();
  }

  Object? _currentFindTarget(Object? candidate) {
    if (candidate == _FindTargetSource.source) return candidate;
    if (candidate is _TranslationFields && !candidate.isDisposed) {
      return candidate;
    }
    return null;
  }

  TextEditingController? _findTargetController() {
    final target = _currentFindTarget(_selectedFindTarget);
    if (target == _FindTargetSource.source) return _sourceText;
    return target is _TranslationFields ? target.text : null;
  }

  FocusNode? _findTargetEditorFocusNode(Object? candidate) {
    final target = _currentFindTarget(candidate);
    if (target == _FindTargetSource.source) return _sourceTextFocusNode;
    return target is _TranslationFields ? target.textFocusNode : null;
  }

  void _findOnEnter(bool composing) {
    if (composing || !appResumed || _findQuery.text.isEmpty) return;
    _runFindNext();
  }

  void _runFindNext() {
    final controller = _findTargetController();
    if (controller == null) return;
    final found = findNext(controller, _findQuery.text);
    setState(() {
      _findCount = 0;
      _findStatusQuery = _findQuery.text;
      _findStatus = found ? _FindStatus.found : _FindStatus.noMatch;
    });
  }

  void _runReplaceSelection() {
    final controller = _findTargetController();
    if (controller == null) return;
    final replaced = replaceSelection(
      controller,
      _findQuery.text,
      _findReplacement.text,
    );
    setState(() {
      _findCount = replaced ? 1 : 0;
      _findStatusQuery = _findQuery.text;
      _findStatus = replaced ? _FindStatus.replaced : _FindStatus.mismatch;
    });
  }

  void _runReplaceAll() {
    final controller = _findTargetController();
    if (controller == null) return;
    final count = replaceAll(
      controller,
      _findQuery.text,
      _findReplacement.text,
      maxOutputLength: replaceAllOutputLimit,
    );
    setState(() {
      _findCount = count < 0 ? 0 : count;
      _findStatusQuery = _findQuery.text;
      _findStatus = switch (count) {
        -1 => _FindStatus.limitExceeded,
        0 => _FindStatus.noMatch,
        _ => _FindStatus.replaced,
      };
    });
  }

  String? _statusForQuery(TextEditingValue query, AppLocalizations strings) {
    if (query.text != _findStatusQuery) return null;
    return switch (_findStatus) {
      _FindStatus.none => null,
      _FindStatus.found => strings.findMatchFound,
      _FindStatus.noMatch => strings.findNoMatch,
      _FindStatus.mismatch => strings.findSelectionMismatch,
      _FindStatus.replaced => strings.findReplacedCount(_findCount),
      _FindStatus.limitExceeded => strings.findLimitExceeded,
    };
  }

  Widget _findReplacePanel(AppLocalizations strings) {
    // Keep selection as row identity; resolve its controller only when an
    // action edits the chosen document.
    final target = _currentFindTarget(_selectedFindTarget);
    final hasTarget = target != null;
    final panel = Column(
      key: const ValueKey('find-replace-panel'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 8),
        // Keep query-driven status updates separate from this menu: typing or
        // moving the query must not rebuild every translation target option.
        Row(
          children: [
            Expanded(
              child: KeyedSubtree(
                key: const ValueKey('find-target'),
                child: DropdownButtonFormField<Object>(
                  key: ValueKey(target ?? 'find-target-none'),
                  focusNode: _findTargetFocusNode,
                  initialValue: target,
                  hint: Text(strings.findTarget),
                  isExpanded: true,
                  decoration: InputDecoration(
                    labelText: strings.findTarget,
                    border: const OutlineInputBorder(),
                  ),
                  items: [
                    DropdownMenuItem<Object>(
                      key: const ValueKey('find-target-source'),
                      value: _FindTargetSource.source,
                      child: Text(strings.findSourceTarget),
                    ),
                    for (var index = 0; index < _translations.length; index++)
                      DropdownMenuItem<Object>(
                        key: ValueKey('find-target-translation-${index + 1}'),
                        value: _translations[index],
                        child: Text(strings.findTranslationTarget(index + 1)),
                      ),
                  ],
                  onChanged: !appResumed
                      ? null
                      : (value) => setState(() {
                          _selectedFindTarget = _currentFindTarget(value);
                          _removedFoundQuery = null;
                          _clearFindFeedback();
                        }),
                ),
              ),
            ),
            ValueListenableBuilder<TextEditingValue>(
              valueListenable: _findQuery,
              builder: (context, query, _) {
                final status = _statusForQuery(query, strings);
                if (status == null) return const SizedBox.shrink();
                return Flexible(
                  child: Semantics(
                    container: true,
                    liveRegion: true,
                    label: status,
                    excludeSemantics: true,
                    child: Padding(
                      padding: const EdgeInsets.only(left: 8),
                      child: Text(status, key: const ValueKey('find-status')),
                    ),
                  ),
                );
              },
            ),
          ],
        ),
        const SizedBox(height: 8),
        ValueListenableBuilder<TextEditingValue>(
          valueListenable: _findQuery,
          builder: (context, value, _) => CallbackShortcuts(
            bindings: {
              const SingleActivator(LogicalKeyboardKey.enter): () {
                // An Enter that commits an IME candidate must not search on
                // text that the IME has not committed yet.
                _findOnEnter(_findQuery.value.composing.isValid);
              },
            },
            child: TextField(
              key: const ValueKey('find-query'),
              controller: _findQuery,
              focusNode: _findQueryFocusNode,
              readOnly: !appResumed,
              autofillHints: null,
              enableIMEPersonalizedLearning: _allowImePersonalizedLearning,
              textDirection: firstStrongDirection(value.text),
              keyboardType: TextInputType.text,
              minLines: 1,
              maxLines: 2,
              textInputAction: TextInputAction.search,
              onEditingComplete: () {
                // The submit callback runs after editing completes, so record
                // an in-progress IME candidate before clearing it.
                _findSubmitWasComposing = _findQuery.value.composing.isValid;
                _findQuery.clearComposing();
              },
              onSubmitted: (_) {
                _findOnEnter(_findSubmitWasComposing);
                _findSubmitWasComposing = false;
              },
              decoration: InputDecoration(
                labelText: strings.findQuery,
                border: const OutlineInputBorder(),
              ),
            ),
          ),
        ),
        const SizedBox(height: 8),
        ValueListenableBuilder<TextEditingValue>(
          valueListenable: _findReplacement,
          builder: (context, value, _) => TextField(
            key: const ValueKey('find-replacement'),
            controller: _findReplacement,
            readOnly: !appResumed,
            autofillHints: null,
            enableIMEPersonalizedLearning: _allowImePersonalizedLearning,
            textDirection: firstStrongDirection(value.text),
            minLines: 1,
            maxLines: 2,
            decoration: InputDecoration(
              labelText: strings.findReplacement,
              border: const OutlineInputBorder(),
            ),
          ),
        ),
        const SizedBox(height: 4),
        Text(strings.findLiteralNotice),
        ValueListenableBuilder<TextEditingValue>(
          valueListenable: _findQuery,
          builder: (context, query, _) {
            final canAct = appResumed && hasTarget && query.text.isNotEmpty;
            return Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Wrap(
                spacing: 8,
                runSpacing: 4,
                children: [
                  OutlinedButton(
                    key: const ValueKey('find-next'),
                    onPressed: canAct ? _runFindNext : null,
                    child: Text(strings.findNextButton),
                  ),
                  OutlinedButton(
                    key: const ValueKey('replace-selection'),
                    onPressed: canAct ? _runReplaceSelection : null,
                    child: Text(strings.replaceButton),
                  ),
                  OutlinedButton(
                    key: const ValueKey('replace-all'),
                    onPressed: canAct ? _runReplaceAll : null,
                    child: Text(strings.replaceAllButton),
                  ),
                ],
              ),
            );
          },
        ),
      ],
    );
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.escape, includeRepeats: false):
            _closeFindReplace,
      },
      child: panel,
    );
  }
}

enum _FindStatus { none, found, noMatch, mismatch, replaced, limitExceeded }

enum _FindTargetSource { source }
