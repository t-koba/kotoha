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

// Comments are removed before structural checks; they never count as rules.
String _liveXml(String source) =>
    source.replaceAll(RegExp(r'<!--[\s\S]*?-->'), '');

Map<String, String>? _parseAttributes(String source) {
  final attributes = <String, String>{};
  final pattern = RegExp(r'\s+([A-Za-z_:][\w:.-]*)\s*=\s*"([^"]*)"');
  var offset = 0;
  for (final match in pattern.allMatches(source)) {
    if (source.substring(offset, match.start).trim().isNotEmpty) return null;
    final name = match.group(1)!;
    if (attributes.containsKey(name)) return null;
    attributes[name] = match.group(2)!;
    offset = match.end;
  }
  if (source.substring(offset).trim().isNotEmpty) return null;
  return attributes;
}

Map<String, String>? _attributes(Match tag) {
  final parsed = RegExp(r'^<([A-Za-z][\w:.-]*)([^>]*)>$')
      .firstMatch(tag.group(0)!);
  if (parsed == null) return null;
  var source = parsed.group(2)!;
  if (_isSelfClosing(source)) source = source.substring(0, source.length - 1);
  return _parseAttributes(source);
}

bool _isSelfClosing(String tail) {
  if (!tail.endsWith('/')) return false;
  var quoted = false;
  for (var index = 0; index < tail.length - 1; index++) {
    if (tail[index] == '"') quoted = !quoted;
  }
  return !quoted;
}

class _XmlElement {
  _XmlElement(this.name, this.attributes);

  final String name;
  final Map<String, String> attributes;
  final List<_XmlElement> children = [];
}

/// Parses the small, comment-free XML subset used by this policy file.
///
/// Unknown declarations, malformed tags, text nodes, and multiple roots fail
/// closed instead of being mistaken for the expected backup hierarchy.
_XmlElement? _parseBackupRules(String source) {
  var xml = _liveXml(source);
  if (xml.contains('<!--') || xml.contains('-->')) return null;
  xml = xml.replaceFirst(RegExp(r'^\s*<\?xml\b[^?]*\?>'), '');

  final stack = <_XmlElement>[];
  final tags = RegExp(r'<(/?)([A-Za-z][\w:.-]*)([^>]*)>');
  _XmlElement? root;
  var offset = 0;
  for (final tag in tags.allMatches(xml)) {
    final text = xml.substring(offset, tag.start);
    if (text.contains('<') || text.trim().isNotEmpty) return null;

    final closing = tag.group(1) == '/';
    final name = tag.group(2)!;
    final tail = tag.group(3)!;
    if (closing) {
      if (tail.trim().isNotEmpty || stack.isEmpty || stack.last.name != name) {
        return null;
      }
      stack.removeLast();
    } else {
      final attributes = _attributes(tag);
      if (attributes == null) return null;
      final element = _XmlElement(name, attributes);
      if (stack.isEmpty) {
        if (root != null) return null;
        root = element;
      } else {
        stack.last.children.add(element);
      }
      if (!_isSelfClosing(tail)) stack.add(element);
    }
    offset = tag.end;
  }

  final trailing = xml.substring(offset);
  if (trailing.contains('<') ||
      trailing.trim().isNotEmpty ||
      stack.isNotEmpty) {
    return null;
  }
  return root;
}

bool _declaresRequiredExclusions(String source) {
  final root = _parseBackupRules(source);
  if (root == null ||
      root.name != 'data-extraction-rules' ||
      root.attributes.isNotEmpty ||
      root.children.length != 2) {
    return false;
  }

  final sections = <String, _XmlElement>{};
  for (final child in root.children) {
    if ((child.name != 'cloud-backup' && child.name != 'device-transfer') ||
        child.attributes.isNotEmpty ||
        sections.containsKey(child.name)) {
      return false;
    }
    sections[child.name] = child;
  }

  for (final name in ['cloud-backup', 'device-transfer']) {
    final section = sections[name];
    if (section == null || section.children.length != _domains.length) {
      return false;
    }
    final found = <String>{};
    for (final exclude in section.children) {
      if (exclude.name != 'exclude' ||
          exclude.children.isNotEmpty ||
          exclude.attributes.length != 2 ||
          exclude.attributes['path'] != '.') {
        return false;
      }
      final domain = exclude.attributes['domain'];
      if (domain == null || !_domains.contains(domain) || !found.add(domain)) {
        return false;
      }
    }
    if (found.length != _domains.length) return false;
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
    expect(attributes, isNotNull);
    final applicationAttributes = attributes!;
    expect(applicationAttributes['android:allowBackup'], 'false');
    expect(
      applicationAttributes['android:dataExtractionRules'],
      '@xml/data_extraction_rules',
    );
    expect(applicationAttributes['android:fullBackupContent'], 'false');
  });

  test('Android extraction XML has exact direct exclusion rules', () {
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

    final wrappedSection = rulesSource
        .replaceFirst('<cloud-backup>', '<wrapper><cloud-backup>')
        .replaceFirst('</cloud-backup>', '</cloud-backup></wrapper>');
    expect(_declaresRequiredExclusions(wrappedSection), isFalse);

    final wrongRoot = rulesSource
        .replaceFirst('<data-extraction-rules>', '<backup-rules>')
        .replaceFirst('</data-extraction-rules>', '</backup-rules>');
    expect(_declaresRequiredExclusions(wrongRoot), isFalse);

    final wrongPath = rulesSource.replaceFirst(
      '<exclude domain="file" path="." />',
      '<exclude domain="file" path="other" />',
    );
    expect(_declaresRequiredExclusions(wrongPath), isFalse);

    final duplicateDomain = rulesSource.replaceFirst(
      '</cloud-backup>',
      '<exclude domain="file" path="." />\n    </cloud-backup>',
    );
    expect(_declaresRequiredExclusions(duplicateDomain), isFalse);

    expect(
      File('android/app/src/main/res/xml/backup_rules.xml').existsSync(),
      isFalse,
    );
  });
}
