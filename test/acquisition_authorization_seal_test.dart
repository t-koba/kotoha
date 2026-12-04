import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('authorization decisions cannot be forged or overridden externally', () {
    final source = File('lib/acquisition_broker.dart').readAsStringSync();
    expect(
      source,
      matches(RegExp(r'^final class AcquisitionRequest\s*\{', multiLine: true)),
      reason: 'the broker rereads request getters across its decision checks',
    );
    expect(
      source,
      matches(RegExp(r'^final class AcquisitionBroker\s*\{', multiLine: true)),
      reason:
          'external overrides could bypass the consent and declaration checks',
    );
    expect(
      source,
      matches(
        RegExp(
          r'^final class AcquisitionPermission\s*\{\s*AcquisitionPermission\._\(',
          multiLine: true,
        ),
      ),
      reason: 'only a successful broker decision may construct a permission',
    );
  });
}
