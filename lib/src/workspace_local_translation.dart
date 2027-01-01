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

/// Translates ordered text groups without exposing their structural markers
/// to the model, then restores each group's original boundaries.
Future<List<List<String>>?> _translateLocalTextGroups({
  required List<List<String>> sourceGroups,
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
  final partsByGroup = <List<({String before, String after, int count})>>[];
  for (final group in sourceGroups) {
    final groupParts = <({String before, String after, int count})>[];
    for (final source in group) {
      final content = translationContent(source);
      final parts = content.current.isEmpty
          ? const <TranslationChunk>[]
          : translationChunkParts(content.current).toList();
      chunks.addAll(parts);
      groupParts.add((
        before: content.stringBefore,
        after: content.stringAfter,
        count: parts.length,
      ));
    }
    partsByGroup.add(groupParts);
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
  final translatedGroups = <List<String>>[];
  for (final groupParts in partsByGroup) {
    final translatedGroup = <String>[];
    for (final part in groupParts) {
      final text = StringBuffer(part.before);
      for (var index = 0; index < part.count; index++) {
        text.write(translatedChunks[chunkIndex++]);
      }
      text.write(part.after);
      translatedGroup.add(text.toString());
    }
    translatedGroups.add(translatedGroup);
  }
  if (chunkIndex != translatedChunks.length) {
    throw StateError(
      'Translation text-group mapping did not consume all output',
    );
  }
  return translatedGroups;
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
  final translatedRegionsByPage = await _translateLocalTextGroups(
    sourceGroups: [
      for (final page in layout.pages)
        [for (final region in page.regions) region.text],
    ],
    translation: translation,
    consents: consents,
    registry: registry,
    authorization: authorization,
    request: request,
    sourceLanguage: sourceLanguage,
    targetLanguage: targetLanguage,
    glossaryTerms: glossaryTerms,
    inputSnapshot: inputSnapshot,
    onActive: onActive,
    isCancelled: isCancelled,
    beforeDispatch: beforeDispatch,
  );
  if (translatedRegionsByPage == null || isCancelled()) return null;
  return layout.translatedText(translatedRegionsByPage);
}

/// Translates only supported subtitle cue text, then restores source timing,
/// headers, identifiers and settings from the parsed document.
Future<String?> _translateSubtitleDocument({
  required SubtitleDocument subtitle,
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
  final translatedGroups = await _translateLocalTextGroups(
    sourceGroups: [
      [
        for (final cue in subtitle.cues)
          subtitle.format == SubtitleFormat.webVtt ? cue.webVttText : cue.text,
      ],
    ],
    translation: translation,
    consents: consents,
    registry: registry,
    authorization: authorization,
    request: request,
    sourceLanguage: sourceLanguage,
    targetLanguage: targetLanguage,
    glossaryTerms: glossaryTerms,
    inputSnapshot: inputSnapshot,
    onActive: onActive,
    isCancelled: isCancelled,
    beforeDispatch: beforeDispatch,
  );
  if (translatedGroups == null || isCancelled()) return null;
  return applySubtitleTranslation(subtitle, translatedGroups.single);
}
