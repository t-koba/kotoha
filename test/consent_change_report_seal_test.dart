import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

// Recognize line-start constructor declarations, including metadata prefixes.
final _publicConstructor = RegExp(
  r'^\s*(?:@[A-Za-z]\w*(?:\.[A-Za-z]\w*)*(?:\s*\([^);\n]*\))?\s+)*(?:(?:external\s+)?factory\s+|(?:external|const)\s+)?ConsentChangeReport(?:\s*\.\s*(?!_)[A-Za-z]\w*)?\s*\(',
  multiLine: true,
);

bool _hasPublicConstructor(String source) =>
    _publicConstructor.hasMatch(source);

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

  test('the guard catches public constructor forms after a private one', () {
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
      expect(_hasPublicConstructor(fixture), isTrue, reason: fixture);
    }
  });

  test('ordinary comments and inline string mentions are not declarations', () {
    const fixture = '''
final class ConsentChangeReport {
  ConsentChangeReport._();
  // Never expose ConsentChangeReport() publicly.
  final text = 'ConsentChangeReport()';
}
''';

    expect(_hasPublicConstructor(fixture), isFalse);
  });
}
