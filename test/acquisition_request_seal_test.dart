import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('AcquisitionRequest stays final at the broker boundary', () {
    final source = File('lib/acquisition_broker.dart').readAsStringSync();
    expect(
      source,
      matches(RegExp(r'^final class AcquisitionRequest\s*\{', multiLine: true)),
      reason: 'the broker rereads request getters across its decision checks',
    );
  });
}
