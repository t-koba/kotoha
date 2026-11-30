import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

const _domains = <String>[
  'file',
  'database',
  'sharedpref',
  'external',
  'root',
  'device_file',
  'device_database',
  'device_sharedpref',
  'device_root',
];

// Comments are not declarations: removing them keeps only rules an XML parser
// would see. No dependency or second policy checker is introduced.
String _liveXml(String source) =>
    source.replaceAll(RegExp(r'<!--[\s\S]*?-->'), '');

Map<String, String> _attributes(Match tag) {
  final attributes = <String, String>{};
  for (final attribute in RegExp(
    r'([\w:.-]+)\s*=\s*"([^"]*)"',
  ).allMatches(tag.group(0)!)) {
    attributes[attribute.group(1)!] = attribute.group(2)!;
  }
  return attributes;
}

/// Matches only elements whose immediate parent is [parent]. Nested rules are
/// not equivalent to a direct rule in either Android XML section.
List<Match> _directChildren(String body, String parent, String name) {
  final found = <Match>[];
  final stack = <String>[parent];
  for (final token in RegExp(
    r'<(/?)([A-Za-z][\w:.-]*)([^>]*)>',
  ).allMatches(body)) {
    final closing = token.group(1) == '/';
    final tag = token.group(2)!;
    final selfClosing = token.group(3)!.trimRight().endsWith('/');
    if (closing) {
      if (stack.isEmpty || stack.removeLast() != tag) return const <Match>[];
      continue;
    }
    if (stack.isNotEmpty && stack.last == parent && tag == name) {
      found.add(token);
    }
    if (!selfClosing) stack.add(tag);
  }
  return stack.length == 1 ? found : const <Match>[];
}

bool _declaresRequiredExclusions(String source) {
  final rules = _liveXml(source);
  if (RegExp(r'<include\b').hasMatch(rules)) return false;
  for (final section in ['cloud-backup', 'device-transfer']) {
    final match = RegExp('<$section\\b[^>]*>([\\s\\S]*?)</$section>')
        .firstMatch(rules);
    if (match == null) return false;
    final body = match.group(1)!;
    if (RegExp(r'<include\b').hasMatch(body)) return false;
    final found = <String>{};
    for (final tag in _directChildren(body, section, 'exclude')) {
      final attributes = _attributes(tag);
      if (attributes['path'] != '.') return false;
      final domain = attributes['domain'];
      if (domain != null) found.add(domain);
    }
    for (final domain in _domains) {
      if (!found.contains(domain)) return false;
    }
  }
  return true;
}

void main() {
  // Source-level invariant: the documented default is declared in the live
  // manifest application tag, and this check stays limited to that declaration.
  test('Android manifest application tag declares allowBackup=false', () {
    final manifest = _liveXml(
      File('android/app/src/main/AndroidManifest.xml').readAsStringSync(),
    );
    final application = RegExp(r'<application\b[^>]*>').firstMatch(manifest);
    expect(application, isNotNull);
    final attributes = _attributes(application!);
    expect(attributes['android:allowBackup'], 'false');
    expect(
      attributes['android:dataExtractionRules'],
      '@xml/data_extraction_rules',
    );
    expect(attributes['android:fullBackupContent'], 'false');
  });

  test(
    'Android backup rules exclude every documented domain from transfer',
    () {
      final rulesSource = File(
        'android/app/src/main/res/xml/data_extraction_rules.xml',
      ).readAsStringSync();
      expect(_declaresRequiredExclusions(rulesSource), isTrue);

      // A commented-out rule parses as no rule at all.
      final commented = rulesSource.replaceFirst(
        '<exclude domain="file" path="." />',
        '<!-- <exclude domain="file" path="." /> -->',
      );
      expect(_declaresRequiredExclusions(commented), isFalse);

      // A rule nested under an unrelated element is not a direct child of the
      // section and cannot stand in for its documented exclusion.
      final nested = rulesSource.replaceFirst(
        '<exclude domain="file" path="." />',
        '<wrapper><exclude domain="file" path="." /></wrapper>',
      );
      expect(_declaresRequiredExclusions(nested), isFalse);

      expect(
        File('android/app/src/main/res/xml/backup_rules.xml').existsSync(),
        isFalse,
      );
    },
  );
}
