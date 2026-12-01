import 'package:flutter_test/flutter_test.dart';
import 'package:kotoha/license_expression.dart';

const Map<String, String> _classifications = <String, String>{
  'MIT': 'permissive',
  'Apache-2.0': 'permissive',
  'Apache-2.0 WITH LLVM-exception': 'permissive',
  'CC0-1.0': 'public-domain',
  'GPL-3.0-only': 'gpl-family',
  'LicenseRef-Unclassified': 'unknown',
};

LicenseExpressionResult evaluate(String expression) =>
    evaluateLicenseExpression(
      expression,
      _classifications,
      acceptableCategories: const <String>{'permissive', 'public-domain'},
      excludedCategories: const <String>{'gpl-family', 'commercial-paid'},
    );

void expectSelected(String expression, Set<String> expected) {
  final result = evaluate(expression);
  expect(result.outcome, LicenseExpressionOutcome.selected, reason: expression);
  expect(result.selectedTerms, expected, reason: expression);
}

void expectOutcome(String expression, LicenseExpressionOutcome expected) {
  final result = evaluate(expression);
  expect(result.outcome, expected, reason: expression);
  expect(result.selectedTerms, isEmpty, reason: expression);
}

void main() {
  group('evaluateLicenseExpression', () {
    test('selects a single acceptable term', () {
      expectSelected('MIT', <String>{'MIT'});
    });

    test('selects the first acceptable OR branch', () {
      expectSelected('MIT OR Apache-2.0', <String>{'MIT'});
      expectSelected('Apache-2.0 OR MIT', <String>{'Apache-2.0'});
    });

    test('unions AND terms in the selected branch', () {
      expectSelected('(MIT OR Apache-2.0) AND CC0-1.0', <String>{
        'MIT',
        'CC0-1.0',
      });
    });

    test('distinguishes unknown from known incompatible terms', () {
      expectOutcome(
        'LicenseRef-Unclassified',
        LicenseExpressionOutcome.unknown,
      );
      expectOutcome(
        'NotInTheClassificationMap',
        LicenseExpressionOutcome.unknown,
      );
      expectOutcome('GPL-3.0-only', LicenseExpressionOutcome.incompatible);
      expectOutcome(
        'GPL-3.0-only AND LicenseRef-Unclassified',
        LicenseExpressionOutcome.incompatible,
      );
      expectOutcome(
        'GPL-3.0-only OR LicenseRef-Unclassified',
        LicenseExpressionOutcome.unknown,
      );
    });

    test('recognizes an exception as part of the term identifier', () {
      expectSelected('Apache-2.0 WITH LLVM-exception', <String>{
        'Apache-2.0 WITH LLVM-exception',
      });
      expectOutcome(
        'MIT WITH LLVM-exception',
        LicenseExpressionOutcome.unknown,
      );
    });

    test('excluded category overrides an acceptable category', () {
      final result = evaluateLicenseExpression(
        'MIT',
        _classifications,
        acceptableCategories: const <String>{'permissive'},
        excludedCategories: const <String>{'permissive'},
      );
      expect(result.outcome, LicenseExpressionOutcome.incompatible);
    });

    test('honors AND before OR', () {
      expectSelected('GPL-3.0-only OR MIT AND Apache-2.0', <String>{
        'MIT',
        'Apache-2.0',
      });
      expectSelected('MIT OR GPL-3.0-only AND Apache-2.0', <String>{'MIT'});
    });

    test('matches canonical Unicode whitespace membership', () {
      expectSelected('\u0085MIT', <String>{'MIT'});
      expectSelected('\u001CMIT', <String>{'MIT'});
      expectSelected('\u00A0MIT', <String>{'MIT'});
      expectSelected('\u2028MIT', <String>{'MIT'});
      expectOutcome('\uFEFFMIT', LicenseExpressionOutcome.malformed);
      expectOutcome(
        'MIT\uFEFFOR\uFEFFCC0-1.0',
        LicenseExpressionOutcome.malformed,
      );
    });

    test('rejects malformed expressions and trailing tokens', () {
      for (final expression in <String>[
        'MIT AND',
        'MIT & Apache-2.0',
        'MIT (Apache-2.0)',
        '(MIT OR Apache-2.0',
        '',
      ]) {
        expectOutcome(expression, LicenseExpressionOutcome.malformed);
      }
    });

    test('evaluates a 20,000-term conjunction without recursive copies', () {
      const count = 20000;
      final terms = List<String>.generate(count, (index) => 'License$index');
      final expression = terms.join(' AND ');
      final classifications = <String, String>{
        for (final term in terms) term: 'permissive',
      };
      final result = evaluateLicenseExpression(
        expression,
        classifications,
        acceptableCategories: const <String>{'permissive'},
        excludedCategories: const <String>{'gpl-family'},
      );
      expect(result.outcome, LicenseExpressionOutcome.selected);
      expect(result.selectedTerms.length, count);
      expect(result.selectedTerms.first, 'License0');
      expect(result.selectedTerms.last, 'License19999');
    });

    test('evaluates a 20,000-term right-nested conjunction in order', () {
      const count = 20000;
      final terms = List<String>.generate(count, (index) => 'License$index');
      final expression = StringBuffer();
      for (var index = 0; index < count - 1; index++) {
        expression.write('${terms[index]} AND (');
      }
      expression.write(terms.last);
      for (var index = 0; index < count - 1; index++) {
        expression.write(')');
      }
      final classifications = <String, String>{
        for (final term in terms) term: 'permissive',
      };

      final trace = evaluateLicenseExpressionWithTraceForTesting(
        expression.toString(),
        classifications,
        acceptableCategories: const <String>{'permissive'},
        excludedCategories: const <String>{'gpl-family'},
      );
      final result = trace.result;
      expect(result.outcome, LicenseExpressionOutcome.selected);
      expect(result.selectedTerms.length, count);
      expect(result.selectedTerms.first, 'License0');
      expect(result.selectedTerms.last, 'License19999');
      // Eagerly copying each right-hand subtree would revisit these leaves.
      expect(trace.termSequenceTermVisits, count);
    });

    test('parses 20,000 nested groups without recursive calls', () {
      const depth = 20000;
      final expression =
          '${List<String>.filled(depth, '(').join()}MIT${List<String>.filled(depth, ')').join()}';
      expectSelected(expression, <String>{'MIT'});
    });
  });
}
