import 'dart:convert';

import 'package:flutter/foundation.dart' show visibleForTesting;

/// Validation errors carry a fixed placeholder instead of the rejected caller
/// value: translated drafts and JSON documents may contain private text.
const String _rejectedValue = '<rejected>';

/// A translatable string value in a JSON source document.
///
/// [start] and [end] are UTF-16 offsets into the original source and cover
/// only the raw content between the value's double quotes ([end] exclusive).
/// Object keys are never segments; ids follow source order from zero.
class JsonStringSegment {
  const JsonStringSegment({
    required this.id,
    required String path,
    required this.value,
    required this.start,
    required this.end,
  }) : _path = null,
       // Retain the public parameter name while storing a separate lazy label.
       // ignore: prefer_initializing_formals
       _providedPath = path;

  JsonStringSegment._parsed(
    this._path, {
    required this.id,
    required this.value,
    required this.start,
    required this.end,
  }) : _providedPath = null;

  final int id;
  final _Path? _path;
  final String? _providedPath;
  final String value;
  final int start;
  final int end;

  String get path => _providedPath ?? _path!.label;

  /// Opaque identity of the shared prefix retained by parsed sibling paths.
  @visibleForTesting
  Object? get sharedPathPrefixIdentity => _path?.parent;
}

/// Source-ordered string values of a JSON document and a raw-range rewriter.
///
/// [values] is a frozen snapshot of the scanner's segments.
class JsonStringSegments {
  JsonStringSegments(String source, List<JsonStringSegment> values)
    : this._trusted(source, _validated(source, values));

  /// Enforces the scanner's identity and raw-range contract on every accepted
  /// segment set, including sets supplied directly to the public constructor.
  static List<JsonStringSegment> _validated(
    String source,
    List<JsonStringSegment> supplied,
  ) {
    // Only the parser may assign value ranges. Recomputing them here rejects a
    // forged range that happens to point at a key or another string.
    late final List<JsonStringSegment> expected;
    try {
      jsonDecode(source);
      expected = _JsonScanner(source).scan();
    } on FormatException {
      throw ArgumentError.value(_rejectedValue, 'source', 'must be valid JSON');
    }
    if (supplied.length != expected.length) {
      throw ArgumentError.value(
        _rejectedValue,
        'segments',
        'segment set does not match source',
      );
    }
    for (var index = 0; index < expected.length; index++) {
      final segment = supplied[index];
      final actual = expected[index];
      if (segment.id != actual.id ||
          segment.path != actual.path ||
          segment.value != actual.value ||
          segment.start != actual.start ||
          segment.end != actual.end) {
        throw ArgumentError.value(
          _rejectedValue,
          'segments',
          'segment does not match its source value',
        );
      }
    }
    // Retain the scanner's immutable values, not the caller's mutable objects
    // or their rendered labels.
    return expected;
  }

  JsonStringSegments._trusted(this.source, List<JsonStringSegment> values)
    : values = List<JsonStringSegment>.unmodifiable(values);

  final String source;

  /// Frozen, source-ordered string values and their raw ranges.
  final List<JsonStringSegment> values;

  /// Whether both documents have the same ordered paths and decoded values,
  /// regardless of raw ranges or spelling. Does not render path labels.
  bool hasSameIdentities(JsonStringSegments other) {
    if (values.length != other.values.length) return false;
    final compared = <(_Path, _Path)>{};
    for (var index = 0; index < values.length; index++) {
      final left = values[index];
      final right = other.values[index];
      if (left.value != right.value) return false;

      // Both lists contain only scanner-owned segments. Stop at a prefix
      // already compared for a sibling instead of walking it again.
      _Path? a = left._path!;
      _Path? b = right._path!;
      while (!identical(a, b)) {
        if (a == null || b == null) return false;
        if (!compared.add((a, b))) break;
        if (a.component != b.component) return false;
        a = a.parent;
        b = b.parent;
      }
    }
    return true;
  }

