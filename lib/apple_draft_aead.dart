import 'dart:ffi';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

import 'draft_envelope.dart';

/// CommonCrypto AES-256-GCM. Native symbols are resolved only on Apple hosts.
final class AppleDraftAead implements DraftEnvelopeAead, DraftNonceGenerator {
  const AppleDraftAead();

  @override
  int get nonceLength => 12;

  @override
  int get tagLength => 16;

  @override
  Uint8List next(int length) {
    if (length != nonceLength) {
      throw const DraftEnvelopeException('invalid nonce length');
    }
    return appleRandomBytes(length);
  }

  @override
  Uint8List seal({
    required Uint8List key,
    required Uint8List nonce,
    required Uint8List associatedData,
    required Uint8List plaintext,
  }) => _crypt(key, nonce, associatedData, plaintext, null)!;

  @override
  Uint8List? open({
    required Uint8List key,
    required Uint8List nonce,
    required Uint8List associatedData,
    required Uint8List ciphertextWithTag,
  }) {
    final length = ciphertextWithTag.length - tagLength;
    if (length < 0) throw const DraftEnvelopeException('truncated tag');
    return _crypt(
      key,
      nonce,
      associatedData,
      Uint8List.sublistView(ciphertextWithTag, 0, length),
      Uint8List.sublistView(ciphertextWithTag, length),
    );
  }

  Uint8List? _crypt(
    Uint8List key,
    Uint8List nonce,
    Uint8List aad,
    Uint8List input,
    Uint8List? inputTag,
  ) {
    if (key.length != 32) {
      throw const DraftEnvelopeException('invalid AES-256 key length');
    }
    if (nonce.length != nonceLength) {
      throw const DraftEnvelopeException('invalid nonce length');
    }
    _requireApple();
    final decrypt = inputTag != null;
    try {
      return using((arena) {
        final ref = arena<Pointer<Void>>();
        // CommonCryptor: decrypt/encrypt, GCM, AES, no padding. GCM takes
        // its IV separately, with an explicit byte count.
        _check(
          _cc.create(
            decrypt ? 1 : 0,
            11,
            0,
            0,
            nullptr,
            _bytes(arena, key.length, key),
            key.length,
            nullptr,
            0,
            0,
            0,
            ref,
          ),
        );
        final ctx = ref.value;
        try {
          _check(
            _cc.setIV(ctx, _bytes(arena, nonce.length, nonce), nonce.length),
          );
          _check(_cc.addAAD(ctx, _bytes(arena, aad.length, aad), aad.length));
          final length = input.length;
          final output = _bytes(arena, length);
          // CCCryptorUpdate is the exported symbol; the GCMEncrypt/GCMDecrypt
          // spellings are header inlines over it and may not be exported.
          final moved = arena<Size>();
          _check(
            _cc.update(
              ctx,
              _bytes(arena, length, input),
              length,
              output,
              length,
              moved,
            ),
          );
          if (moved.value != length) {
            throw const DraftEnvelopeException('CommonCrypto GCM failed');
          }
          final tag = _bytes(arena, tagLength, inputTag);
          // Finalize verifies the supplied tag on decrypt. The older Final
          // computes a tag instead and must not be substituted here.
          final status = _cc.finalize(ctx, tag, tagLength);
          // CCCryptorGCMFinalize maps every corecrypto failure to
          // kCCUnspecifiedError (-4308), including tag mismatch; it never
          // returns kCCDecodeError (-4304), kept for other implementations.
          // On decrypt any such failure releases no plaintext: authentication
          // failed. Other statuses are programming/provider errors.
          const unspecifiedError = -4308;
          const decodeError = -4304;
          if (decrypt &&
              (status == unspecifiedError || status == decodeError)) {
            return null;
          }
          _check(status);
          final result = Uint8List(length + (decrypt ? 0 : tagLength));
          result.setAll(0, output.asTypedList(length));
          if (!decrypt) result.setAll(length, tag.asTypedList(tagLength));
          return result;
        } finally {
          _cc.release(ctx);
        }
      });
    } on ArgumentError {
      throw const DraftEnvelopeException('CommonCrypto GCM unavailable');
    }
  }
}

void _requireApple() {
  if (!Platform.isMacOS && !Platform.isIOS) {
    throw const DraftEnvelopeException('CommonCrypto requires macOS or iOS');
  }
}

