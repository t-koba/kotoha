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
    late final contains = _reviewMatcher(text, glossary.length);
    return GlossaryInventory._([
      for (final term in glossary)
        if (term.term.isNotEmpty &&
            term.rendering.isNotEmpty &&
            contains(term.term))
          term,
    ]);
  }

  List<GlossaryTerm> missingFrom(
    String text, {
    required String sourceLanguage,
    required String targetLanguage,
  }) {
    if (_terms.isEmpty) return const [];
    late final contains = _reviewMatcher(text, _terms.length);
    return [
      for (final term in _terms)
        if (glossaryTermApplies(term.sourceLanguage, sourceLanguage) &&
            glossaryTermApplies(term.targetLanguage, targetLanguage) &&
            !contains(term.rendering))
          term,
    ];
  }
}

bool Function(String) _reviewMatcher(String text, int termCount) {
  final prefix = text.length <= maxStructureCheckLength
      ? text
      : text.substring(0, maxStructureCheckLength);
  final contains = glossaryMatcher(prefix, termCount);
  return (term) => contains(term.toLowerCase());
}

/// Match lowercase glossary words literally in a review prefix or prompt
/// chunk. Index only that bounded text, never the glossary. Callers can fold
/// words once across many chunks. For a handful of terms direct searches
/// cost less than building position lists (roughly five scans on the Dart VM).
bool Function(String) glossaryMatcher(String text, int termCount) {
  final folded = text.toLowerCase();
  if (termCount <= 5) return folded.contains;

  final positions = <int, List<int>>{};
  for (var i = 0; i < folded.length; i++) {
    (positions[folded.codeUnitAt(i)] ??= []).add(i);
  }
  return (word) {
    if (word.isEmpty) return true;
    if (word.length > folded.length) return false;
    // Every match must contain even the rarest code unit at its exact offset.
    // Check the full substring there, including overlaps and surrogate pairs.
    List<int>? candidates;
    var offset = 0;
    for (var i = 0; i < word.length; i++) {
      final hits = positions[word.codeUnitAt(i)];
      if (hits == null) return false;
      if (candidates == null || hits.length < candidates.length) {
        candidates = hits;
        offset = i;
      }
    }
    for (final hit in candidates!) {
      if (hit >= offset && folded.startsWith(word, hit - offset)) return true;
    }
    return false;
  };
}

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
