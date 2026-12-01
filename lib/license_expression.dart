/// Developer-facing mirror of the synthetic license-expression fixture check
/// in design/specs/validate_specs.py: it preserves the grammar, precedence and
/// left-first branch selection while returning richer diagnostic outcomes.
///
/// Pure in-memory string logic: identifiers, classifications and policy
/// categories are supplied by the caller. This library performs no file I/O,
/// network access, dependency resolution or license approval, and a result
/// here is not evidence about any real dependency's terms.
library;

/// Outcome of parsing and evaluating a synthetic license expression.
enum LicenseExpressionOutcome { selected, malformed, unknown, incompatible }

/// Result of [evaluateLicenseExpression]. Only [selected] has selected terms.
class LicenseExpressionResult {
  const LicenseExpressionResult._(this.outcome, this.selectedTerms);

  final LicenseExpressionOutcome outcome;
  final Set<String> selectedTerms;
}

/// Result plus deterministic traversal work for a focused regression test.
class LicenseExpressionEvaluationTrace {
  const LicenseExpressionEvaluationTrace(
    this.result,
    this.termSequenceTermVisits,
  );

  final LicenseExpressionResult result;
  final int termSequenceTermVisits;
}

enum _NodeKind { license, conjunction, disjunction }

/// One instruction in the parser's reverse-Polish output.
class _Instruction {
  const _Instruction.term(this.term) : kind = _NodeKind.license;

  const _Instruction.operation(this.kind) : term = null;

  final _NodeKind kind;
  final String? term;
}

/// Optional counter used only by the deterministic evaluator regression test.
class _TermSequenceMetrics {
  int termVisits = 0;
}

/// Selected terms are concatenated lazily and materialized once in source order.
class _TermSequence extends Iterable<String> {
  _TermSequence.term(this.term, this._metrics) : left = null, right = null;

  _TermSequence.concat(_TermSequence left, this.right)
    : term = null,
      left = left,
      _metrics = left._metrics;

  final String? term;
  final _TermSequence? left;
  final _TermSequence? right;
  final _TermSequenceMetrics? _metrics;

  @override
  Iterator<String> get iterator => _terms().iterator;

  Iterable<String> _terms() sync* {
    final pending = <_TermSequence>[this];
    while (pending.isNotEmpty) {
      final current = pending.removeLast();
      final term = current.term;
      if (term != null) {
        final metrics = _metrics;
        if (metrics != null) metrics.termVisits++;
        yield term;
      } else {
        pending.add(current.right!);
        pending.add(current.left!);
      }
    }
  }
}

/// A branch result used by the iterative evaluator.
class _BranchResult {
  const _BranchResult(this.outcome, [this.terms]);

  final LicenseExpressionOutcome outcome;
  final _TermSequence? terms;
}

// Exact Unicode whitespace set accepted by Python's `re.sub(r'\\s+', '', ...)`
// in validate_specs.py: U+0009..U+000D, U+001C..U+0020, U+0085, U+00A0,
// U+1680, U+2000..U+200A, U+2028..U+2029, U+202F, U+205F and U+3000.
// Dart's ECMAScript `\\s` differs in both directions (it adds U+FEFF and omits
// U+001C..U+001F and U+0085), so this explicit set is used for both token
// separation and the compacted-expression check.
bool _isWhitespace(int unit) =>
    (unit >= 0x09 && unit <= 0x0D) ||
    (unit >= 0x1C && unit <= 0x20) ||
    unit == 0x85 ||
    unit == 0xA0 ||
    unit == 0x1680 ||
    (unit >= 0x2000 && unit <= 0x200A) ||
    (unit >= 0x2028 && unit <= 0x2029) ||
    unit == 0x202F ||
    unit == 0x205F ||
    unit == 0x3000;

bool _isIdentifierCharacter(int unit) =>
    (unit >= 0x41 && unit <= 0x5A) ||
    (unit >= 0x61 && unit <= 0x7A) ||
    (unit >= 0x30 && unit <= 0x39) ||
    unit == 0x2E ||
    unit == 0x2B ||
    unit == 0x2D;

