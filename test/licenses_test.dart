import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kotoha/main.dart' as app;

void main() {
  testWidgets('custom and generated notices remain accessible', (tester) async {
    addTearDown(LicenseRegistry.reset);
    app.main();
    await tester.pumpAndSettle();

    // The widget-test binding disables the production NOTICES.Z collector.
    // Expose the generated bundle with the same entry format in this registry.
    LicenseRegistry.addLicense(() async* {
      final data = await rootBundle.load('NOTICES.Z');
      final bytes = data.buffer.asUint8List(
        data.offsetInBytes,
        data.lengthInBytes,
      );
      final generated = utf8.decode(gzip.decode(bytes));
      final separator = '\n${'-' * 80}\n';
      for (final entry in generated.split(separator)) {
        final split = entry.indexOf('\n\n');
        if (split >= 0) {
          yield LicenseEntryWithLineBreaks(
            entry.substring(0, split).split('\n'),
            entry.substring(split + 2),
          );
        }
      }
    });

    String normalizeWhitespace(String text) =>
        text.replaceAll(RegExp(r'\s+'), ' ').trim();
    Future<String> notice(String package) async {
      final entries = await LicenseRegistry.licenses
          .where((entry) => entry.packages.contains(package))
          .toList();
      expect(entries, hasLength(1), reason: package);
      return normalizeWhitespace(
        entries.single.paragraphs.map((paragraph) => paragraph.text).join(' '),
      );
    }

    expect(
      await notice('Unicode Bidi Data'),
      normalizeWhitespace(
        await rootBundle.loadString('assets/licenses/Unicode-3.0.txt'),
      ),
    );
    expect(
      await notice('crypto'),
      contains('Copyright 2015, the Dart project authors.'),
    );

    // SHA-256 of each complete upstream sodium 4.0.3 LICENSE section (body
    // after its package header), ignoring only whitespace reflow by Flutter.
    for (final (package, digest) in [
      (
        'sodium',
        '39fde6d7eb35c160ba246b797e0f9fc75afb53fef8bb8035b043aa155df06367',
      ), // BSD-3-Clause
      (
        'libsodium',
        'c212b0372fbdacdd9447ea6e279570622ca01c28bf54bd116a738889e57efc4f',
      ), // ISC
    ]) {
      expect(
        sha256.convert(utf8.encode(await notice(package))).toString(),
        digest,
        reason: 'complete $package notice',
      );
    }

    await tester.tap(find.byKey(const ValueKey('show-licenses')));
    await tester.pumpAndSettle();
    expect(find.byType(LicensePage), findsOneWidget);
    await tester.tap(find.text('Unicode Bidi Data'));
    await tester.pumpAndSettle();
    expect(find.text('UNICODE LICENSE V3'), findsOneWidget);
    expect(find.text('Copyright © 1991-2026 Unicode, Inc.'), findsOneWidget);
  });
}
