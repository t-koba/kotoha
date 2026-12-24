import 'document_review_flags.dart' show maxStructureCheckLength;
import 'language_roles.dart';
import 'workspace.dart';

/// Glossary terms whose source form occurs in [sourceText] while their
/// preferred rendering is absent from [translationText].
///
/// An empty language on a term matches any direction; a non-empty one must
/// match the workspace side case-insensitively. Terms without a term or
/// without a rendering are not checked. Matching reads only the bounded
/// prefix shared with the structure check and never rewrites text; it is a
/// hint, not a translation-quality judgement. Applicability is the shared
/// [glossaryTermApplies] predicate, so the hint and prompt selection agree.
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
  return [
    for (final term in glossary)
      if (term.term.isNotEmpty &&
          term.rendering.isNotEmpty &&
          glossaryTermApplies(term.sourceLanguage, sourceLanguage) &&
          glossaryTermApplies(term.targetLanguage, targetLanguage) &&
          source.contains(term.term.toLowerCase()) &&
          !translation.contains(term.rendering.toLowerCase()))
        term,
  ];
}

String _bounded(String text) => text.length <= maxStructureCheckLength
    ? text
    : text.substring(0, maxStructureCheckLength);

/// Whether a term declared for [declaredLanguage] applies to a workspace
/// side tagged [language]. This is the one glossary-applicability rule for
/// the review hint and for prompt selection: a blank declared language
/// applies to every direction; otherwise the primary languages must match
/// and script subtags must not conflict (either side omitting a script is
/// compatible, so `de` covers `de-AT` and `zh` covers `zh-Hant`, while
/// `zh-Hans` excludes `zh-Hant`). Region is ignored. An unparseable
/// declared tag never applies, and an unparseable requested tag matches
/// only a blank declaration.
bool glossaryTermApplies(String declaredLanguage, String language) {
  if (declaredLanguage.trim().isEmpty) return true;
  final declared = LanguageTag.parse(declaredLanguage);
  final requested = LanguageTag.parse(language);
  if (declared == null || requested == null) return false;
  if (declared.language != requested.language) return false;
  final declaredScript = declared.script;
  final requestedScript = requested.script;
  return declaredScript == null ||
      requestedScript == null ||
      declaredScript == requestedScript;
}
