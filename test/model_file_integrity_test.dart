import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kotoha/editor_config.dart';
import 'package:kotoha/model_file_integrity.dart';
import 'package:kotoha/model_terms_import.dart';

/// Minimal in-memory platform channel: only encoded replies cross this edge.
class _FakeMessenger extends BinaryMessenger {
  Future<ByteData?> Function(ByteData message)? onSend;
  int calls = 0;
  MethodCall? lastCall;

  @override
  Future<ByteData?> send(String channel, ByteData? message) async {
    calls++;
    expect(channel, 'org.kotoha/model_package');
    lastCall = const StandardMethodCodec().decodeMethodCall(message!);
    return onSend?.call(message);
  }

  // Required by BinaryMessenger; this fake only exercises send().
  // ignore: deprecated_member_use
  @override
  Future<void> handlePlatformMessage(
    String channel,
    ByteData? data,
    PlatformMessageResponseCallback? callback,
  ) async {}

  @override
  void setMessageHandler(String channel, MessageHandler? handler) {}
}

void main() {
  const codec = StandardMethodCodec();
  const file = DeclaredModelFile(
    path: 'weights/model.gguf',
    role: 'weights',
    sizeBytes: 1288490188,
    sha256: 'ab',
  );

  late _FakeMessenger messenger;
  late ModelFileIntegrity verifier;

  setUp(() {
    messenger = _FakeMessenger();
    verifier = ModelFileIntegrity(
      channel: MethodChannel('org.kotoha/model_package', codec, messenger),
    );
  });

  test('deployment defaults preserve model verification bounds', () {
    expect(modelVerificationMaxFiles, 64);
    expect(modelVerificationMaxFileBytes, 2 * 1024 * 1024 * 1024);
    expect(modelVerificationMaxTotalBytes, 4 * 1024 * 1024 * 1024);
  });

  test('policy owns file-count, per-file and aggregate checks', () {
    const policy = ModelFileIntegrityPolicy(
      maxFiles: 2,
      maxFileBytes: 10,
      maxTotalBytes: 15,
    );
    const small = DeclaredModelFile(
      path: 'a.bin',
      role: 'weights',
      sizeBytes: 8,
      sha256: 'ab',
    );
    const tooLarge = DeclaredModelFile(
      path: 'b.bin',
      role: 'weights',
      sizeBytes: 11,
      sha256: 'ab',
    );

    expect(policy.allowsFiles(const [small]), isTrue);
    expect(policy.allowsFiles(const [tooLarge]), isFalse);
    expect(policy.allowsFiles(const [small, small]), isFalse);
    expect(policy.allowsFiles(const [small, small, small]), isFalse);
    expect(policy.allowsFiles(const []), isFalse);
  });

  test('matching native reply verifies and sends metadata only', () async {
    messenger.onSend = (message) async => codec.encodeSuccessEnvelope(true);

    expect(await verifier.verify(const [file]), isTrue);
    expect(messenger.calls, 1);
    expect(messenger.lastCall!.method, 'verifyFiles');
    final args = messenger.lastCall!.arguments as Map<dynamic, dynamic>;
    final declared = (args['files'] as List).single as Map<dynamic, dynamic>;
    expect(declared, {
      'path': 'weights/model.gguf',
      'sizeBytes': 1288490188,
      'sha256': 'ab',
    });
    expect(args['maxFiles'], 64);
    expect(args['maxFileBytes'], 2 * 1024 * 1024 * 1024);
    expect(args['maxTotalBytes'], 4 * 1024 * 1024 * 1024);
    // No bytes are included in the platform call.
    expect(declared.values.any((value) => value is Uint8List), isFalse);
  });

  test('configured policy is forwarded and constrains the request', () async {
    const small = DeclaredModelFile(
      path: 'weights/small.gguf',
      role: 'weights',
      sizeBytes: 16,
      sha256: 'ab',
    );
    verifier = ModelFileIntegrity(
      channel: MethodChannel('org.kotoha/model_package', codec, messenger),
      policy: const ModelFileIntegrityPolicy(
        maxFiles: 2,
        maxFileBytes: 16,
        maxTotalBytes: 16,
      ),
    );
    messenger.onSend = (message) async => codec.encodeSuccessEnvelope(true);

    expect(await verifier.verify(const [small]), isTrue);
    final args = messenger.lastCall!.arguments as Map<dynamic, dynamic>;
    expect(args['maxFiles'], 2);
    expect(args['maxFileBytes'], 16);
    expect(args['maxTotalBytes'], 16);

    expect(await verifier.verify(const [small, small]), isFalse);
    expect(messenger.calls, 1);
  });

  test('invalid policy fails closed without a platform call', () async {
    verifier = ModelFileIntegrity(
      channel: MethodChannel('org.kotoha/model_package', codec, messenger),
      policy: const ModelFileIntegrityPolicy(
        maxFiles: 0,
        maxFileBytes: 16,
        maxTotalBytes: 16,
      ),
    );
    expect(await verifier.verify(const [file]), isFalse);
    expect(messenger.calls, 0);
  });

  test('hash mismatch replies false', () async {
    messenger.onSend = (message) async => codec.encodeSuccessEnvelope(false);
    expect(await verifier.verify(const [file]), isFalse);
  });

  test('size mismatch replies false', () async {
    messenger.onSend = (message) async => codec.encodeSuccessEnvelope(false);
    const wrongSize = DeclaredModelFile(
      path: 'weights/model.gguf',
      role: 'weights',
      sizeBytes: 9,
      sha256: 'ab',
    );
    expect(await verifier.verify(const [wrongSize]), isFalse);
    final args = messenger.lastCall!.arguments as Map<dynamic, dynamic>;
    final declared = (args['files'] as List).single as Map<dynamic, dynamic>;
    expect(declared['sizeBytes'], 9);
  });

  test('platform exception fails closed', () async {
    messenger.onSend = (message) async =>
        codec.encodeErrorEnvelope(code: 'released', message: 'cancelled');
    expect(await verifier.verify(const [file]), isFalse);
  });

  test('thrown platform error fails closed', () async {
    messenger.onSend = (message) async => throw MissingPluginException();
    expect(await verifier.verify(const [file]), isFalse);
  });

  test('false and unexpected replies fail closed', () async {
    messenger.onSend = (message) async => codec.encodeSuccessEnvelope('true');
    expect(await verifier.verify(const [file]), isFalse);
    messenger.onSend = (message) async => codec.encodeSuccessEnvelope(null);
    expect(await verifier.verify(const [file]), isFalse);
  });

  test(
    'an empty declaration list fails closed without a platform call',
    () async {
      expect(await verifier.verify(const []), isFalse);
      expect(messenger.calls, 0);
    },
  );
}