  /// Replaces the raw inner content of each segment named by [translations].
  ///
  /// Every other code unit of [source] is preserved verbatim. Unknown ids and
  /// non-string translations are rejected; the rewritten text is validated
  /// with [jsonDecode] before it is returned.
  String apply(Map<int, String> translations) {
    if (translations.isEmpty) return source;

    final edits = <int, String>{};
    for (final entry in translations.entries) {
      final Object id = entry.key;
      final Object replacement = entry.value;
      if (id is! int || id < 0 || id >= values.length) {
        throw ArgumentError.value(
          _rejectedValue,
          'translation id',
          'unknown segment id',
        );
      }
      if (replacement is! String) {
        throw ArgumentError.value(
          _rejectedValue,
          'translation',
          'must be a String',
        );
      }
      edits[id] = replacement;
    }

    final buffer = StringBuffer();
    var cursor = 0;
    for (final segment in values) {
      final replacement = edits[segment.id];
      if (replacement == null) continue;
      buffer.write(source.substring(cursor, segment.start));
      final encoded = jsonEncode(replacement);
      buffer.write(encoded.substring(1, encoded.length - 1));
      cursor = segment.end;
    }
    buffer.write(source.substring(cursor));

    final result = buffer.toString();
    try {
      jsonDecode(result);
    } on FormatException catch (error) {
      throw StateError('Rewriting produced invalid JSON: ${error.message}');
    }
    return result;
  }
}

/// Validates [source] as JSON, then locates its string values without
/// re-serializing any part of the document.
///
/// When [maxValues] is supplied, scanning stops after emitting one more value
/// than the budget so a caller with a row limit can classify an oversized
/// document without building paths for the rest. Syntax validation always
/// applies to the complete source first.
JsonStringSegments parseJsonStringSegments(String source, {int? maxValues}) {
  if (maxValues != null && maxValues < 0) {
    throw ArgumentError.value(
      _rejectedValue,
      'maxValues',
      'value budget must be non-negative',
    );
  }
  try {
    jsonDecode(source);
  } on FormatException {
    // dart:convert's exception carries the rejected document; never expose it.
    throw const FormatException('Invalid JSON source.');
  }
  return JsonStringSegments._trusted(
    source,
    _JsonScanner(source, maxValues: maxValues).scan(),
  );
}

final RegExp _simpleKey = RegExp(r'^[A-Za-z_$][A-Za-z0-9_$]*$');

String _pathComponent(String key) =>
    _simpleKey.hasMatch(key) ? '.$key' : '[${jsonEncode(key)}]';

/// One component in a shared JSON path ancestry. Parsed segments retain these
/// nodes instead of a flattened label; sibling values therefore share the
/// unchanged prefix, and a full label is rendered only when requested.
class _Path {
  const _Path(this.parent, this.component);

  static const root = _Path(null, r'$');

  final _Path? parent;
  final String component;

  // Render iteratively for deep documents, without retaining the label.
  String get label {
    final components = <String>[];
    for (_Path? node = this; node != null; node = node.parent) {
      components.add(node.component);
    }
    return components.reversed.join();
  }
}

enum _FrameKind { object, array }

class _Frame {
  _Frame.object() : kind = _FrameKind.object, index = 0;
  _Frame.array() : kind = _FrameKind.array, index = 0;

  final _FrameKind kind;
  int index;
}

/// Iterative traversal over already-validated JSON, tracking raw offsets.
///
/// Containers live on an explicit stack so deeply nested but bounded documents
/// cannot exhaust the Dart call stack. A string value keeps only its path leaf;
/// siblings reference the same ancestry.
class _JsonScanner {
  _JsonScanner(this.source, {this.maxValues});

  final String source;

  /// Optional advisory budget. The scan stops as soon as it has emitted one
  /// more value than this, so a caller with a display row limit can classify
  /// an oversized document without building paths for every remaining value.
  /// The extra value is deliberate: it makes the limit observable without a
  /// second parser. Syntax validation still happens before scanning.
  final int? maxValues;
  final List<JsonStringSegment> _segments = <JsonStringSegment>[];
  final List<_Frame> _stack = <_Frame>[];
  _Path _path = _Path.root;
  int _at = 0;