void _check(int status) {
  if (status != 0) {
    throw const DraftEnvelopeException('CommonCrypto GCM failed');
  }
}

Pointer<Uint8> _bytes(Arena arena, int length, [Uint8List? input]) {
  final buffer = arena<Uint8>(max(1, length));
  final bytes = buffer.asTypedList(length);
  arena.onReleaseAll(() => bytes.fillRange(0, length, 0));
  if (input != null) bytes.setAll(0, input);
  return buffer;
}

/// Security.framework provides both draft keys and nonces. Use Dart's
/// system-backed secure RNG only if the symbol cannot be resolved, never
/// to mask an error returned by SecRandomCopyBytes.
Uint8List appleRandomBytes(int length) {
  _requireApple();
  if (length <= 0 || length > 32) {
    throw const DraftEnvelopeException('invalid random length');
  }
  final copy = _randomCopy;
  if (copy == null) {
    try {
      final random = Random.secure();
      final bytes = Uint8List(length);
      for (var i = 0; i < length; i++) {
        bytes[i] = random.nextInt(256);
      }
      return bytes;
    } catch (_) {
      throw const DraftEnvelopeException('secure random unavailable');
    }
  }
  return using((arena) {
    final buffer = _bytes(arena, length);
    if (copy(nullptr, length, buffer) != 0) {
      throw const DraftEnvelopeException('SecRandomCopyBytes failed');
    }
    return Uint8List.fromList(buffer.asTypedList(length));
  });
}

final _randomCopy = () {
  final process = DynamicLibrary.process();
  if (!process.providesSymbol('SecRandomCopyBytes')) return null;
  return process.lookupFunction<
    Int32 Function(Pointer<Void>, Size, Pointer<Uint8>),
    int Function(Pointer<Void>, int, Pointer<Uint8>)
  >('SecRandomCopyBytes');
}();

typedef _Context = Pointer<Void>;
typedef _Buffer = Pointer<Uint8>;
typedef _DataNative = Int32 Function(_Context, _Buffer, Size);
typedef _Data = int Function(_Context, _Buffer, int);
typedef _UpdateNative = Int32 Function(
  _Context,
  _Buffer,
  Size,
  _Buffer,
  Size,
  Pointer<Size>,
);
typedef _Update = int Function(
  _Context,
  _Buffer,
  int,
  _Buffer,
  int,
  Pointer<Size>,
);

final _cc = () {
  if (Platform.isMacOS) {
    try {
      return _CommonCrypto(
        DynamicLibrary.open('/usr/lib/libcommonCrypto.dylib'),
      );
    } on ArgumentError {
      // Also available via libSystem in the process image.
    }
  }
  return _CommonCrypto(DynamicLibrary.process());
}();

final class _CommonCrypto {
  _CommonCrypto(DynamicLibrary lib)
    : create = lib
          .lookupFunction<
            Int32 Function(
              Uint32,
              Uint32,
              Uint32,
              Uint32,
              _Buffer,
              _Buffer,
              Size,
              _Buffer,
              Size,
              Int32,
              Uint32,
              Pointer<_Context>,
            ),
            int Function(
              int,
              int,
              int,
              int,
              _Buffer,
              _Buffer,
              int,
              _Buffer,
              int,
              int,
              int,
              Pointer<_Context>,
            )
          >('CCCryptorCreateWithMode'),
      setIV = lib.lookupFunction<_DataNative, _Data>('CCCryptorGCMSetIV'),
      addAAD = lib.lookupFunction<_DataNative, _Data>('CCCryptorGCMAddAAD'),
      update = lib.lookupFunction<_UpdateNative, _Update>('CCCryptorUpdate'),
      finalize = lib.lookupFunction<_DataNative, _Data>('CCCryptorGCMFinalize'),
      release = lib
          .lookupFunction<Int32 Function(_Context), int Function(_Context)>(
            'CCCryptorRelease',
          );

  final int Function(
    int,
    int,
    int,
    int,
    _Buffer,
    _Buffer,
    int,
    _Buffer,
    int,
    int,
    int,
    Pointer<_Context>,
  )
  create;
  final _Data setIV, addAAD, finalize;
  final _Update update;
  final int Function(_Context) release;
}
