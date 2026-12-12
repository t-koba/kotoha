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

    // Every non-SDK lockfile package must have nonempty text in Flutter's
    // user-accessible LicenseRegistry. This checks notice presence, not legal
    // approval or exact upstream text; SDK packages are reviewed separately.
    final packageNames = <String>{};
    final packageSources = <String, String>{};
    String? packageName;
    var inPackages = false;
    for (final line in File('pubspec.lock').readAsLinesSync()) {
      if (line == 'packages:') {
        inPackages = true;
        continue;
      }
      if (inPackages && line == 'sdks:') break;
      if (!inPackages) continue;
      final packageHeader = RegExp(r'^  ([a-z0-9_+-]+):$').firstMatch(line);
      if (packageHeader != null) {
        packageName = packageHeader.group(1)!;
        packageNames.add(packageName);
      } else if (packageName != null && line.startsWith('    source: ')) {
        packageSources[packageName] = line.substring('    source: '.length);
      }
    }
    expect(packageNames, isNotEmpty, reason: 'pubspec.lock package section');
    expect(
      packageSources.keys,
      packageNames,
      reason: 'every locked package has a resolved source',
    );
    final externalPackages = packageSources.entries
        .where((entry) => entry.value != 'sdk')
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

    expect(
      await notice('Unicode Bidi Data'),
      normalizeWhitespace(
        await rootBundle.loadString('assets/licenses/Unicode-3.0.txt'),
      ),
    );
    // The archive notice omits the MIT terms; this pins the complete upstream
    // zlib.js LICENSE body, whose exact derived-code revision is not named.
    final zlibJsLicenseSource = await rootBundle.loadString(
      'assets/licenses/archive-4.7.1-zlib.js-LICENSE.txt',
    );
    expect(
      sha256.convert(utf8.encode(zlibJsLicenseSource)).toString(),
      '131afe3f7bdce1698beb292fb8de1a968de01bce876122a60ef5db230471c866',
      reason: 'full upstream zlib.js LICENSE source bytes',
    );
    final zlibJsLicense = normalizeWhitespace(zlibJsLicenseSource);
    expect(await notice('archive 4.7.1 zlib.js MIT license'), zlibJsLicense);
    expect(
      sha256.convert(utf8.encode(zlibJsLicense)).toString(),
      '966bdf4a8bebb7f3f1bffaa75757aaaece5f0d963d7fdf30fbce533ab4ba6507',
      reason: 'full upstream zlib.js MIT license body',
    );
    // Full version-pinned package notice bodies, normalized only for Flutter's
    // whitespace reflow. Lockfile updates must revalidate these source texts.
    for (final (package, digest) in [
      (
        'crypto',
        '4f31d21986fa3cd04dcf6b832c80b0286138171813a685b8ab12d654612a5523',
      ), // 3.0.8 BSD-3-Clause
      (
        'archive',
        '4057c4680873fcbc3c8ee1db86257827614f1e70c49ed4947e6f5c102a27985d',
      ), // 4.7.1 MIT LICENSE
      (
        'csslib',
        'df29899a60d13da8bf380129e741ef1a239cb7ee3a3fe5a802d2a1fea7670b00',
      ), // 1.0.2 BSD-3-Clause
      (
        'freezed_annotation',
        '4c09a7b01e2de5ff612e9d998aa41ffb86ada529bc6782191d693b52d27d158d',
      ), // 3.1.0 MIT
      (
        'ffi',
        'f7864e97fa9193a33ca94ac10e64c64ee64c91b2baf124a0d5c79aeee7caf452',
      ), // 2.2.0 BSD-3-Clause
      (
        'html',
        '2d6973164e1bcd2d588bfd097d74f3bcea67b61e2efa6b8f6053abc6e7233393',
      ), // 0.15.7 MIT body; Pub.dev expression is unknown
      (
        'intl',
        'df29899a60d13da8bf380129e741ef1a239cb7ee3a3fe5a802d2a1fea7670b00',
      ), // 0.20.3 BSD-3-Clause; full upstream text is pinned in lib/l10n/README.md
      (
        'file_selector_macos',
        '1c16df050b1d003b7ab39837586ea37d6e0dc864b2e8fe43c8ff7caceffa97e4',
      ), // 0.9.5+2 BSD-3-Clause
      (
        'file_selector_platform_interface',
        '1c16df050b1d003b7ab39837586ea37d6e0dc864b2e8fe43c8ff7caceffa97e4',
      ), // 2.7.0 BSD-3-Clause
      (
        'file_selector_windows',
        '1c16df050b1d003b7ab39837586ea37d6e0dc864b2e8fe43c8ff7caceffa97e4',
      ), // 0.9.3+6 BSD-3-Clause
      (
        'json_annotation',
        'fdb0a6ccce252b05d3ebb85cf41f9356322d5e8ddb37ed0e1f111d5872a4473b',
      ), // 4.12.0 BSD-3-Clause
      (
        'path_provider',
        '1c16df050b1d003b7ab39837586ea37d6e0dc864b2e8fe43c8ff7caceffa97e4',
      ), // 2.1.6 BSD-3-Clause
      (
        'path_provider_android',
        '1c16df050b1d003b7ab39837586ea37d6e0dc864b2e8fe43c8ff7caceffa97e4',
      ), // 2.3.1 BSD-3-Clause
      (
        'path_provider_foundation',
        '1c16df050b1d003b7ab39837586ea37d6e0dc864b2e8fe43c8ff7caceffa97e4',
      ), // 2.6.0 BSD-3-Clause
      (
        'path_provider_linux',
        '1c16df050b1d003b7ab39837586ea37d6e0dc864b2e8fe43c8ff7caceffa97e4',
      ), // 2.2.2 BSD-3-Clause
      (
        'path_provider_platform_interface',
        '1c16df050b1d003b7ab39837586ea37d6e0dc864b2e8fe43c8ff7caceffa97e4',
      ), // 2.1.3 BSD-3-Clause
      (
        'path_provider_windows',
        'b2dfea7ab0058a675a30e3bb36d3a7747546565c370128d10be6d883e117a3a2',
      ), // 2.3.0 BSD-3-Clause, copyright notice variant
      (
        'cross_file',
        '1c16df050b1d003b7ab39837586ea37d6e0dc864b2e8fe43c8ff7caceffa97e4',
      ), // 0.3.5+2 BSD-3-Clause body; Pub.dev metadata unknown
      (
        'jni',
        '53664486029b771b56c9a6809725f15a08f4dd5a5ce151eb3a3ed5a52e179141',
      ), // 1.1.2 BSD-3-Clause
      (
        'plugin_platform_interface',
        'b2dfea7ab0058a675a30e3bb36d3a7747546565c370128d10be6d883e117a3a2',
      ), // 2.1.8 BSD-3-Clause, copyright notice variant
      (
        'code_assets',
        '00c09d79ddff24537cf48ec799e4264cb5dba5123f80ac42ca7c2f32a5098f70',
      ), // 1.2.1 BSD-3-Clause
      (
        'ffi_leak_tracker',
        '59801726fc3375779531735312634ef1c2eed470cb0160daa1667dda3e519d42',
      ), // 0.1.2 BSD-3-Clause with license-title line
      (
        'hooks',
        '00c09d79ddff24537cf48ec799e4264cb5dba5123f80ac42ca7c2f32a5098f70',
      ), // 2.0.2 BSD-3-Clause body; Pub.dev metadata unknown
      (
        'jni_flutter',
        'd6b499d3653fc8550f3daa7bccfae1fc993a729afff69633a8c1afbb77c96c08',
      ), // 1.0.4+1 BSD-3-Clause
      (
        'jni_util',
        'd6b499d3653fc8550f3daa7bccfae1fc993a729afff69633a8c1afbb77c96c08',
      ), // 1.0.0 BSD-3-Clause
      (
        'objective_c',
        '055e8d59d98eec50f62953071daa1ae44ddfa80d43eb76e11d43b0b285656031',
      ), // 9.5.0 BSD-3-Clause body; Pub.dev metadata unknown
      (
        'record_use',
        '055e8d59d98eec50f62953071daa1ae44ddfa80d43eb76e11d43b0b285656031',
      ), // 0.6.0 BSD-3-Clause
      (
        'xdg_directories',
        'b2dfea7ab0058a675a30e3bb36d3a7747546565c370128d10be6d883e117a3a2',
      ), // 1.1.0 BSD-3-Clause, copyright notice variant
      (
        'args',
        'df29899a60d13da8bf380129e741ef1a239cb7ee3a3fe5a802d2a1fea7670b00',
      ), // 2.7.0 BSD-3-Clause
      (
        'async',
        '4f31d21986fa3cd04dcf6b832c80b0286138171813a685b8ab12d654612a5523',
      ), // 2.13.1 BSD-3-Clause
      (
        'characters',
        'f7864e97fa9193a33ca94ac10e64c64ee64c91b2baf124a0d5c79aeee7caf452',
      ), // 1.4.1 BSD-3-Clause
      (
        'clock',
        '0ffddef9e48f8a09aed5caf2d44f7ba1c1be2d9b8e0a6f693b1635b2d5566645',
      ), // 1.1.3 Apache-2.0, full text and appendix
      (
        'collection',
        '4f31d21986fa3cd04dcf6b832c80b0286138171813a685b8ab12d654612a5523',
      ), // 1.19.1 BSD-3-Clause
      (
        'http',
        '5f14aa861adda1518a6309d8daae54147b26b4616002953934a90738d54b08c5',
      ), // 1.6.0 BSD-3-Clause
      (
        'http_parser',
        '5f14aa861adda1518a6309d8daae54147b26b4616002953934a90738d54b08c5',
      ), // 4.1.2 BSD-3-Clause
      (
        'logging',
        'df29899a60d13da8bf380129e741ef1a239cb7ee3a3fe5a802d2a1fea7670b00',
      ), // 1.3.0 BSD-3-Clause
      (
        'material_color_utilities',
        '33d0d686f37999e6ea09b87e506102ef301f11ac76eeca1ce1a88f191f2653bb',
      ), // 0.13.0 Apache-2.0, full text and package appendix
      (
        'meta',
        '38dd2067d2d31ecdcaa3cf262bbadc70edb397fbef64206ac7d5f3f2b53b4952',
      ), // 1.18.3 BSD-3-Clause
      (
        'package_config',
        'f7864e97fa9193a33ca94ac10e64c64ee64c91b2baf124a0d5c79aeee7caf452',
      ), // 2.2.0 BSD-3-Clause
      (
        'path',
        '5f14aa861adda1518a6309d8daae54147b26b4616002953934a90738d54b08c5',
      ), // 1.9.1 BSD-3-Clause
      (
        'platform',
        'fdb0a6ccce252b05d3ebb85cf41f9356322d5e8ddb37ed0e1f111d5872a4473b',
      ), // 3.2.0 BSD-3-Clause, with All rights reserved text
      (
        'pub_semver',
        '5f14aa861adda1518a6309d8daae54147b26b4616002953934a90738d54b08c5',
      ), // 2.2.1 BSD-3-Clause
      (
        'source_span',
        '5f14aa861adda1518a6309d8daae54147b26b4616002953934a90738d54b08c5',
      ), // 1.10.2 BSD-3-Clause
      (
        'string_scanner',
        '5f14aa861adda1518a6309d8daae54147b26b4616002953934a90738d54b08c5',
      ), // 1.4.1 BSD-3-Clause
      (
        'term_glyph',
        'd17b393b9faa7742797982991327486d1f7ff8dfd95ef3dce83d017283222f22',
      ), // 1.2.2 BSD-3-Clause
      (
        'typed_data',
        '4f31d21986fa3cd04dcf6b832c80b0286138171813a685b8ab12d654612a5523',
      ), // 1.4.0 BSD-3-Clause
      (
        'vector_math',
        '1c16df050b1d003b7ab39837586ea37d6e0dc864b2e8fe43c8ff7caceffa97e4',
      ), // 2.4.0 full BSD-3-Clause text; Pub.dev metadata unknown
      (
        'web',
        '78c350049541fea91b2870c234af89477cf9eaac8f65ab987236bd7c4f6d0238',
      ), // 1.1.2 BSD-3-Clause
      (
        'yaml',
        '3de266935886bc204b4dc4b12e511bcecd7fd7aff3b6b44ed08b87d7a5d8f9e9',
      ), // 3.1.4 MIT, includes both copyright lines
      (
        'posix',
        '7758ad1f6f776fe0494ae469b3457be83994c6dcd4e88b212aaee1ac9107ab9f',
      ), // 6.5.4 MIT
      (
        'sodium',
        '39fde6d7eb35c160ba246b797e0f9fc75afb53fef8bb8035b043aa155df06367',
      ), // BSD-3-Clause
      (
        'libsodium',
        'c212b0372fbdacdd9447ea6e279570622ca01c28bf54bd116a738889e57efc4f',
      ), // ISC
      (
        'win32',
        '4b526277a9e26ebb309f6f2ca366c02cc339508a0a5da0b4e7b118d63575ac5f',
      ), // 6.4.0 BSD-3-Clause
    ]) {
      expect(
        sha256.convert(utf8.encode(await notice(package))).toString(),
        digest,
        reason: 'complete $package notice',
      );
    }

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
