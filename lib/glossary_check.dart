import 'document_review_flags.dart' show maxStructureCheckLength;
import 'language_roles.dart';
import 'workspace.dart';

/// Source matches shared by all translation cards. Both sides use literal
/// lowercase substring matching within the structure-check prefix. Language
/// changes affect applicability, not which terms occur in the source.
final class GlossaryInventory {
  GlossaryInventory._(this._terms);
  final List<GlossaryTerm> _terms;

  factory GlossaryInventory.fromSource(
    List<GlossaryTerm> glossary,
    String text,
  ) {
    if (glossary.isEmpty) return GlossaryInventory._(const []);
    final source = _bounded(text).toLowerCase();
    return GlossaryInventory._([
      for (final term in glossary)
        if (term.term.isNotEmpty &&
            term.rendering.isNotEmpty &&
            source.contains(term.term.toLowerCase()))
          term,
    ]);
  }

  List<GlossaryTerm> missingFrom(
    String text, {
    required String sourceLanguage,
    required String targetLanguage,
  }) {
    if (_terms.isEmpty) return const [];
    final translation = _bounded(text).toLowerCase();
    return [
      for (final term in _terms)
        if (glossaryTermApplies(term.sourceLanguage, sourceLanguage) &&
            glossaryTermApplies(term.targetLanguage, targetLanguage) &&
            !translation.contains(term.rendering.toLowerCase()))
          term,
    ];
  }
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
