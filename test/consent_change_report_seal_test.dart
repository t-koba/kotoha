import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('consent change reports cannot be forged externally', () {
    final source = File('lib/consent_store.dart').readAsStringSync();
    expect(
      source,
      matches(
        RegExp(
          r'^final class ConsentChangeReport\s*\{\s*ConsentChangeReport\._\(',
          multiLine: true,
        ),
      ),
      reason: 'the report retains its private prior-receipt binding',
    );
  });
}
