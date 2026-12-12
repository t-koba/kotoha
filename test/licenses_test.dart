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
const _reviewedNoticeFingerprints = <String, String>{
  'crypto': '57f822baef14ded9fb156390278c610fb817f85987afa3e5c55c458fc841d16a', // 3.0.8 BSD-3-Clause
  'archive': '3a5a00ae78b4edced2e2aae23cbe7fc283ae81825501ac8aca1e2ef5886f3850', // 4.7.1 MIT LICENSE
  'csslib': '3ce9fd9d12c72a817061bf465254eeaa09d8af092803737c7604db313730155b', // 1.0.2 BSD-3-Clause
  'freezed_annotation': '34d68baa5e752a722342eab09832eae546f8ee727afab05bdcc6f4c861f77a0c', // 3.1.0 MIT
  'ffi': '434f7d0a3d5168378a68f88fe1026fc5198b8edf574e90f1506ccc2ffd2809ae', // 2.2.0 BSD-3-Clause
  'html': 'b5850c4c2a1d452af2f4fdaff86092a4e41ace98e59b0def8c4cf932f847cd92', // 0.15.7 MIT body; Pub.dev expression is unknown
  'intl': '015f7b1f1c74f51c4820574500bd8ad3c02add955337a748a71778e9b7512d98', // 0.20.3 BSD-3-Clause; full upstream text is pinned in lib/l10n/README.md
  'file_selector_macos': 'a20935dc4d465857e0d76cb8a5b42b156abde78f03248bd49898fc81663e13eb', // 0.9.5+2 BSD-3-Clause
  'file_selector_platform_interface': 'f4748f3ebeafba1ad201ab4cdf4bae9eba2d726169433a89840ad9c4acf12a3b', // 2.7.0 BSD-3-Clause
  'file_selector_windows': '77d7747e1c96d609b7b00e52fea8cad94fb57e6639920e7a0052b795096343f5', // 0.9.3+6 BSD-3-Clause
  'json_annotation': 'f8c64efc94715037b92ca28cd6e3df321d5d6d092ac4bb88d4e0d02a49f60cad', // 4.12.0 BSD-3-Clause
  'path_provider': '1b4f3d62c317ad86c30728e771bf334dc4662c90fa40135dbfb7b43233dddeb5', // 2.1.6 BSD-3-Clause
  'path_provider_android': '3795aa279d62b040d80805141784973f8ab6f323d1f9513e6917931ba9939870', // 2.3.1 BSD-3-Clause
  'path_provider_foundation': 'db71d0d6b423a20bca82dbddf567cbba029ddb435b0d4601943eb0c2f909a1cd', // 2.6.0 BSD-3-Clause
  'path_provider_linux': '2997e2d18cce832aa1496645f180f4dbaa6fcc5e85c10596fa018a924cc9c1e8', // 2.2.2 BSD-3-Clause
  'path_provider_platform_interface': '13cb3198c5522deb84c3eaa43198d121d1c699bb29bf97a162d35dee26c98089', // 2.1.3 BSD-3-Clause
  'path_provider_windows': '403db6b840989eed5dcc435611796dfe303f5416685d364b912905cdab660b9b', // 2.3.0 BSD-3-Clause, copyright notice variant
  'cross_file': '39889c3a313fd19dd55c155c78a1980aaae2939088005ff12da91a3343900639', // 0.3.5+2 BSD-3-Clause body; Pub.dev metadata unknown
  'jni': '85f0248721782bbfddc452af8e8cfd45f2d1e40e1f727e377b2dd4e01db18525', // 1.1.2 BSD-3-Clause
  'plugin_platform_interface': '8896b406097be534d9fe3462120bf55927eca779983308566d6e4bc9dab2cda1', // 2.1.8 BSD-3-Clause, copyright notice variant
  'code_assets': '8eec05b98bd7d1af1d26aa50a85568d7c757ae4a956ee79da593743e29d53a03', // 1.2.1 BSD-3-Clause
  'ffi_leak_tracker': 'a212adbe47fb36523d0bc0e6095efa6727566442a83d1ad7ead5bd44361e384b', // 0.1.2 BSD-3-Clause with license-title line
  'hooks': '711b7b6c9615c0ac4becbf585eb620a2d5784f7b23c4925f4bdbf2012a1ce0e4', // 2.0.2 BSD-3-Clause body; Pub.dev metadata unknown
  'jni_flutter': 'dcd80f339e60a2bdf2f35cfaf130c57d680976c19b2ac829690bcb7a658b1710', // 1.0.4+1 BSD-3-Clause
  'jni_util': 'fb3c8df2956781e39aa0f582ad10a2cdd265183061082b6d792bd4e364a723e0', // 1.0.0 BSD-3-Clause
  'objective_c': '5866650a6281c8af75063dbc20f589c7541e5e54d7e5d31fcf888eece145d626', // 9.5.0 BSD-3-Clause body; Pub.dev metadata unknown
  'record_use': '3bc299b576dd9ffdfd7edda2508b597e10cb69363cf36e2fc2d5294ab7e0fa03', // 0.6.0 BSD-3-Clause
  'xdg_directories': '7660089bf601e1621632d1065a5cbe4a7e9ef1e34e9a5fb8ff11e5d590374ae4', // 1.1.0 BSD-3-Clause, copyright notice variant
  'args': '4128373c01b040efa4cdc9637617b2b7edb781582a262c447eec7ef103c4ee20', // 2.7.0 BSD-3-Clause
  'async': '4788190cbb2c73e965ccc4bc2fd9adc4d58251859c8fcdce2d79fd07874e6e88', // 2.13.1 BSD-3-Clause
  'characters': 'c5b01e2662e027f00960b816a7a5a1b5810017f73abfc7f7c549c259635f99a7', // 1.4.1 BSD-3-Clause
  'clock': '904bd25bd0e3ae613b582d2c43b6cf50ac423c0b857d3c4c275177b999aa31c1', // 1.1.3 Apache-2.0, full text and appendix
  'collection': '7a0617b07703f27c5ec3569d114088a11d3874fc8ce049c59110847543b4f07a', // 1.19.1 BSD-3-Clause
  'http': '66ecbf9af287b5db39a1306479499d3eb3c24f6a00ff2fc506090b27440b29b9', // 1.6.0 BSD-3-Clause
  'http_parser': '3408414ea826a9185d193692abce4a7268891a9199ccd03ca42e4c6b4f4de3c6', // 4.1.2 BSD-3-Clause
  'logging': 'a23419ea3521d3daddbaa97790625df443fac2edc85d6957023cdfeef25816be', // 1.3.0 BSD-3-Clause
  'material_color_utilities': '626a88a3faa6d88e4d2bf0eeb4986ff5e69de182b777ff25b7431e0caccd6bd4', // 0.13.0 Apache-2.0, full text and package appendix
  'meta': 'bb73071a97b34aa8500061fc32c883a4cacdc605dead27460b61a379595b1b31', // 1.18.3 BSD-3-Clause
  'package_config': '28b99d0b09d2aa9bfa839add88193c09c2222211b5f2329bebff990b14ff07d5', // 2.2.0 BSD-3-Clause
  'path': '4e228d98a57cbfc830a5ffd85d29046adbefbd2404d238f51eed20d3f9426303', // 1.9.1 BSD-3-Clause
  'platform': 'c9015567e9da0e6fe5932ea12802d6bfbc46fd542107929ce9f4e65eb81ac6e9', // 3.2.0 BSD-3-Clause, with All rights reserved text
  'pub_semver': '427a8df2f7be0c9e67e14de3b6be6e057bf4fac89860cba2e80f345a2ea1ca6c', // 2.2.1 BSD-3-Clause
  'source_span': '29cd5218977313d32df267830409f0c8b8ac04880f302c1f0dd764c5956b7d46', // 1.10.2 BSD-3-Clause
  'string_scanner': '64879462ba6a33504d643d86cb0c3208082f1964670d0e1cbe5a07e5c6dc5b81', // 1.4.1 BSD-3-Clause
  'term_glyph': '89c17189be4cb304ff968c4e95b254e591304ea5336a1a70d55880532a9e3a75', // 1.2.2 BSD-3-Clause
  'typed_data': 'a25766a9a74af1ac491d9e6ca170b646d822e8d8bbfc6e4b078a176c3f50a159', // 1.4.0 BSD-3-Clause
  'vector_math': '199a3e9ffb079b86d4b79cbe0d860a11e385b6126edc6b6f00621a5fb1c11179', // 2.4.0 full BSD-3-Clause text; Pub.dev metadata unknown
  'web': 'd3990b6670a664a35decb4dc591ebda72051f8ca77889452a74d47be755679ac', // 1.1.2 BSD-3-Clause
  'yaml': 'b65db12bd0ec8e51ef0fdb1ae7e3d978d81fe245f2e4e6b8f098077c68a3270f', // 3.1.4 MIT, includes both copyright lines
  'posix': 'ccde7b11412cd7858e25cdbeed8e82b3f463e5f2c913046683a08ae905eb797b', // 6.5.4 MIT
  'sodium': 'fe7fec2baa30ef56e7ba78521748be62de2bdcba44cd5bcbf1cda19220dd3b7d', // BSD-3-Clause
  'win32': 'f2d8e74aca0e7e23a629f90730d0c8e13509c014c466ce5707d918d4463246db', // 6.4.0 BSD-3-Clause
};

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
      equals({
        'd3d0b9266696131155e441ce40221d9b0881c68f0b125d9c1774e8c57d0e4b70',
        '08884185032ab6a968ef91adba7c3ce9f7143683f00f51c1ce093eeba3f3779a',
        'f2b06f307cebba200c42ecf4b9f005506b57ad75177b0aa7c378d2ec60208b34',
        'ce9e0f4e37b23117f2d1b40b1f582ae2eeaafa8adcbcac0aa0615e874c22f6c4',
        'd16501fab73f9cfc658e3c0697cbf92a96bf337f7d2be51c09b9473f91502c01',
        '94e9b04b40c877ea7589ea86dcc2e160e22407f47c26a031faae9e166017f90f',
        '3e06a2ef67815ea0424af1a1f26e2ce7ee3197d82199bd6e3b5469058a38b423',
        '0840c0cb14affa445555e2f93d714b665658a36c7761919c0bd11e72a42dd702',
        '466376300326c4e7ec3cd801f9b3867506e4f894ff1d621b493d130c0f7e1c06',
        'b2dfea7ab0058a675a30e3bb36d3a7747546565c370128d10be6d883e117a3a2',
      }),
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
      'c212b0372fbdacdd9447ea6e279570622ca01c28bf54bd116a738889e57efc4f',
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
