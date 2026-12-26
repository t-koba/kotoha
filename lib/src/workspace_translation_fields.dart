part of '../main.dart';

// A null baseline means the card has never contained text. A null generation
// means review is pending, even if a clear temporarily hides the reminder.
typedef _ReviewBaseline = ({int? generation, bool explicit});

// Unlike a saved draft, undo retains review history even for a cleared body.
final class _RemovedTranslation {
  _RemovedTranslation(this.index, _TranslationFields fields)
    : language = fields.languageText,
      body = fields.bodyText,
      baseline = fields._baseline;

  final int index;
  final String language;
  final String body;
  final _ReviewBaseline? baseline;
}

class _TranslationFields {
  _TranslationFields({
    required this.inputEnabled,
    required this.languageText,
    required this.bodyText,
    required this.sourceGeneration,
    required bool needsReview,
  }) : _baseline = bodyText.isEmpty && !needsReview
           ? null
           : (
               generation: needsReview ? null : sourceGeneration.value,
               explicit: bodyText.isNotEmpty && !needsReview,
             );

  _TranslationFields.restore(
    _RemovedTranslation removal, {
    required this.inputEnabled,
    required this.sourceGeneration,
  }) : languageText = removal.language,
       bodyText = removal.body,
       _baseline = removal.baseline;

  final ValueListenable<int> sourceGeneration;
  _ReviewBaseline? _baseline;
  bool get needsReview =>
      bodyText.isNotEmpty && _baseline?.generation != sourceGeneration.value;
  ManualTranslationDraft get draft => ManualTranslationDraft(
    targetLanguage: languageText,
    text: bodyText,
    needsReview: bodyText.isNotEmpty
        ? needsReview
        : _baseline != null && _baseline!.generation != sourceGeneration.value,
  );
  void applyGenerated(String result) {
    // Invalidate even a reviewed card regenerated with identical wording.
    _baseline = (generation: null, explicit: false);
    text.replaceText(result);
  }

  void markReviewed() =>
      _baseline = (generation: sourceGeneration.value, explicit: true);

  final bool Function() inputEnabled;
  String languageText;
  String bodyText;
  _DraftController? _language;
  _DraftController? _text;
  FocusNode? _textFocusNode;

  static int _materializedInstances = 0;

  bool _countedAsMaterialized = false;
  bool _isDisposed = false;

  bool get isDisposed => _isDisposed;

  void _recordMaterialization() {
    if (_countedAsMaterialized) return;
    _countedAsMaterialized = true;
    _materializedInstances++;
  }

  Iterable<_DraftController> get materializedControllers sync* {
    if (_language != null) yield language;
    if (_text != null) yield text;
  }

  _DraftController get language {
    _recordMaterialization();
    return _language ??= _DraftController(inputEnabled, text: languageText)
      ..addListener(() {
        final next = _language!.text;
        if (next == languageText) return;
        languageText = next;
        if (_baseline != null &&
            _baseline!.generation == sourceGeneration.value) {
          _baseline = (generation: null, explicit: false);
        }
      });
  }

  _DraftController get text {
    _recordMaterialization();
    return _text ??= _DraftController(inputEnabled, text: bodyText)
      ..addListener(() {
        final next = _text!.text;
        if (next == bodyText) return;
        bodyText = next;
        if (_baseline == null) {
          _baseline = (generation: sourceGeneration.value, explicit: false);
        } else if (_baseline!.explicit) {
          _baseline = (generation: null, explicit: false);
        }
      });
  }

  FocusNode get textFocusNode {
    _recordMaterialization();
    return _textFocusNode ??= FocusNode();
  }

  void dispose() {
    if (_isDisposed) return;
    _isDisposed = true;
    _language?.dispose();
    _text?.dispose();
    _textFocusNode?.dispose();
    if (_countedAsMaterialized) _materializedInstances--;
  }
}

int _debugTranslationCardBuildCount = 0;
int _debugReviewHintComputeCount = 0;

/// Number of review-hint computations in debug/test runs.
@visibleForTesting
int get debugReviewHintComputeCount => _debugReviewHintComputeCount;

/// Number of translation cards built by the lazy list in debug/test runs.
@visibleForTesting
int get debugTranslationCardBuildCount => _debugTranslationCardBuildCount;

/// Number of translation rows whose controllers or focus nodes exist.
///
/// Exposed only so a bounded widget regression can prove restore does not
/// eagerly materialize every off-screen editor.
@visibleForTesting
int get debugMaterializedTranslationFieldCount =>
    _TranslationFields._materializedInstances;

class _DraftController extends TextEditingController {
  _DraftController(this.inputEnabled, {super.text});

  final bool Function() inputEnabled;

  @override
  set value(TextEditingValue newValue) {
    if (inputEnabled()) super.value = newValue;
  }

  // File import is a programmatic replacement, not incoming user input.
  void replaceText(String text) {
    super.value = TextEditingValue(text: text);
  }
}
