import 'package:flutter/widgets.dart';

// Before the first lifecycle notification the binding can have no state.
bool get appResumed {
  final state = WidgetsBinding.instance.lifecycleState;
  return state == null || state == AppLifecycleState.resumed;
}

/// Reject late IME updates synchronously, even before the mask is painted.
class DraftController extends TextEditingController {
  DraftController({super.text});

  @override
  set value(TextEditingValue newValue) {
    if (appResumed) super.value = newValue;
  }

  // File import is a programmatic replacement, not incoming user input.
  void replaceText(String text) {
    super.value = TextEditingValue(text: text);
  }
}
