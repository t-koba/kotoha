import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

final _publicConstructor = RegExp(
  r'\b(?:(?:external\s+)?factory\s+|(?:external|const)\s+)?ConsentChangeReport(?:\s*\.\s*(?!_)[A-Za-z]\w*)?\s*\(',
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
}
