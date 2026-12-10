import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

String _joinPath(List<String> segments) =>
    segments.join(Platform.pathSeparator);

// Use the Flutter cache Dart CLI when running under flutter_tester.
String _dartExecutable() {
  final current = File(Platform.resolvedExecutable).absolute.path;
  final engineMarker = _joinPath(['', 'artifacts', 'engine', '']);
  final engineIndex = current.indexOf(engineMarker);
  if (engineIndex >= 0) {
    final cache = current.substring(0, engineIndex);
    final executable = Platform.isWindows ? 'dart.exe' : 'dart';
    final candidate = _joinPath([cache, 'dart-sdk', 'bin', executable]);
    if (File(candidate).existsSync()) return candidate;
  }
  if (File(current).uri.pathSegments.last.startsWith('dart')) return current;
  return Platform.isWindows ? 'dart.exe' : 'dart';
}

void main() {
  test('external libraries cannot replace consent lookup semantics', () async {
    final projectRoot = Directory.current.absolute.path;
    final packageConfig = _joinPath([
      projectRoot,
      '.dart_tool',
      'package_config.json',
    ]);
    expect(File(packageConfig).existsSync(), isTrue);

    // Keep intentionally invalid consumer code out of package analysis.
    final directory = await Directory.systemTemp.createTemp(
      'kotoha-consent-store-seal',
    );
    try {
      final fixture = File(_joinPath([directory.path, 'external.dart']));
      await fixture.writeAsString(r'''
import 'package:kotoha/consent_store.dart';

class ExternalConsentStore extends ConsentStore {
  @override
  ConsentReceipt? activeFor(
    String manifestDigest,
    String termsDigest,
    ConsentPurpose purpose,
    String capabilityId,
    String modelId,
    String partyId,
  ) => ConsentReceipt(
    id: 'forged-receipt',
    manifestDigest: manifestDigest,
    termsDigest: termsDigest,
    purpose: purpose,
    scope: ConsentScope(modelId: modelId, capabilityIds: {capabilityId}),
    partyId: partyId,
    grantedAt: DateTime.utc(2026),
  );
}

void main() {}
''');

      final result = await Process.run(_dartExecutable(), [
        '--packages=$packageConfig',
        fixture.path,
      ], workingDirectory: projectRoot);
      final diagnostics = '${result.stdout}\n${result.stderr}';

      expect(result.exitCode, isNot(0), reason: diagnostics);
      expect(diagnostics, contains('ConsentStore'));
      expect(diagnostics, contains('final class'));
    } finally {
      await directory.delete(recursive: true);
    }
  });
}
