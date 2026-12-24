import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kotoha/model_package_android.dart';
import 'package:kotoha/model_terms_import.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('org.kotoha/model_package');

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  test(
    'stored identity keeps signed and user-local provenance distinct',
    () async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            expect(call.method, 'listStored');
            return {
              'items': [
                {
                  'manifestDigest': 'a' * 64,
                  'signatureSha256': 'c' * 64,
                  'termsDigest': 'd' * 64,
                  'provenance': 'deployment_signed',
                  'modelId': 'signed.model',
                },
                {
                  'manifestDigest': 'b' * 64,
                  'signatureSha256': null,
                  'termsDigest': 'e' * 64,
                  'provenance': 'user_local',
                  'modelId': 'local.model',
                },
              ],
              'hasMore': false,
            };
          });

      final page = await AndroidPackageReader.listStored();
      expect(page.items, [
        (
          manifestDigest: 'a' * 64,
          termsDigest: 'd' * 64,
          signatureSha256: 'c' * 64,
          provenance: ModelPackageProvenance.deploymentSigned,
          modelId: 'signed.model',
        ),
        (
          manifestDigest: 'b' * 64,
          termsDigest: 'e' * 64,
          signatureSha256: null,
          provenance: ModelPackageProvenance.userLocal,
          modelId: 'local.model',
        ),
      ]);
    },
  );

  test('selected package reader requests a bounded relative file', () async {
    MethodCall? observed;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          observed = call;
          return Uint8List.fromList([1, 2, 3]);
        });

    final bytes = await const AndroidSelectedPackageReader().readDirectoryFile(
      'LICENSE/en',
      16384,
    );
    expect(bytes, [1, 2, 3]);
    expect(observed?.method, 'readSelectedFile');
    expect(observed?.arguments, {'path': 'LICENSE/en', 'maxBytes': 16384});
  });

  test(
    'rejects provenance and signature combinations that misstate origin',
    () async {
      final invalidRows = [
        {
          'manifestDigest': 'a' * 64,
          'signatureSha256': null,
          'termsDigest': 'd' * 64,
          'provenance': 'deployment_signed',
          'modelId': 'model',
        },
        {
          'manifestDigest': 'a' * 64,
          'signatureSha256': 'c' * 64,
          'termsDigest': 'd' * 64,
          'provenance': 'user_local',
          'modelId': 'model',
        },
        {
          'manifestDigest': 'a' * 64,
          'signatureSha256': null,
          'termsDigest': 'd' * 64,
          'provenance': 'unknown',
          'modelId': 'model',
        },
      ];
      for (final row in invalidRows) {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(
              channel,
              (call) async => {
                'items': [row],
                'hasMore': false,
              },
            );
        await expectLater(
          AndroidPackageReader.listStored(),
          throwsA(isA<FormatException>()),
        );
      }
    },
  );
}
