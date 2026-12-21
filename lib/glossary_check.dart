import 'document_review_flags.dart' show maxStructureCheckLength;
import 'workspace.dart';

/// Glossary terms whose source form occurs in [sourceText] while their
/// preferred rendering is absent from [translationText].
///
/// An empty language on a term matches any direction; a non-empty one must
/// match the workspace side case-insensitively. Terms without a term or
/// without a rendering are not checked. Matching reads only the bounded
/// prefix shared with the structure check and never rewrites text; it is a
/// hint, not a translation-quality judgement.
List<GlossaryTerm> missingGlossaryRenderings(
  List<GlossaryTerm> glossary,
  String sourceText,
  String translationText, {
  required String sourceLanguage,
  required String targetLanguage,
}) {
  if (glossary.isEmpty) return const [];
  final source = _bounded(sourceText).toLowerCase();
  final translation = _bounded(translationText).toLowerCase();
  final workspaceSource = sourceLanguage.toLowerCase();
  final workspaceTarget = targetLanguage.toLowerCase();
  return [
    for (final term in glossary)
      if (term.term.isNotEmpty &&
          term.rendering.isNotEmpty &&
          _applies(term.sourceLanguage, workspaceSource) &&
          _applies(term.targetLanguage, workspaceTarget) &&
          source.contains(term.term.toLowerCase()) &&
          !translation.contains(term.rendering.toLowerCase()))
        term,
  ];
}

String _bounded(String text) => text.length <= maxStructureCheckLength
    ? text
    : text.substring(0, maxStructureCheckLength);

bool _applies(String termLanguage, String workspaceLanguage) =>
    termLanguage.isEmpty || termLanguage.toLowerCase() == workspaceLanguage;
