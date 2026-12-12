import 'dart:async';
import 'dart:math' show min;
import 'dart:typed_data';

import 'package:sodium/sodium_sumo.dart';

typedef BackupProfile = ({String id, int passes, int memoryBytes});

typedef BackupLimits = ({
  BackupProfile profile,
  int maxPasswordBytes,
  int maxAssociatedDataBytes,
  int maxCombinedBytes,
});

/// Borrows exact UTF-8 bytes for [use] only. Do not retain them or start
/// unawaited work with them. Rejection returns null; operation errors propagate.
Future<T?> withRecoveryPassphrase<T>(
  SodiumSumo sodium, {
  required BackupLimits? local,
  required String passphrase,
  required FutureOr<T> Function(Uint8List) use,
}) async {
  if (local == null || passphrase.isEmpty) return null;
  final kdf = sodium.crypto.pwhash;
  final limit = min(local.maxPasswordBytes, kdf.passwdMax);
  if (passphrase.length > limit) return null;
  var length = 0;
  for (final rune in passphrase.runes) {
    // Runes combines valid pairs but exposes lone surrogates unchanged.
    if (rune >= 0xd800 && rune <= 0xdfff) return null;
    length += _utf8Width(rune);
    if (length > limit) return null;
  }
  if (length < kdf.passwdMin) return null;
  // Utf8Encoder.convert copies from a scratch buffer we cannot clear.
  final bytes = Uint8List(length);
  try {
    var offset = 0;
    for (var rune in passphrase.runes) {
      final width = _utf8Width(rune);
      // Fill continuation bytes from the low six bits, then the lead byte.
      for (var i = width - 1; i > 0; i--) {
        bytes[offset + i] = 0x80 | (rune & 0x3f);
        rune >>= 6;
      }
      bytes[offset] = const [0, 0, 0xc0, 0xe0, 0xf0][width] | rune;
      offset += width;
    }
    return await use(bytes);
  } finally {
    bytes.fillRange(0, bytes.length, 0);
  }
}

int _utf8Width(int scalar) => switch (scalar) {
  <= 0x7f => 1,
  <= 0x7ff => 2,
  <= 0xffff => 3,
  _ => 4,
};

/// Argon2id13 + XChaCha20-Poly1305 IETF only. Supply [local] from trusted
/// configuration, never from the input. Null disables this path.
/// Check declared byte counts before buffering, then enforce those exact
/// lengths while reading. Admission does not authenticate the input.
bool admitsPortableBackup(
  SodiumSumo sodium, {
  required BackupLimits? local,
  required BackupProfile requested,
  required int passwordBytes,
  required int saltBytes,
  required int nonceBytes,
  required int associatedDataBytes,
  required int combinedBytes,
}) {
  return local != null &&
      requested == local.profile &&
      _admitsPassword(sodium, local, passwordBytes) &&
      _admitsFields(
        sodium,
        local,
        saltBytes: saltBytes,
        nonceBytes: nonceBytes,
        associatedDataBytes: associatedDataBytes,
        combinedBytes: combinedBytes,
      );
}

bool _admitsPassword(SodiumSumo sodium, BackupLimits local, int length) {
  final kdf = sodium.crypto.pwhash;
  return length >= kdf.passwdMin &&
      length <= kdf.passwdMax &&
      length <= local.maxPasswordBytes;
}

bool _admitsFields(
  SodiumSumo sodium,
  BackupLimits local, {
  required int saltBytes,
  required int nonceBytes,
  required int associatedDataBytes,
  required int combinedBytes,
}) {
  final requested = local.profile;
  if (requested.id.isEmpty) return false;
  final kdf = sodium.crypto.pwhash;
  final aead = sodium.crypto.aeadXChaCha20Poly1305IETF;
  return requested.passes >= kdf.opsLimitMin &&
      requested.passes <= kdf.opsLimitMax &&
      requested.memoryBytes >= kdf.memLimitMin &&
      requested.memoryBytes <= kdf.memLimitMax &&
      saltBytes == kdf.saltBytes &&
      nonceBytes == aead.nonceBytes &&
      associatedDataBytes >= 0 &&
      associatedDataBytes <= local.maxAssociatedDataBytes &&
      combinedBytes >= aead.aBytes &&
      combinedBytes <= local.maxCombinedBytes;
}

