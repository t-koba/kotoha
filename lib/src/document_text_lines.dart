/// Accumulates converted document blocks, keeping consecutive lines of one
/// group (list items, table rows) together without a blank line between them.
class DocumentTextLines {
  final List<String> _blocks = [];
  String? _lastGroup;

  void add(String text, {String? group}) {
    final value = text.trimRight();
    if (value.trim().isEmpty) return;
    if (_blocks.isNotEmpty && group != null && group == _lastGroup) {
      _blocks[_blocks.length - 1] = '${_blocks.last}\n$value';
    } else {
      _blocks.add(value);
    }
    _lastGroup = group;
  }

  /// Adds one table row: cells are tab-separated and consecutive rows of the
  /// same table stay together. A row with only empty cells is skipped.
  void addRow(List<String> cells) {
    if (cells.any((cell) => cell.isNotEmpty)) {
      add(cells.join('\t'), group: 'table');
    }
  }

  String get text => _blocks.isEmpty ? '' : '${_blocks.join('\n\n')}\n';
}
