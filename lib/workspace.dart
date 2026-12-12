import 'dart:collection';

/// Lazily converts translations for [TextWorkspaceDraft.toJson].
/// JSON encoders iterate lists by index, so each card map exists only while
/// its bytes are written.
class _TranslationJsonList extends ListBase<Map<String, Object>> {
  _TranslationJsonList(this._translations);

  final List<ManualTranslationDraft> _translations;

  @override
  int get length => _translations.length;

  @override
  set length(int _) => throw UnsupportedError('Read-only translation view.');

  @override
  Map<String, Object> operator [](int index) => _translations[index].toJson();

  @override
  void operator []=(int index, Map<String, Object> value) =>
      throw UnsupportedError('Read-only translation view.');
}

/// A manually edited translation. It is never presented as generated output.
class ManualTranslationDraft {
  const ManualTranslationDraft({
    required this.targetLanguage,
    required this.text,
    this.needsReview = false,
  });

  factory ManualTranslationDraft.empty() =>
      const ManualTranslationDraft(targetLanguage: '', text: '');

  final String targetLanguage;
  final String text;

  /// Pending reminder only. Explicit approval of unchanged wording belongs
  /// to the live editor, not the workspace format.
  final bool needsReview;

  ManualTranslationDraft copyWith({
    String? targetLanguage,
    String? text,
    bool? needsReview,
  }) => ManualTranslationDraft(
    targetLanguage: targetLanguage ?? this.targetLanguage,
    text: text ?? this.text,
    needsReview: needsReview ?? this.needsReview,
  );

  Map<String, Object> toJson() => {
    'target_language': targetLanguage,
    'text': text,
    'needs_review': needsReview,
  };

  factory ManualTranslationDraft.fromJson(
    Object? value, {
    bool legacy = false,
  }) {
    if (value is! Map<String, dynamic> ||
        value.length != (legacy ? 2 : 3) ||
        (!legacy && value['needs_review'] is! bool) ||
        value['target_language'] is! String ||
        value['text'] is! String) {
      throw const FormatException('Invalid manual translation draft.');
    }
    final text = value['text'] as String;
    return ManualTranslationDraft(
      targetLanguage: value['target_language'] as String,
      text: text,
      needsReview: legacy ? text.isNotEmpty : value['needs_review'] as bool,
    );
  }
}

/// The editable, model-independent text workspace; every translation is manual.
/// Copies each manual translation into a plain record at construction, so
/// later caller-side changes cannot alter this workspace's serialized content.
class TextWorkspaceDraft {
  TextWorkspaceDraft({
    required this.sourceLanguage,
    required this.sourceText,
    required List<ManualTranslationDraft> translations,
  }) : translations = List.unmodifiable(
         translations.map(
           (translation) => ManualTranslationDraft(
             targetLanguage: translation.targetLanguage,
             text: translation.text,
             needsReview: translation.needsReview,
           ),
         ),
       ) {
    if (this.translations.isEmpty) {
      throw ArgumentError.value(
        translations,
        'translations',
        'Must not be empty.',
      );
    }
  }

  factory TextWorkspaceDraft.empty() => TextWorkspaceDraft(
    sourceLanguage: '',
    sourceText: '',
    translations: [ManualTranslationDraft.empty()],
  );

  static const int currentFormatVersion = 2;

  final String sourceLanguage;
  final String sourceText;
  final List<ManualTranslationDraft> translations;

  TextWorkspaceDraft copyWith({
    String? sourceLanguage,
    String? sourceText,
    List<ManualTranslationDraft>? translations,
  }) => TextWorkspaceDraft(
    sourceLanguage: sourceLanguage ?? this.sourceLanguage,
    sourceText: sourceText ?? this.sourceText,
    translations: translations ?? this.translations,
  );

  /// The `translations` value converts each card only when read, so a
  /// streaming encoder can stop before later cards are converted. It is a
  /// single-use view of this immutable draft, not a copy.
  Map<String, Object> toJson() => {
    'format_version': currentFormatVersion,
    'source_language': sourceLanguage,
    'source_text': sourceText,
    'translations': _TranslationJsonList(translations),
  };

  factory TextWorkspaceDraft.fromJson(Object? value) {
    if (value is! Map<String, dynamic> ||
        value.keys.toSet().difference({
          'format_version',
          'source_language',
          'source_text',
          'translations',
        }).isNotEmpty ||
        value.keys.toSet().length != 4 ||
        value['format_version'] is! int ||
        (value['format_version'] != 1 &&
            value['format_version'] != currentFormatVersion) ||
        value['source_language'] is! String ||
        value['source_text'] is! String ||
        value['translations'] is! List) {
      throw const FormatException('Invalid text workspace draft.');
    }

    final translations = (value['translations'] as List)
        .map(
          (entry) => ManualTranslationDraft.fromJson(
            entry,
            legacy: value['format_version'] == 1,
          ),
        )
        .toList(growable: false);
    if (translations.isEmpty) {
      throw const FormatException(
        'A workspace needs at least one translation.',
      );
    }
    return TextWorkspaceDraft(
      sourceLanguage: value['source_language'] as String,
      sourceText: value['source_text'] as String,
      translations: translations,
    );
  }
}
