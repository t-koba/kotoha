import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

import 'draft_envelope.dart';

/// Windows CNG AES-256-GCM and the system-preferred CNG random generator.
/// Use the same provider for both boundaries of [DraftEnvelopeCodec]. Importing
/// this library is safe on other platforms; operations require Windows.
final class WindowsDraftAead implements DraftEnvelopeAead, DraftNonceGenerator {
  const WindowsDraftAead();

  @override
  int get nonceLength => 12;

  @override
  int get tagLength => 16;

  @override
  Uint8List next(int length) {
    if (length != nonceLength) {
      throw const DraftEnvelopeException('invalid nonce length');
    }
    return windowsCngRandomBytes(length);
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
    // The CNG ABI represents data and AAD lengths as ULONGs.
    final length = input.length;
    if (length > 0xffffffff || aad.length > 0xffffffff) {
      throw const DraftEnvelopeException('CNG buffer length out of range');
    }
    final decrypt = inputTag != null;
    final crypt = decrypt ? _cng.decrypt : _cng.encrypt;
    return _withNativeMemory((arena) {
      // In authenticated mode CNG processes a zero-length payload (including
      // its tag) when both buffers are null. A lone null output queries size.
      final source = length == 0 ? nullptr : _nativeBytes(arena, length, input);
      final output = length == 0 ? nullptr : _nativeBytes(arena, length);
      final tag = _nativeBytes(arena, tagLength, inputTag);
      final info = arena<_AuthInfo>();
      // One-shot authenticated mode: no MAC context, chaining flags or counters.
      info.ref
        ..cbSize = sizeOf<_AuthInfo>()
        ..dwInfoVersion = 1
        ..pbNonce = _nativeBytes(arena, nonce.length, nonce)
        ..cbNonce = nonce.length
        ..pbAuthData = aad.isEmpty
            ? nullptr
            : _nativeBytes(arena, aad.length, aad)
        ..cbAuthData = aad.length
        ..pbTag = tag
        ..cbTag = tagLength
        ..pbMacContext = nullptr
        ..cbMacContext = 0
        ..cbAAD = 0
        ..cbData = 0
        ..dwFlags = 0;
      final written = arena<Uint32>();
      final status = _withKey(
        arena,
        key,
        (handle) => crypt(
          handle,
          source,
          length,
          info,
          nullptr,
          0,
          output,
          length,
          written,
          0,
        ),
      );
      const statusAuthTagMismatch = 0xc000a002;
      if (decrypt && status.toUnsigned(32) == statusAuthTagMismatch) {
        return null;
      }
      _check(status, decrypt ? 'decrypt' : 'encrypt');
      if (written.value != length) {
        throw const DraftEnvelopeException('invalid CNG output length');
      }
      final bytes = Uint8List(length + (decrypt ? 0 : tagLength));
      if (length != 0) bytes.setAll(0, output.asTypedList(length));
      if (!decrypt) bytes.setAll(length, tag.asTypedList(tagLength));
      return bytes;
    });
  }

  int _withKey(Arena arena, Uint8List key, int Function(Pointer<Void>) useKey) {
    final algorithm = arena<Pointer<Void>>();
    final handle = arena<Pointer<Void>>();
    final aes = 'AES'.toNativeUtf16(allocator: arena);
    final provider = 'Microsoft Primitive Provider'.toNativeUtf16(
      allocator: arena,
    );
    final property = 'ChainingMode'.toNativeUtf16(allocator: arena);
    const mode = 'ChainingModeGCM';
    final gcm = mode.toNativeUtf16(allocator: arena);
    final secret = _nativeBytes(arena, key.length, key);
    _check(_cng.openAlgorithm(algorithm, aes, provider, 0), 'open AES');
    try {
      _check(
        _cng.setProperty(
          algorithm.value,
          property,
          gcm.cast<Uint8>(),
          (mode.length + 1) * sizeOf<Uint16>(),
          0,
        ),
        'set GCM mode',
      );
      // CNG allocates its own key object and releases it on BCryptDestroyKey.
      _check(
        _cng.generateKey(
          algorithm.value,
          handle,
          nullptr,
          0,
          secret,
          key.length,
          0,
        ),
        'generate key handle',
      );
      try {
        return useKey(handle.value);
      } finally {
        _check(_cng.destroyKey(handle.value), 'destroy key handle');
      }
    } finally {
      _check(_cng.closeAlgorithm(algorithm.value, 0), 'close AES');
    }
  }
}

/// Supplies random bytes from the Windows system-preferred RNG without a
/// provider handle. Shared by draft nonce and explicit key generation.
Uint8List windowsCngRandomBytes(int length) {
  // This boundary only serves the 12-byte envelope nonce and 32-byte AES key.
  if (length <= 0 || length > 32) {
    throw const DraftEnvelopeException('CNG RNG length out of range');
  }
  final genRandom = _cng.genRandom;
  return _withNativeMemory((arena) {
    final bytes = _nativeBytes(arena, length);
    // BCRYPT_USE_SYSTEM_PREFERRED_RNG requires a null algorithm handle.
    const systemPreferredRng = 0x00000002;
    _check(genRandom(nullptr, bytes, length, systemPreferredRng), 'RNG');
    return Uint8List.fromList(bytes.asTypedList(length));
  });
}

