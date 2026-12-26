/// Accumulates converted document blocks, keeping consecutive lines of one
/// group (list items, table rows) together without a blank line between them.
class DocumentTextLines {
  final _text = StringBuffer();
  String? _lastGroup;

  void add(String text, {String? group}) {
    final value = text.trimRight();
    if (value.trim().isEmpty) return;
    if (_text.isNotEmpty && (group == null || group != _lastGroup)) {
      _text.writeln();
    }
    _text.writeln(value);
    _lastGroup = group;
  }

  /// Adds one table row: cells are tab-separated and consecutive rows of the
  /// same table stay together. A row with only empty cells is skipped.
  void addRow(List<String> cells) {
    if (cells.any((cell) => cell.isNotEmpty)) {
      add(cells.join('\t'), group: 'table');
    }
  }

  String get text => _text.toString();
}
