part of '../main.dart';

class _StoredModelsDialog extends StatefulWidget {
  const _StoredModelsDialog();

  @override
  State<_StoredModelsDialog> createState() => _StoredModelsDialogState();
}

class _StoredModelsDialogState extends State<_StoredModelsDialog> {
  String? _after;
  late Future<StoredModelPage> _page = AndroidPackageReader.listStored();

  void _list(String? after) {
    setState(() {
      _after = after;
      _page = AndroidPackageReader.listStored(afterManifestDigest: after);
    });
  }

  @override
  Widget build(BuildContext context) {
    final strings = AppLocalizations.of(context)!;
    return FutureBuilder<StoredModelPage>(
      future: _page,
      builder: (context, snapshot) {
        final page = snapshot.connectionState == ConnectionState.done
            ? snapshot.data
            : null;
        return AlertDialog(
          title: Text(strings.storedModelPackages),
          content: SizedBox(
            width: 480,
            child: page == null
                ? snapshot.hasError
                      ? Text(
                          snapshot.error is PlatformException &&
                                  (snapshot.error! as PlatformException).code ==
                                      AndroidPackageReader
                                          .unsupportedStoreFormatErrorCode
                              ? strings.modelStoredUnsupportedFormat
                              : strings.modelStoredListFailure,
                        )
                      : const LinearProgressIndicator()
                : page.items.isEmpty
                ? Text(
                    _after == null
                        ? strings.modelStoredEmpty
                        : strings.modelStoredEnd,
                  )
                : SizedBox(
                    height: 320,
                    child: ListView.separated(
                      key: ValueKey(_after),
                      shrinkWrap: true,
                      itemCount: page.items.length,
                      separatorBuilder: (_, _) => const Divider(),
                      itemBuilder: (context, index) {
                        final package = page.items[index];
                        return Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(package.modelId),
                            if (package.provenance ==
                                ModelPackageProvenance.userLocal)
                              Text(strings.modelUserLocalProvenance),
                            Text(
                              strings.modelManifestDigest(
                                package.manifestDigest,
                              ),
                            ),
                            Wrap(
                              children: [
                                TextButton(
                                  onPressed: () =>
                                      Navigator.pop(context, (package, false)),
                                  child: Text(strings.reviewStoredModel),
                                ),
                                TextButton(
                                  onPressed: () =>
                                      Navigator.pop(context, (package, true)),
                                  child: Text(strings.deleteStoredModel),
                                ),
                              ],
                            ),
                          ],
                        );
                      },
                    ),
                  ),
          ),
          actions: [
            if (_after != null)
              TextButton(
                onPressed: page != null || snapshot.hasError
                    ? () => _list(null)
                    : null,
                child: Text(strings.modelStoredFirstPage),
              ),
            if (page != null && page.hasMore && page.items.isNotEmpty)
              TextButton(
                onPressed: () => _list(page.items.last.manifestDigest),
                child: Text(strings.modelStoredNextPage),
              ),
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: Text(MaterialLocalizations.of(context).closeButtonLabel),
            ),
          ],
        );
      },
    );
  }
}

Future<bool> _confirmAction({
  required BuildContext context,
  required String key,
  required String title,
  required String description,
  required String confirm,
}) async =>
    await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        scrollable: true,
        title: Text(title),
        content: Text(description),
        actions: [
          TextButton(
            key: ValueKey('decline-$key'),
            onPressed: () => Navigator.pop(context, false),
            child: Text(MaterialLocalizations.of(context).cancelButtonLabel),
          ),
          FilledButton(
            key: ValueKey('confirm-$key'),
            onPressed: () => Navigator.pop(context, true),
            child: Text(confirm),
          ),
        ],
      ),
    ) ??
    false;
