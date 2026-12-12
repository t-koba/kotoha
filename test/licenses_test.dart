import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kotoha/main.dart' as app;
import 'package:yaml/yaml.dart';

class _LockedPackage {
  const _LockedPackage({
    required this.source,
    required this.version,
    this.url,
    this.archiveSha256,
  });

  final String source;
  final String version;
  final String? url;
  final String? archiveSha256;

  _LockedPackage copyWith({String? version, String? archiveSha256}) =>
      _LockedPackage(
        source: source,
        version: version ?? this.version,
        url: url,
        archiveSha256: archiveSha256 ?? this.archiveSha256,
      );
}

Map<String, _LockedPackage> _parseLockedPackages(String lockfile) {
  final root = loadYaml(lockfile);
  if (root is! YamlMap || root['packages'] is! YamlMap) {
    throw const FormatException('Missing pubspec.lock packages map');
  }

  final lockedPackages = <String, _LockedPackage>{};
  final packages = root['packages'] as YamlMap;
  for (final entry in packages.entries) {
    if (entry.key is! String || entry.value is! YamlMap) {
      throw const FormatException('Malformed pubspec.lock package entry');
    }
    final name = entry.key as String;
    final fields = entry.value as YamlMap;
    final source = fields['source'];
    final version = fields['version'];
    if (source is! String || version is! String) {
      throw FormatException('Incomplete lock entry: $name');
    }

    final description = fields['description'];
    final url = description is YamlMap ? description['url'] : null;
    final archiveSha256 = description is YamlMap ? description['sha256'] : null;
    if ((url != null && url is! String) ||
        (archiveSha256 != null && archiveSha256 is! String)) {
      throw FormatException('Malformed source identity: $name');
    }
    if (lockedPackages.containsKey(name)) {
      throw FormatException('Duplicate lock entry: $name');
    }
    lockedPackages[name] = _LockedPackage(
      source: source,
      version: version,
      url: url as String?,
      archiveSha256: archiveSha256 as String?,
    );
  }
  return lockedPackages;
}

Set<String> _hostedMainPackages(Map<String, _LockedPackage> locked) {
  final graph = jsonDecode(
    File('.dart_tool/package_graph.json').readAsStringSync(),
  ) as Map<String, dynamic>;
  final root = (graph['roots'] as List).single as String;
  final packages = (graph['packages'] as List).cast<Map<String, dynamic>>();
  final nodes = {for (final node in packages) node['name'] as String: node};
  if (nodes.length != packages.length) {
    throw const FormatException('Duplicate package graph node');
  }

  final hosted = <String>{};
  final seen = <String>{};
  final pending = [root];
  while (pending.isNotEmpty) {
    final name = pending.removeLast();
    if (!seen.add(name)) continue;
    final node = nodes[name];
    if (node == null) {
      throw FormatException('Missing package graph node: $name');
    }
    pending.addAll((node['dependencies'] as List).cast<String>());
    if (name == root) continue;
    final package = locked[name];
    if (package == null || package.version != node['version']) {
      throw FormatException('Package graph disagrees with pubspec.lock: $name');
    }
    if (package.source == 'hosted') hosted.add(name);
  }
  return hosted;
}

String _noticeReviewFingerprint(
  String package,
  _LockedPackage locked,
  String noticeSha256,
) => sha256
    .convert(
      utf8.encode(
        jsonEncode([
          package,
          locked.source,
          locked.url,
          locked.version,
          locked.archiveSha256,
          noticeSha256,
        ]),
      ),
    )
    .toString();

