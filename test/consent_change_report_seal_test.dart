import 'dart:io';

import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:flutter_test/flutter_test.dart';

// Parse declarations so metadata strings and comments cannot masquerade as constructors.
ClassDeclaration? _consentChangeReportClass(String source) {
  final parsed = parseString(content: source);
  if (parsed.errors.isNotEmpty) return null;

  final declarations = parsed.unit.declarations
      .whereType<ClassDeclaration>()
      .where(
        (declaration) =>
            declaration.namePart.typeName.lexeme == 'ConsentChangeReport',
      )
      .toList();
  return declarations.length == 1 ? declarations.single : null;
}

bool _hasPublicConstructor(String source) {
  final declaration = _consentChangeReportClass(source);
  if (declaration == null) return true;

  final body = declaration.body;
  if (body is! BlockClassBody) return true;

  return body.members.whereType<ConstructorDeclaration>().any(
    (constructor) => !(constructor.name?.lexeme.startsWith('_') ?? false),
  );
}

void main() {
  test('consent change reports cannot be forged externally', () {
    final source = File('lib/consent_store.dart').readAsStringSync();
    expect(
      source,
      matches(
        RegExp(r'^final class ConsentChangeReport\s*\{', multiLine: true),
      ),
    );
    expect(
      source,
      matches(RegExp(r'^\s*ConsentChangeReport\._\s*\(', multiLine: true)),
    );
    expect(
      _hasPublicConstructor(source),
      isFalse,
      reason: 'the report has no public generative or factory constructor',
    );
  });

  test(
    'the AST guard catches public constructor forms after a private one',
    () {
      const fixtures = <String>[
        '''
final class ConsentChangeReport {
  ConsentChangeReport._();
  factory ConsentChangeReport.forge() => ConsentChangeReport._();
}
''',
        '''
final class ConsentChangeReport {
  ConsentChangeReport._();
  factory ConsentChangeReport() => ConsentChangeReport._();
}
''',
        '''
final class ConsentChangeReport {
  ConsentChangeReport._();
  ConsentChangeReport.forge() : this._();
}
''',
        '''
final class ConsentChangeReport {
  ConsentChangeReport._();
  ConsentChangeReport() : this._();
}
''',
        '''
final class ConsentChangeReport {
  ConsentChangeReport._();
  @Deprecated('unsafe') factory ConsentChangeReport.forge() =>
      ConsentChangeReport._();
}
''',
        '''
final class ConsentChangeReport {
  ConsentChangeReport._();
  @Deprecated('unsafe (forged)') factory ConsentChangeReport.forge() =>
      ConsentChangeReport._();
}
''',
        '''
final class ConsentChangeReport {
  ConsentChangeReport._();
  @Deprecated('unsafe') factory ConsentChangeReport() =>
      ConsentChangeReport._();
}
''',
        '''
final class ConsentChangeReport {
  ConsentChangeReport._();
  @Deprecated('unsafe') ConsentChangeReport.forge() : this._();
}
''',
        '''
final class ConsentChangeReport {
  ConsentChangeReport._();
  @Deprecated('unsafe') ConsentChangeReport() : this._();
}
''',
      ];

      for (final fixture in fixtures) {
        expect(
          _consentChangeReportClass(fixture),
          isNotNull,
          reason: 'fixture must be syntactically valid: $fixture',
        );
        expect(_hasPublicConstructor(fixture), isTrue, reason: fixture);
      }
    },
  );

  test('all underscore-prefixed named constructors are private', () {
    const fixture = '''
final class ConsentChangeReport {
  ConsentChangeReport._();
  ConsentChangeReport._internal();
  factory ConsentChangeReport._internalFactory() => ConsentChangeReport._();
}
''';

    expect(_consentChangeReportClass(fixture), isNotNull);
    expect(_hasPublicConstructor(fixture), isFalse);
  });

  test('comments and string literals are not constructor declarations', () {
    const fixture = '''
final class ConsentChangeReport {
  ConsentChangeReport._();
  // Never expose ConsentChangeReport() publicly.
  @Deprecated(') factory ConsentChangeReport()') void unrelated() {}
  final text = 'ConsentChangeReport()';
}
''';

    expect(_consentChangeReportClass(fixture), isNotNull);
    expect(_hasPublicConstructor(fixture), isFalse);
  });
}
