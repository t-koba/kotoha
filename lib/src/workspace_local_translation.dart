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
Future<List<String>?> _translateLocalChunks({
  required LocalTranslation translation,
  required ConsentStore consents,
  required ModelRegistry registry,
  required EphemeralModelAuthorization authorization,
  required PlanRequest request,
  required Iterable<TranslationChunk> chunks,
  required String sourceLanguage,
  required String targetLanguage,
  required List<PromptTerm> glossaryTerms,
  required String inputSnapshot,
  required void Function(AndroidLocalTranslationOperation?) onActive,
  required bool Function() isCancelled,
  required FutureOr<bool> Function() beforeDispatch,
}) async {
  final input = TranslationBatchInput(chunks);

  Future<List<String>?> translateBatch(TranslationBatchInput pending) async {
    if (!await beforeDispatch() || isCancelled()) return null;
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

  final translated = <String>[];
  while (input.hasNext) {
    final part = await translateBatch(input);
    if (part == null || isCancelled()) return null;
    translated.addAll(part);
  }
  return translated;
}

/// Translates one source document while preserving its verbatim outer spacing.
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
  required void Function(AndroidLocalTranslationOperation?) onActive,
  required bool Function() isCancelled,
  required FutureOr<bool> Function() beforeDispatch,
}) async {
  final content = translationContent(sourceText);
  final translated = await _translateLocalChunks(
    translation: translation,
    consents: consents,
    registry: registry,
    authorization: authorization,
    request: request,
    chunks: translationChunkParts(content.current),
    sourceLanguage: sourceLanguage,
    targetLanguage: targetLanguage,
    glossaryTerms: glossaryTerms,
    inputSnapshot: inputSnapshot,
    onActive: onActive,
    isCancelled: isCancelled,
    beforeDispatch: beforeDispatch,
  );
  if (translated == null || isCancelled()) return null;
  return '${content.stringBefore}${translated.join()}${content.stringAfter}';
}

/// Translates imported text-layer regions as one ordered batch, then restores
/// page and region boundaries without asking the model to generate markers.
Future<String?> _translatePdfDocument({
  required PdfDocumentLayout layout,
  required LocalTranslation translation,
  required ConsentStore consents,
  required ModelRegistry registry,
  required EphemeralModelAuthorization authorization,
  required PlanRequest request,
  required String sourceLanguage,
  required String targetLanguage,
  required List<PromptTerm> glossaryTerms,
  required String inputSnapshot,
  required void Function(AndroidLocalTranslationOperation?) onActive,
  required bool Function() isCancelled,
  required FutureOr<bool> Function() beforeDispatch,
}) async {
  final chunks = <TranslationChunk>[];
  final regionPartsByPage =
      <List<({String before, String after, int count})>>[];
  for (final page in layout.pages) {
    final regionParts = <({String before, String after, int count})>[];
    for (final region in page.regions) {
      final content = translationContent(region.text);
      final parts = translationChunkParts(content.current).toList();
      chunks.addAll(parts);
      regionParts.add((
        before: content.stringBefore,
        after: content.stringAfter,
        count: parts.length,
      ));
    }
    regionPartsByPage.add(regionParts);
  }

  final translatedChunks = await _translateLocalChunks(
    translation: translation,
    consents: consents,
    registry: registry,
    authorization: authorization,
    request: request,
    chunks: chunks,
    sourceLanguage: sourceLanguage,
    targetLanguage: targetLanguage,
    glossaryTerms: glossaryTerms,
    inputSnapshot: inputSnapshot,
    onActive: onActive,
    isCancelled: isCancelled,
    beforeDispatch: beforeDispatch,
  );
  if (translatedChunks == null || isCancelled()) return null;

  var chunkIndex = 0;
  final translatedRegionsByPage = <List<String>>[];
  for (final pageRegions in regionPartsByPage) {
    final translatedRegions = <String>[];
    for (final region in pageRegions) {
      final text = StringBuffer(region.before);
      for (var index = 0; index < region.count; index++) {
        text.write(translatedChunks[chunkIndex++]);
      }
      text.write(region.after);
      translatedRegions.add(text.toString());
    }
    translatedRegionsByPage.add(translatedRegions);
  }
  if (chunkIndex != translatedChunks.length) {
    throw StateError(
      'PDF translation region mapping did not consume all output',
    );
  }
  return layout.translatedText(translatedRegionsByPage);
}