typedef SealedBackupCandidate = ({
  Uint8List salt,
  Uint8List nonce,
  Uint8List combined,
});

/// Seals buffered bytes under the trusted local profile only. Returns null on
/// rejection or sodium failure. The caller owns all input and output buffers.
SealedBackupCandidate? sealPortableBackupCandidate(
  SodiumSumo sodium, {
  required BackupLimits? local,
  required Uint8List password,
  required Uint8List associatedData,
  required Uint8List plaintext,
}) {
  if (local == null || password.isEmpty) return null;
  final saltBytes = sodium.crypto.pwhash.saltBytes;
  final aead = sodium.crypto.aeadXChaCha20Poly1305IETF;
  if (!admitsPortableBackup(
    sodium,
    local: local,
    requested: local.profile,
    passwordBytes: password.length,
    saltBytes: saltBytes,
    nonceBytes: aead.nonceBytes,
    associatedDataBytes: associatedData.length,
    combinedBytes: plaintext.length + aead.aBytes,
  )) {
    return null;
  }
  try {
    // sodium FFI returns native views for both random bytes and AEAD output.
    final salt = Uint8List.fromList(sodium.randombytes.buf(saltBytes));
    final nonce = Uint8List.fromList(sodium.randombytes.buf(aead.nonceBytes));
    final combined = _withBackupKey(
      sodium,
      local.profile,
      password,
      salt,
      (key) => aead.encrypt(
        message: plaintext,
        nonce: nonce,
        key: key,
        additionalData: associatedData,
      ),
    );
    return (salt: salt, nonce: nonce, combined: Uint8List.fromList(combined));
  } on SodiumException {
    return null;
  }
}

/// Opens one already buffered candidate using trusted [local] limits.
/// Returns null on rejection or sodium failure. Clear the returned Dart copy after use.
Uint8List? openPortableBackupCandidate(
  SodiumSumo sodium, {
  required BackupLimits? local,
  required BackupProfile requested,
  required Uint8List password,
  required Uint8List salt,
  required Uint8List nonce,
  required Uint8List associatedData,
  required Uint8List combined,
}) {
  if (!admitsPortableBackup(
    sodium,
    local: local,
    requested: requested,
    passwordBytes: password.length,
    saltBytes: salt.length,
    nonceBytes: nonce.length,
    associatedDataBytes: associatedData.length,
    combinedBytes: combined.length,
  )) {
    return null;
  }
  try {
    return _withBackupKey(sodium, requested, password, salt, (key) {
      final plaintext = sodium.crypto.aeadXChaCha20Poly1305IETF.decrypt(
        cipherText: combined,
        nonce: nonce,
        key: key,
        additionalData: associatedData,
      );
      try {
        return Uint8List.fromList(plaintext);
      } finally {
        plaintext.fillRange(0, plaintext.length, 0);
      }
    });
  } on SodiumException {
    return null;
  }
}

Uint8List _withBackupKey(
  SodiumSumo sodium,
  BackupProfile profile,
  Uint8List password,
  Uint8List salt,
  Uint8List Function(SecureKey) use,
) {
  final key = sodium.crypto.pwhash(
    outLen: sodium.crypto.aeadXChaCha20Poly1305IETF.keyBytes,
    password: Int8List.sublistView(password),
    salt: salt,
    opsLimit: profile.passes,
    memLimit: profile.memoryBytes,
    alg: CryptoPwhashAlgorithm.argon2id13,
  );
  try {
    return use(key);
  } finally {
    key.dispose();
  }
}

