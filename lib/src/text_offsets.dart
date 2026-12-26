/// Moves an in-range UTF-16 offset forward when it splits a surrogate pair.
/// Flutter accepts such offsets, but an edit caret must not bisect a scalar.
int scalarBoundaryAtOrAfter(String text, int offset) {
  final bounded = offset.clamp(0, text.length);
  if (bounded > 0 && bounded < text.length) {
    final previous = text.codeUnitAt(bounded - 1);
    final current = text.codeUnitAt(bounded);
    if (previous >= 0xD800 &&
        previous <= 0xDBFF &&
        current >= 0xDC00 &&
        current <= 0xDFFF) {
      return bounded + 1;
    }
  }
  return bounded;
}