// SHA-256 of compact JSON [package, source, URL, version, archive SHA-256,
// normalized notice-body SHA-256]. One fingerprint binds source identity to text.
final _reviews = jsonDecode(
  File('tools/notice_reviews.json').readAsStringSync(),
) as Map<String, dynamic>;
final _reviewedNoticeFingerprints = (_reviews['hosted'] as Map<String, dynamic>)
    .map((name, review) => MapEntry(name, review['fingerprint'] as String));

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

    // Every non-SDK lockfile package must have nonempty text in Flutter's
    // user-accessible LicenseRegistry. This checks notice presence, not legal
    // approval or complete upstream closure; the generated Flutter SDK entries
    // are pinned by body identity below.
    final lockedPackages = _parseLockedPackages(
      File('pubspec.lock').readAsStringSync(),
    );
    expect(lockedPackages, isNotEmpty, reason: 'pubspec.lock package section');
    expect(
      _reviewedNoticeFingerprints.keys.toSet(),
      equals(_hostedMainPackages(lockedPackages)),
      reason: 'Review exactly the hosted main dependencies',
    );
    final externalPackages = lockedPackages.entries
        .where((entry) => entry.value.source != 'sdk')
        .map((entry) => entry.key)
        .toSet();
    expect(externalPackages, isNotEmpty);
    final licenseEntries = await LicenseRegistry.licenses.toList();
    final surfacedPackages = licenseEntries
        .expand((entry) => entry.packages)
        .toSet();
    final missingNotices = externalPackages.difference(surfacedPackages);
    expect(
      missingNotices,
      isEmpty,
      reason:
          'Non-SDK packages in pubspec.lock must have user-accessible notices',
    );
    final packagesWithNoticeText = licenseEntries
        .where(
          (entry) => normalizeWhitespace(
            entry.paragraphs.map((paragraph) => paragraph.text).join(' '),
          ).isNotEmpty,
        )
        .expand((entry) => entry.packages)
        .toSet();
    final missingNoticeText = externalPackages.difference(
      packagesWithNoticeText,
    );
    expect(
      missingNoticeText,
      isEmpty,
      reason: 'Non-SDK locked packages must have nonempty notice text',
    );

    // CI pins Flutter 3.47.9. Preserve the ten generated SDK registry bodies
    // labeled `flutter`; this identity check is not complete SDK/runtime or
    // rights approval.
    final flutterSdkNoticeDigests = licenseEntries
        .where((entry) => entry.packages.contains('flutter'))
        .map(
          (entry) => sha256
              .convert(
                utf8.encode(
                  normalizeWhitespace(
                    entry.paragraphs
                        .map((paragraph) => paragraph.text)
                        .join(' '),
                  ),
                ),
              )
              .toString(),
        )
        .toSet();
    expect(
      flutterSdkNoticeDigests,
      equals((_reviews['flutter'] as List).cast<String>().toSet()),
      reason: 'Flutter SDK LicenseRegistry notice-body identities',
    );

    expect(
      await notice('Unicode Bidi Data'),
      normalizeWhitespace(
        await rootBundle.loadString('assets/licenses/Unicode-3.0.txt'),
      ),
    );
    Future<String> supplemental(
      String label,
      String file,
      String digest,
    ) async {
      final source = await rootBundle.loadString('assets/licenses/$file');
      expect(
        sha256.convert(utf8.encode(source)).toString(),
        digest,
        reason: file,
      );
      final body = normalizeWhitespace(source);
      expect(await notice(label), body, reason: label);
      return body;
    }

    await supplemental(
      'jni 1.1.2 native sources',
      'jni-1.1.2-native.txt',
      'b4f093bf3d6352e71a04f807bae457ecb67a2682413524819eaa7da3ef977790',
    );
    await supplemental(
      'libsodium 1.0.21 native sources',
      'libsodium-1.0.21-native.txt',
      '74198e02b951fcdc03915bda459b1d1bf29e36e84ab0256f350c34c29cf77aeb',
    );
    // The archive notice omits the MIT terms; this pins the complete upstream
    // zlib.js LICENSE body, whose exact derived-code revision is not named.
    final zlibJsLicense = await supplemental(
      'archive 4.7.1 zlib.js MIT license',
      'archive-4.7.1-zlib.js-LICENSE.txt',
      '131afe3f7bdce1698beb292fb8de1a968de01bce876122a60ef5db230471c866',
    );
    expect(
      sha256.convert(utf8.encode(zlibJsLicense)).toString(),
      '966bdf4a8bebb7f3f1bffaa75757aaaece5f0d963d7fdf30fbce533ab4ba6507',
      reason: 'full upstream zlib.js MIT license body',
    );
    // Full version-pinned package notice bodies, normalized only for Flutter's
    // whitespace reflow. Lockfile updates must revalidate these source texts.
    final actualNoticeDigests = <String, String>{};
    for (final entry in _reviewedNoticeFingerprints.entries) {
      final identity = lockedPackages[entry.key];
      if (identity == null ||
          identity.source != 'hosted' ||
          identity.url != 'https://pub.dev' ||
          identity.archiveSha256 == null) {
        fail('${entry.key}: missing or unrecognized hosted lock identity');
      }
      final noticeSha256 = sha256
          .convert(utf8.encode(await notice(entry.key)))
          .toString();
      actualNoticeDigests[entry.key] = noticeSha256;
      expect(
        _noticeReviewFingerprint(entry.key, identity, noticeSha256),
        entry.value,
        reason: 'locked source and complete ${entry.key} notice identity',
      );
    }

    // Keep the notice body unchanged while mutating each lock identity field:
    // either mutation must invalidate the same reviewed record.
    final args = lockedPackages['args']!;
    final argsNoticeSha256 = actualNoticeDigests['args']!;
    final argsFingerprint = _reviewedNoticeFingerprints['args']!;
    expect(
      _noticeReviewFingerprint(
        'args',
        args.copyWith(version: '2.7.1'),
        argsNoticeSha256,
      ),
      isNot(argsFingerprint),
    );
    expect(
      _noticeReviewFingerprint(
        'args',
        args.copyWith(archiveSha256: '0' * 64),
        argsNoticeSha256,
      ),
      isNot(argsFingerprint),
    );

    expect(
      sha256.convert(utf8.encode(await notice('libsodium'))).toString(),
      _reviews['libsodium'],
      reason: 'libsodium ISC notice outside the Pub lock closure',
    );

    expect(
      sha256
          .convert(
            utf8.encode(
              await notice('archive 4.7.1 additional upstream notices'),
            ),
          )
          .toString(),
      '3bcabfba13d4c7c77952fb56a6af53f266f5b85b5f831cf33bceab971d87a58c',
      reason: 'complete archive 4.7.1 LICENSE-other.md notice',
    );

    await tester.tap(find.byKey(const ValueKey('show-licenses')));
    await tester.pumpAndSettle();
    final licensePage = find.byType(LicensePage);
    expect(licensePage, findsOneWidget);

    // Registry hashes above protect the full package body; check that the
    // user-facing license page exposes both its start and ending paragraph.
    final licenseScrollables = find.descendant(
      of: licensePage,
      matching: find.byType(Scrollable),
    );
    expect(licenseScrollables, findsWidgets);
    Future<void> scrollUntilPresent(Finder target, Offset delta) async {
      for (var page = 0; page < 40 && target.evaluate().isEmpty; page++) {
        await tester.drag(licenseScrollables.first, delta);
        await tester.pumpAndSettle();
      }
      expect(target, findsWidgets);
      await tester.ensureVisible(target.first);
      await tester.pumpAndSettle();
    }

    final sodiumHeading = find.descendant(
      of: licensePage,
      matching: find.textContaining(
        RegExp(r'\bsodium\b', caseSensitive: false),
      ),
    );
    await scrollUntilPresent(sodiumHeading, const Offset(0, -400));
    await tester.tap(sodiumHeading.first);
    await tester.pumpAndSettle();
    expect(find.textContaining('BSD 3-Clause License'), findsWidgets);

    final sodiumEnd = find.descendant(
      of: licensePage,
      matching: find.textContaining('POSSIBILITY OF SUCH DAMAGE.'),
    );
    await scrollUntilPresent(sodiumEnd, const Offset(0, -300));

    await tester.pageBack();
    await tester.pumpAndSettle();
    if (find.byType(LicensePage).evaluate().isEmpty) {
      await tester.tap(find.byKey(const ValueKey('show-licenses')));
      await tester.pumpAndSettle();
    }
    final unicodeHeading = find.descendant(
      of: licensePage,
      matching: find.text('Unicode Bidi Data'),
    );
    await scrollUntilPresent(unicodeHeading, const Offset(0, 400));
    await tester.tap(unicodeHeading.first);
    await tester.pumpAndSettle();
    expect(find.text('UNICODE LICENSE V3'), findsOneWidget);
    expect(find.text('Copyright © 1991-2026 Unicode, Inc.'), findsOneWidget);
  });
}
