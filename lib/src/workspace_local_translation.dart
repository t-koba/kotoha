part of '../main.dart';

String _newInputSnapshot(Random random) => List<String>.generate(
  32,
  (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
).join();

String _translationFailureNotice(AppLocalizations strings, String? code) =>
    switch (code) {
      'request_too_large' => strings.translateOnDeviceTooLong,
      'invalid_asset_reference' => strings.translateModelReadFailed,
      'resource_exhausted' => strings.translateResourcesExhausted,
      'output_incomplete' => strings.translateOutputIncomplete,
      _ => strings.translateOnDeviceFailed,
    };

/// Translates one in-memory source through the real [LocalTranslation] batch
/// path, retrying only chunks whose output was truncated or invalid. Returns
/// null when cancelled or refused before a dispatch, never a partial result.
Future<String?> _translateLocalText({
  required LocalTranslation translation,
  required ConsentStore consents,
  required ModelRegistry registry,
  required EphemeralModelAuthorization authorization,
  required PlanRequest request,
  required String sourceText,
  required String sourceLanguage,
  required String targetLanguage,
  required List<PromptTerm> glossaryTerms,
  required String inputSnapshot,
  required void Function(AndroidEvidenceTranslationOperation?) onActive,
  required bool Function() isCancelled,
  required bool Function() beforeDispatch,
}) async {
  final content = translationContent(sourceText);
  final input = TranslationBatchInput(translationChunkParts(content.current));

  Future<List<String>?> translateBatch(TranslationBatchInput pending) async {
    if (!beforeDispatch() || isCancelled()) return null;
    final batchJob = translation.translateBatch(
      consents: consents,
      registry: registry,
      authorization: authorization,
      request: request,
      now: DateTime.now().toUtc(),
      input: pending,
      inputSnapshot: inputSnapshot,
      glossary: glossaryTerms,
    );
    onActive(batchJob);
    final outputs = await batchJob.result;
    final parts = batchJob.chunks;
    if (outputs.length != parts.length) {
      throw StateError('Missing native translation output');
    }
    if (isCancelled()) return null;
    final retries = <TranslationChunk>[];
    for (var i = 0; i < parts.length; i++) {
      if (outputs[i] != null) continue;
      final halves = halvedChunk(parts[i]);
      if (halves == null) {
        throw PlatformException(code: 'output_incomplete');
      }
      retries.addAll(halves);
    }
    final children = <String>[];
    final retryInput = TranslationBatchInput(retries);
    while (retryInput.hasNext) {
      final next = await translateBatch(retryInput);
      if (next == null || isCancelled()) return null;
      children.addAll(next);
    }
    var child = 0;
    return [
      for (var i = 0; i < parts.length; i++)
        if (outputs[i] == null)
          children[child++] + children[child++]
        else
          outputs[i]! + parts[i].separatorAfter,
    ];
  }

  final buffer = StringBuffer(content.stringBefore);
  while (input.hasNext) {
    final part = await translateBatch(input);
    if (part == null || isCancelled()) return null;
    buffer.writeAll(part);
  }
  if (isCancelled()) return null;
  return (buffer..write(content.stringAfter)).toString();
}