/// Tokenizes the syntax `(`, `)`, identifiers and whitespace.
/// Returns `null` when any non-whitespace character is outside that syntax.
List<String>? _tokenize(String expression) {
  final tokens = <String>[];
  final buffer = StringBuffer();
  void flush() {
    if (buffer.isNotEmpty) {
      tokens.add(buffer.toString());
      buffer.clear();
    }
  }

  for (var i = 0; i < expression.length; i++) {
    final character = expression[i];
    final unit = expression.codeUnitAt(i);
    if (_isWhitespace(unit)) {
      flush();
      continue;
    }
    if (character == '(' || character == ')') {
      flush();
      tokens.add(character);
      continue;
    }
    if (_isIdentifierCharacter(unit)) {
      buffer.write(character);
      continue;
    }
    return null;
  }
  flush();

  final compacted = StringBuffer();
  for (var i = 0; i < expression.length; i++) {
    final unit = expression.codeUnitAt(i);
    if (!_isWhitespace(unit)) compacted.writeCharCode(unit);
  }
  if (tokens.join() != compacted.toString()) return null;
  return tokens;
}

class _Parser {
  _Parser(this._tokens);

  final List<String> _tokens;
  static const Set<String> _reserved = <String>{'AND', 'OR', 'WITH', ')'};

  static int _precedence(String operator) => operator == 'AND' ? 2 : 1;

  static _NodeKind _operatorKind(String operator) =>
      operator == 'AND' ? _NodeKind.conjunction : _NodeKind.disjunction;

  /// Converts the expression to reverse-Polish instructions without recursion.
  List<_Instruction>? parse() {
    final output = <_Instruction>[];
    final operators = <String>[];
    var expectingOperand = true;

    for (var position = 0; position < _tokens.length; position++) {
      final token = _tokens[position];
      if (token == '(') {
        if (!expectingOperand) return null;
        operators.add(token);
        continue;
      }
      if (token == ')') {
        if (expectingOperand) return null;
        var matchedGroup = false;
        while (operators.isNotEmpty) {
          final operator = operators.removeLast();
          if (operator == '(') {
            matchedGroup = true;
            break;
          }
          output.add(_Instruction.operation(_operatorKind(operator)));
        }
        if (!matchedGroup) return null;
        continue;
      }
      if (token == 'AND' || token == 'OR') {
        if (expectingOperand) return null;
        final precedence = _precedence(token);
        while (operators.isNotEmpty &&
            operators.last != '(' &&
            _precedence(operators.last) >= precedence) {
          output.add(
            _Instruction.operation(_operatorKind(operators.removeLast())),
          );
        }
        operators.add(token);
        expectingOperand = true;
        continue;
      }
      if (_reserved.contains(token) || !expectingOperand) return null;

      var term = token;
      if (position + 1 < _tokens.length && _tokens[position + 1] == 'WITH') {
        if (position + 2 >= _tokens.length) return null;
        final exception = _tokens[position + 2];
        if (_reserved.contains(exception) || exception == '(') return null;
        term = '$token WITH $exception';
        position += 2;
      }
      output.add(_Instruction.term(term));
      expectingOperand = false;
    }

    if (expectingOperand) return null;
    while (operators.isNotEmpty) {
      final operator = operators.removeLast();
      if (operator == '(') return null;
      output.add(_Instruction.operation(_operatorKind(operator)));
    }
    return output;
  }
}

_BranchResult _and(_BranchResult left, _BranchResult right) {
  if (left.outcome == LicenseExpressionOutcome.selected &&
      right.outcome == LicenseExpressionOutcome.selected) {
    // Defer set construction so right-nested conjunctions do not repeatedly
    // copy the growing right-hand result. The final traversal preserves order.
    return _BranchResult(
      LicenseExpressionOutcome.selected,
      _TermSequence.concat(left.terms!, right.terms!),
    );
  }
  if (left.outcome == LicenseExpressionOutcome.incompatible ||
      right.outcome == LicenseExpressionOutcome.incompatible) {
    return const _BranchResult(LicenseExpressionOutcome.incompatible);
  }
  return const _BranchResult(LicenseExpressionOutcome.unknown);
}

_BranchResult _or(_BranchResult left, _BranchResult right) {
  if (left.outcome == LicenseExpressionOutcome.selected) return left;
  if (right.outcome == LicenseExpressionOutcome.selected) return right;
  if (left.outcome == LicenseExpressionOutcome.unknown ||
      right.outcome == LicenseExpressionOutcome.unknown) {
    return const _BranchResult(LicenseExpressionOutcome.unknown);
  }
  return const _BranchResult(LicenseExpressionOutcome.incompatible);
}

