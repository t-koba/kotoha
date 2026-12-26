part of '../main.dart';

/// Glossary terms for the current workspace.
///
/// Terms are workspace data: they persist with the encrypted draft when the
/// user saves one, and never leave the device on their own.
class _GlossaryPanel extends StatelessWidget {
  const _GlossaryPanel({
    required this.terms,
    required this.enabled,
    required this.onAdd,
    required this.onEdit,
    required this.onDelete,
    required this.onPasteTerms,
    required this.onCopyTerms,
  });

  final List<GlossaryTerm> terms;
  final bool enabled;
  final VoidCallback onAdd;
  final ValueChanged<int> onEdit;
  final ValueChanged<int> onDelete;
  final VoidCallback onPasteTerms;
  final VoidCallback onCopyTerms;

  @override
  Widget build(BuildContext context) {
    final strings = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(strings.glossaryTitle, style: theme.textTheme.titleLarge),
        Wrap(
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            TextButton.icon(
              key: const ValueKey('glossary-add'),
              onPressed: enabled ? onAdd : null,
              icon: const Icon(Icons.playlist_add_outlined),
              label: Text(strings.glossaryAdd),
            ),
            TextButton.icon(
              key: const ValueKey('glossary-paste'),
              onPressed: enabled ? onPasteTerms : null,
              icon: const Icon(Icons.content_paste_go_outlined),
              label: Text(strings.glossaryPasteTerms),
            ),
            TextButton.icon(
              key: const ValueKey('glossary-copy'),
              onPressed: enabled && terms.isNotEmpty ? onCopyTerms : null,
              icon: const Icon(Icons.content_copy_outlined),
              label: Text(strings.glossaryCopyTerms),
            ),
          ],
        ),
        if (terms.isEmpty)
          Text(strings.glossaryEmpty)
        else
          // The workspace keeps this section alive. Bound its viewport so a
          // pasted glossary neither builds every tile nor buries the editor.
          ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.sizeOf(context).height / 2,
            ),
            child: ListView.builder(
              key: const ValueKey('glossary-terms'),
              primary: false,
              shrinkWrap: true,
              padding: EdgeInsets.zero,
              itemCount: terms.length,
              itemBuilder: _termTile,
            ),
          ),
      ],
    );
  }

  Widget _termTile(BuildContext context, int index) {
    final term = terms[index];
    final direction = _glossaryDirectionLabel(term);
    return ListTile(
      key: ValueKey('glossary-term-$index'),
      contentPadding: EdgeInsets.zero,
      dense: true,
      title: Text(_glossaryTermLabel(term)),
      subtitle: direction == null ? null : Text(direction),
      onTap: enabled ? () => onEdit(index) : null,
      trailing: IconButton(
        key: ValueKey('glossary-delete-$index'),
        tooltip: AppLocalizations.of(context)!.glossaryDelete,
        onPressed: enabled ? () => onDelete(index) : null,
        icon: const Icon(Icons.delete_outline),
      ),
    );
  }
}

String _glossaryTermLabel(GlossaryTerm term) =>
    term.rendering.isEmpty ? term.term : '${term.term} → ${term.rendering}';

String? _glossaryDirectionLabel(GlossaryTerm term) {
  if (term.sourceLanguage.isEmpty && term.targetLanguage.isEmpty) return null;
  return '${term.sourceLanguage.isEmpty ? '…' : term.sourceLanguage}'
      ' → '
      '${term.targetLanguage.isEmpty ? '…' : term.targetLanguage}';
}

class _GlossaryTermDialog extends StatefulWidget {
  const _GlossaryTermDialog({
    required this.enableIMEPersonalizedLearning,
    required this.initial,
    required this.defaultSourceLanguage,
  });

  final bool enableIMEPersonalizedLearning;
  final GlossaryTerm initial;
  final String defaultSourceLanguage;

  @override
  State<_GlossaryTermDialog> createState() => _GlossaryTermDialogState();
}

class _GlossaryTermDialogState extends State<_GlossaryTermDialog> {
  late final _term = TextEditingController(text: widget.initial.term);
  late final _rendering = TextEditingController(text: widget.initial.rendering);
  late final _sourceLanguage = TextEditingController(
    // Only a new term starts from the workspace language: an existing term
    // with no language applies to any direction and must stay that way.
    text: widget.initial.term.isEmpty
        ? widget.defaultSourceLanguage
        : widget.initial.sourceLanguage,
  );
  late final _targetLanguage = TextEditingController(
    text: widget.initial.targetLanguage,
  );