T _withNativeMemory<T>(T Function(Arena) useMemory) {
  try {
    return using(useMemory);
  } on ArgumentError {
    throw const DraftEnvelopeException('CNG native memory operation failed');
  }
}

Pointer<Uint8> _nativeBytes(Arena arena, int length, [Uint8List? source]) {
  final buffer = arena<Uint8>(length);
  final bytes = buffer.asTypedList(length);
  // Best effort for our native copies, not CNG internals or the Dart heap.
  arena.onReleaseAll(() => bytes.fillRange(0, length, 0));
  if (source != null) bytes.setAll(0, source);
  return buffer;
}

void _check(int status, String operation) {
  if (status != 0) throw DraftEnvelopeException('CNG $operation failed');
}

// bcrypt.h BCRYPT_AUTHENTICATED_CIPHER_MODE_INFO, with native alignment.
final class _AuthInfo extends Struct {
  @Uint32()
  external int cbSize;
  @Uint32()
  external int dwInfoVersion;
  external Pointer<Uint8> pbNonce;
  @Uint32()
  external int cbNonce;
  external Pointer<Uint8> pbAuthData;
  @Uint32()
  external int cbAuthData;
  external Pointer<Uint8> pbTag;
  @Uint32()
  external int cbTag;
  external Pointer<Uint8> pbMacContext;
  @Uint32()
  external int cbMacContext;
  @Uint32()
  external int cbAAD;
  @Uint64()
  external int cbData;
  @Uint32()
  external int dwFlags;
}

typedef _CryptNative = Int32 Function(
  Pointer<Void>,
  Pointer<Uint8>,
  Uint32,
  Pointer<_AuthInfo>,
  Pointer<Uint8>,
  Uint32,
  Pointer<Uint8>,
  Uint32,
  Pointer<Uint32>,
  Uint32,
);
typedef _Crypt = int Function(
  Pointer<Void>,
  Pointer<Uint8>,
  int,
  Pointer<_AuthInfo>,
  Pointer<Uint8>,
  int,
  Pointer<Uint8>,
  int,
  Pointer<Uint32>,
  int,
);

// Evaluated only when an operation needs CNG. Resolve the complete API before
// acquiring native handles so cleanup does not need further symbol lookups.
final _cng = () {
  if (!Platform.isWindows) {
    throw const DraftEnvelopeException('CNG requires Windows');
  }
  try {
    final dll = DynamicLibrary.open('bcrypt.dll');
    return (
      openAlgorithm: dll
          .lookupFunction<
            Int32 Function(
              Pointer<Pointer<Void>>,
              Pointer<Utf16>,
              Pointer<Utf16>,
              Uint32,
            ),
            int Function(
              Pointer<Pointer<Void>>,
              Pointer<Utf16>,
              Pointer<Utf16>,
              int,
            )
          >('BCryptOpenAlgorithmProvider'),
      closeAlgorithm: dll
          .lookupFunction<
            Int32 Function(Pointer<Void>, Uint32),
            int Function(Pointer<Void>, int)
          >('BCryptCloseAlgorithmProvider'),
      setProperty: dll
          .lookupFunction<
            Int32 Function(
              Pointer<Void>,
              Pointer<Utf16>,
              Pointer<Uint8>,
              Uint32,
              Uint32,
            ),
            int Function(
              Pointer<Void>,
              Pointer<Utf16>,
              Pointer<Uint8>,
              int,
              int,
            )
          >('BCryptSetProperty'),
      generateKey: dll
          .lookupFunction<
            Int32 Function(
              Pointer<Void>,
              Pointer<Pointer<Void>>,
              Pointer<Uint8>,
              Uint32,
              Pointer<Uint8>,
              Uint32,
              Uint32,
            ),
            int Function(
              Pointer<Void>,
              Pointer<Pointer<Void>>,
              Pointer<Uint8>,
              int,
              Pointer<Uint8>,
              int,
              int,
            )
          >('BCryptGenerateSymmetricKey'),
      destroyKey: dll
          .lookupFunction<
            Int32 Function(Pointer<Void>),
            int Function(Pointer<Void>)
          >('BCryptDestroyKey'),
      encrypt: dll.lookupFunction<_CryptNative, _Crypt>('BCryptEncrypt'),
      decrypt: dll.lookupFunction<_CryptNative, _Crypt>('BCryptDecrypt'),
      genRandom: dll
          .lookupFunction<
            Int32 Function(Pointer<Void>, Pointer<Uint8>, Uint32, Uint32),
            int Function(Pointer<Void>, Pointer<Uint8>, int, int)
          >('BCryptGenRandom'),
    );
  } on ArgumentError {
    throw const DraftEnvelopeException('CNG unavailable');
  }
}();