Set<String> _collectTerms(_TermSequence sequence) => <String>{...sequence};

LicenseExpressionResult _evaluate(
  List<_Instruction> instructions,
  Map<String, String> classifications,
  Set<String> acceptable,
  Set<String> excluded,
  _TermSequenceMetrics? metrics,
) {
  final values = <_BranchResult>[];
  for (final instruction in instructions) {
    if (instruction.kind == _NodeKind.license) {
      final term = instruction.term!;
      final category = classifications[term];
      if (category == null ||
          (!acceptable.contains(category) && !excluded.contains(category))) {
        values.add(const _BranchResult(LicenseExpressionOutcome.unknown));
      } else if (excluded.contains(category) ||
          !acceptable.contains(category)) {
        values.add(const _BranchResult(LicenseExpressionOutcome.incompatible));
      } else {
        values.add(
          _BranchResult(
            LicenseExpressionOutcome.selected,
            _TermSequence.term(term, metrics),
          ),
        );
      }
      continue;
    }

    if (values.length < 2) {
      return const LicenseExpressionResult._(
        LicenseExpressionOutcome.malformed,
        <String>{},
      );
    }
    final right = values.removeLast();
    final left = values.removeLast();
    values.add(
      instruction.kind == _NodeKind.conjunction
          ? _and(left, right)
          : _or(left, right),
    );
  }

  if (values.length != 1) {
    return const LicenseExpressionResult._(
      LicenseExpressionOutcome.malformed,
      <String>{},
    );
  }
  final result = values.single;
  if (result.outcome != LicenseExpressionOutcome.selected) {
    return LicenseExpressionResult._(result.outcome, const <String>{});
  }
  return LicenseExpressionResult._(
    result.outcome,
    _collectTerms(result.terms!),
  );
}

/// Selects the first acceptable complete OR branch, preferring the left branch.
///
/// A malformed expression has outcome [LicenseExpressionOutcome.malformed]. A
/// valid expression with no selected branch is [LicenseExpressionOutcome.unknown]
/// when an OR alternative remains unresolved due to an unclassified term, and
/// [LicenseExpressionOutcome.incompatible] when all alternatives are known to
/// contain disallowed terms. The parser and evaluator use explicit stacks, so
/// valid nesting and flat chains do not consume call-stack depth.
LicenseExpressionResult evaluateLicenseExpression(
  String expression,
  Map<String, String> classifications, {
  required Set<String> acceptableCategories,
  required Set<String> excludedCategories,
}) => _evaluateLicenseExpression(
  expression,
  classifications,
  acceptableCategories: acceptableCategories,
  excludedCategories: excludedCategories,
  metrics: null,
);

/// Evaluates the same expression while counting selected-term sequence visits.
///
/// This diagnostic is for deterministic algorithm regression tests; callers
/// should use [evaluateLicenseExpression] for normal evaluation.
LicenseExpressionEvaluationTrace evaluateLicenseExpressionWithTraceForTesting(
  String expression,
  Map<String, String> classifications, {
  required Set<String> acceptableCategories,
  required Set<String> excludedCategories,
}) {
  final metrics = _TermSequenceMetrics();
  final result = _evaluateLicenseExpression(
    expression,
    classifications,
    acceptableCategories: acceptableCategories,
    excludedCategories: excludedCategories,
    metrics: metrics,
  );
  return LicenseExpressionEvaluationTrace(result, metrics.termVisits);
}

LicenseExpressionResult _evaluateLicenseExpression(
  String expression,
  Map<String, String> classifications, {
  required Set<String> acceptableCategories,
  required Set<String> excludedCategories,
  required _TermSequenceMetrics? metrics,
}) {
  final tokens = _tokenize(expression);
  if (tokens == null) {
    return const LicenseExpressionResult._(
      LicenseExpressionOutcome.malformed,
      <String>{},
    );
  }
  final instructions = _Parser(tokens).parse();
  if (instructions == null) {
    return const LicenseExpressionResult._(
      LicenseExpressionOutcome.malformed,
      <String>{},
    );
  }
  return _evaluate(
    instructions,
    classifications,
    acceptableCategories,
    excludedCategories,
    metrics,
  );
}