/// Buffers exactly [combinedBytes] from [combined] under trusted [local] limits.
/// The source must bound its own chunks and finish; authentication waits for EOF.
Future<Uint8List?> openPortableBackupStream(
  SodiumSumo sodium, {
  required BackupLimits? local,
  required BackupProfile requested,
  required Uint8List password,
  required Uint8List salt,
  required Uint8List nonce,
  required Uint8List associatedData,
  required int combinedBytes,
  required Stream<List<int>> combined,
}) async {
  if (!admitsPortableBackup(
    sodium,
    local: local,
    requested: requested,
    passwordBytes: password.length,
    saltBytes: salt.length,
    nonceBytes: nonce.length,
    associatedDataBytes: associatedData.length,
    combinedBytes: combinedBytes,
  )) {
    return null;
  }
  final secret = Uint8List.fromList(password);
  try {
    final saltCopy = Uint8List.fromList(salt);
    final nonceCopy = Uint8List.fromList(nonce);
    final ad = Uint8List.fromList(associatedData);
    final bytes = Uint8List(combinedBytes);
    if (!await _readExact(combined, [bytes])) return null;
    return openPortableBackupCandidate(
      sodium,
      local: local,
      requested: requested,
      password: secret,
      salt: saltCopy,
      nonce: nonceCopy,
      associatedData: ad,
      combined: bytes,
    );
  } finally {
    secret.fillRange(0, secret.length, 0);
  }
}

// One subscription through EOF. Advance immediately on filling a field so
// even a chunk ending exactly at an invalid header triggers cancellation.
Future<bool> _readExact(
  Stream<List<int>> source,
  Iterable<Uint8List> fields,
) async {
  final buffers = fields.iterator;
  var more = buffers.moveNext();
  var offset = 0;
  try {
    await for (final chunk in source) {
      var start = 0;
      while (start < chunk.length) {
        if (!more) return false;
        final target = buffers.current;
        final count = min(chunk.length - start, target.length - offset);
        if (chunk is Uint8List) {
          target.setRange(offset, offset + count, chunk, start);
        } else {
          for (var i = 0; i < count; i++) {
            final byte = chunk[start + i];
            if (byte < 0 || byte > 255) return false;
            target[offset + i] = byte;
          }
        }
        start += count;
        offset += count;
        if (offset == target.length) {
          more = buffers.moveNext();
          offset = 0;
        }
      }
    }
    return !more;
  } catch (_) {
    return false;
  }
}

typedef ManifestBackupCandidate = ({
  Uint8List header,
  SealedBackupCandidate sealed,
});

const _magic = 'KOTOHA-BACKUP';
const _capabilitiesOffset = _magic.length + 1;

const _maxUint32 = 0xffffffff;
bool _uint32(int value) => value >= 0 && value <= _maxUint32;

// Reconstruct from trusted costs and combined size rather than parsing costs
// from untrusted bytes. ByteData defaults to big endian.
Uint8List? _manifestHeader(
  BackupProfile profile,
  int supported,
  int requiredBits,
  int combinedBytes,
) {
  final id = profile.id;
  if (!_uint32(supported) ||
      !_uint32(requiredBits) ||
      (requiredBits & supported) != requiredBits ||
      !_uint32(profile.passes) ||
      !_uint32(profile.memoryBytes) ||
      !_uint32(combinedBytes) ||
      id.isEmpty ||
      id.length > 255 ||
      RegExp(r'[^A-Za-z0-9._-]').hasMatch(id)) {
    return null;
  }
  const idOffset = _capabilitiesOffset + 5;
  final costs = idOffset + id.length;
  final bytes = Uint8List(costs + 12)
    ..setAll(0, _magic.codeUnits)
    ..[_magic.length] = 1
    ..[idOffset - 1] = id.length
    ..setAll(idOffset, id.codeUnits);
  ByteData.sublistView(bytes)
    ..setUint32(_capabilitiesOffset, requiredBits)
    ..setUint32(costs, profile.passes)
    ..setUint32(costs + 4, profile.memoryBytes)
    ..setUint32(costs + 8, combinedBytes);
  return bytes;
}