  List<JsonStringSegment> scan() {
    final budget = maxValues;
    var expectingValue = true;
    while (true) {
      if (expectingValue) {
        _space();
        if (_at >= source.length) throw _bad('expected value');
        final unit = source.codeUnitAt(_at);
        if (unit == 0x22) {
          _emitString();
          expectingValue = false;
          if (budget != null && _segments.length > budget) {
            return _segments;
          }
        } else if (unit == 0x7B) {
          _at++;
          _space();
          if (_take(0x7D)) {
            expectingValue = false;
          } else {
            _stack.add(_Frame.object());
            _readObjectKey();
          }
        } else if (unit == 0x5B) {
          _at++;
          _space();
          if (_take(0x5D)) {
            expectingValue = false;
          } else {
            _stack.add(_Frame.array());
            _path = _Path(_path, '[0]');
          }
        } else if (_literal('true') || _literal('false') || _literal('null')) {
          expectingValue = false;
        } else {
          _number();
          expectingValue = false;
        }
        continue;
      }

      if (_stack.isEmpty) break;
      final frame = _stack.last;
      _space();
      if (_take(0x2C)) {
        _path = _path.parent!;
        if (frame.kind == _FrameKind.object) {
          _readObjectKey();
        } else {
          frame.index++;
          _path = _Path(_path, '[${frame.index}]');
        }
        expectingValue = true;
        continue;
      }
      final closing = frame.kind == _FrameKind.object ? 0x7D : 0x5D;
      if (_take(closing)) {
        _stack.removeLast();
        _path = _path.parent!;
        continue;
      }
      throw _bad(
        frame.kind == _FrameKind.object
            ? 'expected comma or closing brace'
            : 'expected comma or closing bracket',
      );
    }

    _space();
    if (_at != source.length) throw _bad('trailing content');
    return _segments;
  }

  FormatException _bad(String reason) =>
      FormatException('$reason at offset $_at');

  bool _take(int codeUnit) {
    if (_at >= source.length || source.codeUnitAt(_at) != codeUnit) {
      return false;
    }
    _at++;
    return true;
  }

  void _space() {
    while (_at < source.length) {
      final unit = source.codeUnitAt(_at);
      if (unit != 0x20 && unit != 0x09 && unit != 0x0A && unit != 0x0D) break;
      _at++;
    }
  }

  bool _literal(String word) {
    if (!source.startsWith(word, _at)) return false;
    _at += word.length;
    return true;
  }

  void _number() {
    final start = _at;
    while (_at < source.length) {
      final unit = source.codeUnitAt(_at);
      final digit = unit >= 0x30 && unit <= 0x39;
      if (!digit &&
          unit != 0x2D &&
          unit != 0x2B &&
          unit != 0x2E &&
          unit != 0x65 &&
          unit != 0x45) {
        break;
      }
      _at++;
    }
    if (_at == start) throw _bad('expected value');
  }

  /// Returns the raw inner offsets of the quoted string at the cursor.
  (int, int) _quoted() {
    if (!_take(0x22)) throw _bad('expected string');
    final start = _at;
    while (_at < source.length) {
      final unit = source.codeUnitAt(_at);
      if (unit == 0x5C) {
        _at += 2;
      } else if (unit == 0x22) {
        final end = _at;
        _at++;
        return (start, end);
      } else {
        _at++;
      }
    }
    throw _bad('unterminated string');
  }

  String _decoded(int start, int end) =>
      jsonDecode(source.substring(start - 1, end + 1)) as String;

  void _readObjectKey() {
    _space();
    final (keyStart, keyEnd) = _quoted();
    final key = _decoded(keyStart, keyEnd);
    _space();
    if (!_take(0x3A)) throw _bad('expected colon');
    _path = _Path(_path, _pathComponent(key));
  }

  void _emitString() {
    final (start, end) = _quoted();
    _segments.add(
      JsonStringSegment._parsed(
        _path,
        id: _segments.length,
        value: _decoded(start, end),
        start: start,
        end: end,
      ),
    );
  }
}
