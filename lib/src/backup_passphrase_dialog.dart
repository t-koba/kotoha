part of '../main.dart';

class _BackupPassphraseDialog extends StatefulWidget {
  const _BackupPassphraseDialog();

  @override
  State<_BackupPassphraseDialog> createState() =>
      _BackupPassphraseDialogState();
}

class _BackupPassphraseDialogState extends State<_BackupPassphraseDialog> {
  late final TextEditingController _controller = TextEditingController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final strings = AppLocalizations.of(context)!;
    return AlertDialog(
      title: Text(strings.backupPassphraseTitle),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(strings.backupPassphraseQuestion),
          const SizedBox(height: 12),
          Semantics(
            identifier: 'backup-passphrase-field',
            child: TextField(
              key: const ValueKey('backup-passphrase-field'),
              controller: _controller,
              obscureText: true,
              enableIMEPersonalizedLearning: false,
              autocorrect: false,
              enableSuggestions: false,
              decoration: InputDecoration(
                labelText: strings.backupPassphraseLabel,
                border: const OutlineInputBorder(),
              ),
            ),
          ),
        ],
      ),
      actions: [
        TextButton(
          key: const ValueKey('backup-passphrase-cancel'),
          onPressed: () => Navigator.pop(context),
          child: Text(strings.cancelImport),
        ),
        TextButton(
          key: const ValueKey('backup-passphrase-confirm'),
          onPressed: () => Navigator.pop(context, _controller.text),
          child: Text(strings.backupPassphraseConfirm),
        ),
      ],
    );
  }
}