/// In-memory experiment only. Both local limits and the supported mask must
/// come from trusted configuration. Use only public profile identifiers.
ManifestBackupCandidate? sealManifestBackupCandidate(
  SodiumSumo sodium, {
  required BackupLimits? local,
  required int supportedCapabilities,
  required int requiredCapabilities,
  required Uint8List password,
  required Uint8List plaintext,
}) {
  if (local == null || password.isEmpty) return null;
  final header = _manifestHeader(
    local.profile,
    supportedCapabilities,
    requiredCapabilities,
    plaintext.length + sodium.crypto.aeadXChaCha20Poly1305IETF.aBytes,
  );
  if (header == null) return null;
  final sealed = sealPortableBackupCandidate(
    sodium,
    local: local,
    password: password,
    associatedData: header,
    plaintext: plaintext,
  );
  return sealed == null ? null : (header: header, sealed: sealed);
}

typedef OpenedManifest = ({int requiredCapabilities, Uint8List plaintext});

typedef _Manifest = ({BackupProfile profile, Uint8List header, int bits});

_Manifest? _admitManifest(
  BackupLimits? local,
  int supportedCapabilities,
  Uint8List header,
  int combinedBytes,
) {
  if (local == null || header.length < _capabilitiesOffset + 4) {
    return null;
  }
  final bits = ByteData.sublistView(header).getUint32(_capabilitiesOffset);
  final expected = _manifestHeader(
    local.profile,
    supportedCapabilities,
    bits,
    combinedBytes,
  );
  if (expected == null || expected.length != header.length) return null;
  for (var i = 0; i < expected.length; i++) {
    if (expected[i] != header[i]) return null;
  }
  return (profile: local.profile, header: expected, bits: bits);
}

/// Requires trusted limits and supported mask. Returns capabilities only
/// after authenticating the exact supplied header.
OpenedManifest? openManifestBackupCandidate(
  SodiumSumo sodium, {
  required BackupLimits? local,
  required int supportedCapabilities,
  required Uint8List password,
  required ManifestBackupCandidate candidate,
}) {
  final (:header, :sealed) = candidate;
  if (password.isEmpty) return null;
  final admitted = _admitManifest(
    local,
    supportedCapabilities,
    header,
    sealed.combined.length,
  );
  if (admitted == null) return null;
  final plaintext = openPortableBackupCandidate(
    sodium,
    local: local,
    requested: admitted.profile,
    password: password,
    salt: sealed.salt,
    nonce: sealed.nonce,
    associatedData: admitted.header,
    combined: sealed.combined,
  );
  return plaintext == null
      ? null
      : (requiredCapabilities: admitted.bits, plaintext: plaintext);
}

/// As [openManifestBackupCandidate], with the source requirements of
/// [openPortableBackupStream]. Authenticate only after exact, clean EOF.
Future<OpenedManifest?> openManifestBackupStream(
  SodiumSumo sodium, {
  required BackupLimits? local,
  required int supportedCapabilities,
  required Uint8List password,
  required Uint8List header,
  required Uint8List salt,
  required Uint8List nonce,
  required int combinedBytes,
  required Stream<List<int>> combined,
}) async {
  if (password.isEmpty) return null;
  final admitted = _admitManifest(
    local,
    supportedCapabilities,
    header,
    combinedBytes,
  );
  if (admitted == null) return null;
  final plaintext = await openPortableBackupStream(
    sodium,
    local: local,
    requested: admitted.profile,
    password: password,
    salt: salt,
    nonce: nonce,
    associatedData: admitted.header,
    combinedBytes: combinedBytes,
    combined: combined,
  );
  return plaintext == null
      ? null
      : (requiredCapabilities: admitted.bits, plaintext: plaintext);
}

/// Experimental framing only. Seal synchronously and emit the owned fields
/// in order without concatenating them into a second ciphertext buffer.
Stream<Uint8List>? sealManifestBackupEnvelope(
  SodiumSumo sodium, {
  required BackupLimits? local,
  required int supportedCapabilities,
  required int requiredCapabilities,
  required Uint8List password,
  required Uint8List plaintext,
}) {
  final candidate = sealManifestBackupCandidate(
    sodium,
    local: local,
    supportedCapabilities: supportedCapabilities,
    requiredCapabilities: requiredCapabilities,
    password: password,
    plaintext: plaintext,
  );
  if (candidate == null) return null;
  final (:header, :sealed) = candidate;
  return Stream.fromIterable([
    header,
    sealed.salt,
    sealed.nonce,
    sealed.combined,
  ]);
}

