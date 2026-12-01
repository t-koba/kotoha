import 'dart:convert';
import 'dart:io';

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

    String normalizeWhitespace(String text) =>
        text.replaceAll(RegExp(r'\s+'), ' ').trim();
    Future<void> expectBundledNotice(String package, String asset) async {
      final notice = await rootBundle.loadString(asset);
      final entries = await LicenseRegistry.licenses
          .where((entry) => entry.packages.contains(package))
          .toList();
      expect(entries, hasLength(1));
      expect(
        normalizeWhitespace(
          entries.single.paragraphs.map((p) => p.text).join(' '),
        ),
        normalizeWhitespace(notice),
      );
    }

    Future<void> expectGeneratedNotice(String package, String text) async {
      final data = await rootBundle.load('NOTICES.Z');
      final bytes = data.buffer.asUint8List(
        data.offsetInBytes,
        data.lengthInBytes,
      );
      final generated = utf8.decode(gzip.decode(bytes));
      final separator = '\n${List.filled(80, '-').join()}\n';
      final entry = generated.split(separator).firstWhere((candidate) {
        final headerEnd = candidate.indexOf('\n\n');
        return headerEnd >= 0 &&
            candidate.substring(0, headerEnd).split('\n').contains(package);
      }, orElse: () => '');
      expect(entry, isNotEmpty);
      expect(entry, contains(text));
    }

    await expectBundledNotice(
      'Unicode Bidi Data',
      'assets/licenses/Unicode-3.0.txt',
    );
    await expectGeneratedNotice(
      'crypto',
      'Copyright 2015, the Dart project authors.',
    );

    await tester.tap(find.byKey(const ValueKey('show-licenses')));
    await tester.pumpAndSettle();
    expect(find.byType(LicensePage), findsOneWidget);
    await tester.tap(find.text('Unicode Bidi Data'));
    await tester.pumpAndSettle();
    expect(find.text('UNICODE LICENSE V3'), findsOneWidget);
    expect(find.text('Copyright © 1991-2026 Unicode, Inc.'), findsOneWidget);
  });
}
