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
  });

  final List<GlossaryTerm> terms;
  final bool enabled;
  final VoidCallback onAdd;
  final ValueChanged<int> onEdit;
  final ValueChanged<int> onDelete;

  @override
  Widget build(BuildContext context) {
    final strings = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(strings.glossaryTitle, style: theme.textTheme.titleLarge),
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            key: const ValueKey('glossary-add'),
            onPressed: enabled ? onAdd : null,
            icon: const Icon(Icons.playlist_add_outlined),
            label: Text(strings.glossaryAdd),
          ),
        ),
        if (terms.isEmpty)
          Text(strings.glossaryEmpty)
        else
          for (var index = 0; index < terms.length; index++)
            _termTile(context, index),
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

/// Edits one glossary term. Returns null when the user cancels.
Future<GlossaryTerm?> _showGlossaryTermDialog(
  BuildContext context, {
  required GlossaryTerm initial,
  required String defaultSourceLanguage,
}) => showDialog<GlossaryTerm>(
  context: context,
  builder: (_) => _GlossaryTermDialog(
    initial: initial,
    defaultSourceLanguage: defaultSourceLanguage,
  ),
);

class _GlossaryTermDialog extends StatefulWidget {
  const _GlossaryTermDialog({
    required this.initial,
    required this.defaultSourceLanguage,
  });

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
              key: const ValueKey('glossary-term-input'),
              controller: _term,
              autofocus: true,
              onChanged: (_) => setState(() {}),
              decoration: InputDecoration(labelText: strings.glossaryTerm),
            ),
            TextField(
              key: const ValueKey('glossary-rendering-input'),
              controller: _rendering,
              decoration: InputDecoration(labelText: strings.glossaryRendering),
            ),
            TextField(
              key: const ValueKey('glossary-source-language-input'),
              controller: _sourceLanguage,
              decoration: InputDecoration(
                labelText: strings.sourceLanguage,
                hintText: strings.sourceLanguageHint,
              ),
            ),
            TextField(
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