bool _admitsEnvelopeFields(
  SodiumSumo sodium,
  BackupLimits local,
  Uint8List header,
  int length,
) => _admitsFields(
  sodium,
  local,
  saltBytes: sodium.crypto.pwhash.saltBytes,
  nonceBytes: sodium.crypto.aeadXChaCha20Poly1305IETF.nonceBytes,
  associatedDataBytes: header.length,
  combinedBytes: length,
);

// Size the collector buffer and check policy against a tag-only envelope.
Uint8List? _preflightHeader(
  SodiumSumo sodium,
  BackupLimits local,
  int supported,
) {
  final tag = sodium.crypto.aeadXChaCha20Poly1305IETF.aBytes;
  final header = _manifestHeader(local.profile, supported, 0, tag);
  return header != null && _admitsEnvelopeFields(sodium, local, header, tag)
      ? header
      : null;
}

/// Maximum plaintext under trusted policy and wire limits, or null on rejection.
/// Zero permits only an empty message. Final sealing still checks actual fields.
int? manifestPayloadCapacity(
  SodiumSumo sodium,
  BackupLimits local,
  int supportedCapabilities,
) {
  if (_preflightHeader(sodium, local, supportedCapabilities) == null) {
    return null;
  }
  return min(local.maxCombinedBytes, _maxUint32) -
      sodium.crypto.aeadXChaCha20Poly1305IETF.aBytes;
}

/// Collect one experimental envelope without a password or key derivation.
/// Supply trusted limits and mask, and a bounded source as for
/// [openPortableBackupStream]. Even after exact EOF all fields are untrusted:
/// authenticate with [openManifestBackupCandidate] before using any content.
Future<ManifestBackupCandidate?> collectManifestBackupEnvelope(
  SodiumSumo sodium, {
  required BackupLimits? local,
  required int supportedCapabilities,
  required Stream<List<int>> envelope,
}) async {
  if (local == null) return null;
  final aead = sodium.crypto.aeadXChaCha20Poly1305IETF;
  final saltBytes = sodium.crypto.pwhash.saltBytes;
  final header = _preflightHeader(sodium, local, supportedCapabilities);
  if (header == null) return null;

  late final SealedBackupCandidate sealed;
  Iterable<Uint8List> fields() sync* {
    yield header;
    final length = ByteData.sublistView(header).getUint32(header.length - 4);
    final manifest = _admitManifest(
      local,
      supportedCapabilities,
      header,
      length,
    );
    if (manifest == null ||
        !_admitsEnvelopeFields(sodium, local, header, length)) {
      throw const FormatException();
    }
    sealed = (
      salt: Uint8List(saltBytes),
      nonce: Uint8List(aead.nonceBytes),
      combined: Uint8List(length),
    );
    yield sealed.salt;
    yield sealed.nonce;
    yield sealed.combined;
  }

  if (!await _readExact(envelope, fields())) return null;
  return (header: header, sealed: sealed);
}

/// Snapshots the password before listening. To avoid holding a secret while
/// waiting for EOF, use [collectManifestBackupEnvelope] first instead.
Future<OpenedManifest?> openManifestBackupEnvelope(
  SodiumSumo sodium, {
  required BackupLimits? local,
  required int supportedCapabilities,
  required Uint8List password,
  required Stream<List<int>> envelope,
}) async {
  if (local == null ||
      password.isEmpty ||
      !_admitsPassword(sodium, local, password.length)) {
    return null;
  }
  final secret = Uint8List.fromList(password);
  try {
    final candidate = await collectManifestBackupEnvelope(
      sodium,
      local: local,
      supportedCapabilities: supportedCapabilities,
      envelope: envelope,
    );
    if (candidate == null) return null;
    return openManifestBackupCandidate(
      sodium,
      local: local,
      supportedCapabilities: supportedCapabilities,
      password: secret,
      candidate: candidate,
    );
  } finally {
    secret.fillRange(0, secret.length, 0);
  }
}