  @override
  void dispose() {
    _term.dispose();
    _rendering.dispose();
    _sourceLanguage.dispose();
    _targetLanguage.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final strings = AppLocalizations.of(context)!;
    return AlertDialog(
      title: Text(
        widget.initial.term.isEmpty
            ? strings.glossaryAdd
            : strings.glossaryEdit,
      ),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              enableIMEPersonalizedLearning:
                  widget.enableIMEPersonalizedLearning,
              key: const ValueKey('glossary-term-input'),
              controller: _term,
              autofocus: true,
              onChanged: (_) => setState(() {}),
              decoration: InputDecoration(labelText: strings.glossaryTerm),
            ),
            TextField(
              enableIMEPersonalizedLearning:
                  widget.enableIMEPersonalizedLearning,
              key: const ValueKey('glossary-rendering-input'),
              controller: _rendering,
              decoration: InputDecoration(labelText: strings.glossaryRendering),
            ),
            TextField(
              enableIMEPersonalizedLearning:
                  widget.enableIMEPersonalizedLearning,
              key: const ValueKey('glossary-source-language-input'),
              controller: _sourceLanguage,
              decoration: InputDecoration(
                labelText: strings.sourceLanguage,
                hintText: strings.sourceLanguageHint,
              ),
            ),
            TextField(
              enableIMEPersonalizedLearning:
                  widget.enableIMEPersonalizedLearning,
              key: const ValueKey('glossary-target-language-input'),
              controller: _targetLanguage,
              decoration: InputDecoration(
                labelText: strings.targetLanguage,
                hintText: strings.glossaryAnyLanguage,
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          key: const ValueKey('glossary-dialog-cancel'),
          onPressed: () => Navigator.of(context).pop(),
          child: Text(strings.glossaryCancel),
        ),
        FilledButton(
          key: const ValueKey('glossary-dialog-save'),
          onPressed: _term.text.trim().isEmpty
              ? null
              : () => Navigator.of(context).pop(
                  GlossaryTerm(
                    term: _term.text.trim(),
                    rendering: _rendering.text.trim(),
                    sourceLanguage: _sourceLanguage.text.trim(),
                    targetLanguage: _targetLanguage.text.trim(),
                  ),
                ),
          child: Text(strings.glossarySave),
        ),
      ],
    );
  }
}

class _GlossaryPasteDialog extends StatefulWidget {
  const _GlossaryPasteDialog({required this.enableIMEPersonalizedLearning});

  final bool enableIMEPersonalizedLearning;

  @override
  State<_GlossaryPasteDialog> createState() => _GlossaryPasteDialogState();
}

class _GlossaryPasteDialogState extends State<_GlossaryPasteDialog> {
  final _terms = TextEditingController();

  @override
  void dispose() {
    _terms.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final strings = AppLocalizations.of(context)!;
    final parsed = parseGlossaryTsv(_terms.text);
    return AlertDialog(
      title: Text(strings.glossaryPasteTitle),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TextField(
              enableIMEPersonalizedLearning:
                  widget.enableIMEPersonalizedLearning,
              key: const ValueKey('glossary-paste-input'),
              controller: _terms,
              autofocus: true,
              minLines: 5,
              maxLines: 10,
              onChanged: (_) => setState(() {}),
              decoration: InputDecoration(
                labelText: strings.glossaryPasteInput,
                hintText: strings.glossaryPasteHint,
              ),
            ),
            const SizedBox(height: 12),
            Text(strings.glossaryPasteSummary(parsed.terms.length)),
            if (parsed.invalidLines.isNotEmpty)
              Text(
                strings.glossaryPasteInvalid(parsed.invalidLines.length),
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
          ],
        ),
      ),
      actions: [
        TextButton(
          key: const ValueKey('glossary-paste-cancel'),
          onPressed: () => Navigator.of(context).pop(),
          child: Text(strings.glossaryCancel),
        ),
        FilledButton(
          key: const ValueKey('glossary-paste-add'),
          onPressed: parsed.terms.isEmpty
              ? null
              : () => Navigator.of(context).pop(parsed.terms),
          child: Text(strings.glossaryPasteAdd),
        ),
      ],
    );
  }
}
