part of '../main.dart';

/// Read-only presentation of a verified model package's declared terms.
///
/// Kept apart from the model-management state machine: it renders what
/// [VerifiedTerms] declares and reports the user's accept/decline choice.
class _ModelTermsReviewDialog extends StatelessWidget {
  const _ModelTermsReviewDialog({
    required this.review,
    required this.inspectOnly,
    required this.onShowCoveredFiles,
  });

  final VerifiedTerms review;
  final bool inspectOnly;
  final Future<void> Function(BuildContext, TermsDocument) onShowCoveredFiles;

  @override
  Widget build(BuildContext context) {
    final strings = AppLocalizations.of(context)!;
    return AlertDialog(
      scrollable: true,
      title: Text(strings.modelTermsTitle(review.modelName)),
      content: SizedBox(
        width: 560,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(strings.modelRuntimeDisabled),
            const SizedBox(height: 8),
            Text(strings.modelPackageId(review.modelId)),
            const SizedBox(height: 4),
            Text(
              review.provenance == ModelPackageProvenance.deploymentSigned
                  ? strings.modelIntegrityOnly
                  : strings.modelUserLocalProvenance,
            ),
            const SizedBox(height: 8),
            if (review.provenance == ModelPackageProvenance.deploymentSigned)
              Text(strings.modelDeclaredPublisher(review.publisher))
            else
              Text(strings.modelLocalDeclaredPublisher(review.publisher)),
            if (review.capabilities.adapterId.isNotEmpty) ...[
              const SizedBox(height: 4),
              Text(
                strings.modelDeclaredExecutor(
                  review.capabilities.engineId,
                  review.capabilities.adapterId,
                ),
              ),
            ],
            const SizedBox(height: 8),
            Text(strings.modelAllTermsVerified(review.verifiedTermsFileCount)),
            if (review.provenance == ModelPackageProvenance.userLocal) ...[
              const SizedBox(height: 8),
              Text(strings.modelLocalResourceLimitations),
              const SizedBox(height: 8),
              Text(
                strings.modelLocalFilesTitle,
                style: Theme.of(context).textTheme.titleSmall,
              ),
              for (final file in review.allDeclaredFiles)
                SelectableText(
                  strings.modelLocalFileBinding(
                    file.path,
                    file.sizeBytes,
                    file.sha256,
                  ),
                ),
            ],
            if (review.capabilities.tasks.isNotEmpty) ...[
              const SizedBox(height: 12),
              Text(
                strings.modelDeclaredCapabilitiesTitle,
                style: Theme.of(context).textTheme.titleMedium,
              ),
              Text(strings.modelDeclaredCapabilitiesNote),
              for (final task in review.capabilities.tasks) ...[
                const SizedBox(height: 4),
                Text(strings.modelDeclaredCapability(task.id)),
                if (task.inputTypes.isNotEmpty || task.outputTypes.isNotEmpty)
                  Text(
                    strings.modelDeclaredTaskTypes(
                      task.inputTypes.join(', '),
                      task.outputTypes.join(', '),
                    ),
                  ),
                if (task.sourceLanguages.isNotEmpty ||
                    task.targetLanguages.isNotEmpty)
                  Text(
                    strings.modelDeclaredTaskLanguages(
                      task.sourceLanguages.join(', '),
                      task.targetLanguages.join(', '),
                    ),
                  ),
                if (task.scripts.isNotEmpty)
                  Text(
                    strings.modelDeclaredTaskScripts(task.scripts.join(', ')),
                  ),
                for (final route in task.routes) ...[
                  const SizedBox(height: 4),
                  Text(switch (route.evidence) {
                    DeclaredRouteEvidence.provider =>
                      strings.modelDeclaredRouteProvider(
                        route.source,
                        route.target,
                      ),
                    DeclaredRouteEvidence.evaluation =>
                      strings.modelDeclaredRouteEvaluation(
                        route.source,
                        route.target,
                      ),
                    DeclaredRouteEvidence.user =>
                      strings.modelDeclaredRouteUser(
                        route.source,
                        route.target,
                      ),
                  }),
                ],
              ],
            ],
            const SizedBox(height: 12),
            Text(
              strings.modelDeclaredResourcesTitle,
              style: Theme.of(context).textTheme.titleMedium,
            ),
            Text(strings.modelDeclaredResourcesNote),
            const SizedBox(height: 4),
            Text(
              strings.modelDeclaredStorageBytes(
                review.capabilities.resources.storageBytes,
              ),
            ),
            Text(
              strings.modelDeclaredPeakHostBytes(
                review.capabilities.resources.peakHostBytes,
              ),
            ),
            Text(
              strings.modelDeclaredPeakAcceleratorBytes(
                review.capabilities.resources.peakAcceleratorBytes,
              ),
            ),
            Text(
              review.capabilities.resources.basis == 'measured'
                  ? strings.modelDeclaredResourcesBasisMeasured
                  : strings.modelDeclaredResourcesBasisDeclared,
            ),
            for (final document in review.documents) ...[
              const SizedBox(height: 12),
              Text(document.id, style: Theme.of(context).textTheme.titleMedium),
              TextButton(
                onPressed: () => onShowCoveredFiles(context, document),
                child: Text(
                  strings.modelCoveredFiles(
                    document.id,
                    document.coveredFiles.length,
                  ),
                ),
              ),
              SelectableText(document.text),
              if (document.usageRequirements.isNotEmpty) ...[
                Text(strings.modelUsageRequirements),
                for (final value in document.usageRequirements)
                  Text('• $value'),
              ],
              if (document.attributions.isNotEmpty) ...[
                Text(strings.modelAttributions),
                for (final value in document.attributions) Text('• $value'),
              ],
            ],
          ],
        ),
      ),
      actions: inspectOnly
          ? [
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: Text(MaterialLocalizations.of(context).closeButtonLabel),
              ),
            ]
          : [
              TextButton(
                key: const ValueKey('decline-model-terms'),
                onPressed: () => Navigator.pop(context, false),
                child: Text(strings.modelDecline),
              ),
              FilledButton(
                key: const ValueKey('accept-model-terms'),
                onPressed: () => Navigator.pop(context, true),
                child: Text(strings.modelAccept),
              ),
            ],
    );
  }
}

/// Lists the paths a terms document covers, one literal path per row.
class _CoveredFilesDialog extends StatelessWidget {
  const _CoveredFilesDialog({required this.document});

  final TermsDocument document;

  @override
  Widget build(BuildContext context) {
    final title = AppLocalizations.of(context)!
        .modelCoveredFilesTitle(document.id);
    return Dialog(
      child: SizedBox(
        width: 560,
        child: Column(
          children: [
            Expanded(
              child: ListView.builder(
                padding: const EdgeInsets.all(20),
                itemCount: document.coveredFiles.length + 1,
                itemBuilder: (context, index) {
                  if (index == 0) {
                    return Semantics(
                      namesRoute: true,
                      header: true,
                      child: Text(
                        title,
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                    );
                  }
                  // Quotes cannot occur in validated paths. Keep spaces and
                  // punctuation literal and each path in its own row.
                  return Padding(
                    padding: const EdgeInsets.only(top: 12),
                    child: Text(
                      '"${document.coveredFiles[index - 1]}"',
                      textDirection: TextDirection.ltr,
                      style: const TextStyle(fontFamily: 'monospace'),
                    ),
                  );
                },
              ),
            ),
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: Text(MaterialLocalizations.of(context).closeButtonLabel),
            ),
          ],
        ),
      ),
    );
  }
}
