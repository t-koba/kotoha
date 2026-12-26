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
    late final contains = _matcher(text, glossary.length);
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
    late final contains = _matcher(text, _terms.length);
    return [
      for (final term in _terms)
        if (glossaryTermApplies(term.sourceLanguage, sourceLanguage) &&
            glossaryTermApplies(term.targetLanguage, targetLanguage) &&
            !contains(term.rendering))
          term,
    ];
  }
}

/// Index only the bounded review prefix, never the whole glossary. For a
/// handful of terms direct searches cost less than building position lists
/// (roughly five full scans on the Dart VM). Both paths match literally.
bool Function(String) _matcher(String text, int termCount) {
  final prefix = text.length <= maxStructureCheckLength
      ? text
      : text.substring(0, maxStructureCheckLength);
  final folded = prefix.toLowerCase();
  if (termCount <= 5) return (term) => folded.contains(term.toLowerCase());

  final positions = <int, List<int>>{};
  for (var i = 0; i < folded.length; i++) {
    (positions[folded.codeUnitAt(i)] ??= []).add(i);
  }
  return (term) {
    final word = term.toLowerCase();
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
