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

Set<String> _mainClosure(
  Map<String, Map<String, dynamic>> nodesByName,
  String root,
) {
  final closure = <String>{};
  final visited = <String>{root};
  final stack = <String>[root];
  while (stack.isNotEmpty) {
    final current = stack.removeLast();
    final dependencies =
        (nodesByName[current]?['dependencies'] as List?)?.cast<String>() ??
        const <String>[];
    for (final dependency in dependencies) {
      if (visited.add(dependency)) {
        closure.add(dependency);
        stack.add(dependency);
      }
    }
  }
  return closure;
}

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
    final notices = <String, List<String>>{};
    await for (final entry in LicenseRegistry.licenses) {
      final body = normalizeWhitespace(
        entry.paragraphs.map((paragraph) => paragraph.text).join(' '),
      );
      for (final package in entry.packages) {
        (notices[package] ??= []).add(body);
      }
    }

    String notice(String package) {
      final entries = notices[package];
      expect(entries, hasLength(1), reason: package);
      expect(entries!.single, isNotEmpty, reason: package);
      return entries.single;
    }

    // Flutter collects development dependencies too. Require exactly one
    // reviewed body per external lock entry, regardless of runtime membership.
    final lockedPackages = _parseLockedPackages(
      File('pubspec.lock').readAsStringSync(),
    );
    final graph = jsonDecode(
      File('.dart_tool/package_graph.json').readAsStringSync(),
    ) as Map<String, dynamic>;
    final root = (graph['roots'] as List).single as String;
    final nodes = (graph['packages'] as List).cast<Map<String, dynamic>>();
    expect(
      nodes.map((node) => node['name']),
      unorderedEquals([root, ...lockedPackages.keys]),
      reason: 'Resolved graph must match the reviewed lockfile',
    );
    for (final node in nodes) {
      final name = node['name'] as String;
      if (name != root) {
        expect(node['version'], lockedPackages[name]!.version, reason: name);
      }
    }
    final nodesByName = {
      for (final node in nodes) node['name'] as String: node,
    };
    final mainClosure = _mainClosure(nodesByName, root);
    final mainHosted = mainClosure
        .where((name) => lockedPackages[name]!.source == 'hosted')
        .toSet();
    expect(
      mainHosted,
      equals((_reviews['mainHosted'] as List).cast<String>().toSet()),
      reason:
          'Main-closure change (e.g. promotion of a dev-only package) '
          'requires updating the reviewed record in tools/notice_reviews.json '
          'and design/distribution_evidence.md',
    );
    final externalPackages = lockedPackages.entries
        .where((entry) => entry.value.source != 'sdk')
        .map((entry) => entry.key)
        .toSet();
    expect(externalPackages, isNotEmpty);
    expect(_reviewedNoticeFingerprints.keys.toSet(), equals(externalPackages));
    expect(
      notices['flutter']!.map(
        (body) => sha256.convert(utf8.encode(body)).toString(),
      ),
      unorderedEquals(_reviews['flutter'] as List),
      reason: 'Flutter SDK LicenseRegistry notice-body identities',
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
      expect(notice(label), body, reason: label);
      return body;
    }

    await supplemental(
      'Unicode data (bidi and llama.cpp)',
      'Unicode-3.0.txt',
      'e7a93b009565cfce55919a381437ac4db883e9da2126fa28b91d12732bc53d96',
    );
    await supplemental(
      'image 4.14.0 ported-source notices',
      'image-4.14.0-LICENSE-other.md',
      '05cf9aa37c4c6c5350ef0d8e96be14cff22cef761aaf889cd5bf2cbae55b3a69',
    );
    await supplemental(
      'jni 1.1.2 native sources',
      'jni-1.1.2-native.txt',
      'de1aac3c81a7e33ef7800eb3f1497f826410a84e5358bdb800eb581805eb460d',
    );
    await supplemental(
      'libsodium 1.0.21 native sources',
      'libsodium-1.0.21-native.txt',
      '74198e02b951fcdc03915bda459b1d1bf29e36e84ab0256f350c34c29cf77aeb',
    );
    await supplemental(
      'llama.cpp MIT license',
      'llama.cpp-MIT.txt',
      'ca6bc13af42c6334303ef125f786e2cb8d4a9431e8df801e5438c31895112dde',
    );
    await supplemental(
      'nlohmann/json native sources',
      'nlohmann-json-native.txt',
      'ef98982772eac13c99bea7ec694773e6b92c5e5a9d830ed700508c1af85fe16a',
    );
    await supplemental(
      'LLVM runtime libraries for Android',
      'LLVM-runtimes.txt',
      '3ada8b2181ea37a7ae0848a8dceb061dbe50b2fee5a7f98604ddab145812b011',
    );
    await supplemental(
      'Apache License 2.0 (native sources)',
      'Apache-2.0.txt',
      'cfc7749b96f63bd31c3c42b5c471bf756814053e847c10f3eb003417bc523d30',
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
          .convert(utf8.encode(notice(entry.key)))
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
      sha256.convert(utf8.encode(notice('libsodium'))).toString(),
      _reviews['libsodium'],
      reason: 'libsodium ISC notice outside the Pub lock closure',
    );

    expect(
      sha256
          .convert(
            utf8.encode(notice('archive 4.7.1 additional upstream notices')),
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
      matching: find.text('Unicode data (bidi and llama.cpp)'),
    );
    await scrollUntilPresent(unicodeHeading, const Offset(0, 400));
    await tester.tap(unicodeHeading.first);
    await tester.pumpAndSettle();
    expect(find.text('UNICODE LICENSE V3'), findsOneWidget);
    expect(find.text('Copyright © 1991-2026 Unicode, Inc.'), findsOneWidget);
  });

  test('main closure follows only dependencies', () {
    final nodesByName = <String, Map<String, dynamic>>{
      'root': {
        'dependencies': ['a'],
        'devDependencies': ['b'],
      },
      'a': {
        'dependencies': ['c'],
        'devDependencies': <String>[],
      },
      'b': {
        'dependencies': ['d'],
        'devDependencies': <String>[],
      },
      'c': {'dependencies': <String>[], 'devDependencies': <String>[]},
      'd': {'dependencies': <String>[], 'devDependencies': <String>[]},
    };
    expect(_mainClosure(nodesByName, 'root'), equals({'a', 'c'}));
  });
}
