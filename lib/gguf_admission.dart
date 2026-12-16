/// Fail-closed exact-bytes admission boundary for GGUF candidate files.
///
/// This is a pure structural gate over the exact bytes a caller already
/// holds: it performs no I/O, starts no engine, wires no broker or UI, makes
/// no adoption, support or quality claim, and never logs or returns file
/// content. A rejection carries only a fixed [GgufRejectionReason]; an
/// admission carries only the caller-supplied architecture label plus small
/// counts. No key, name, value, offset or interior position ever leaves this
/// boundary. Inference stays disabled; there is currently no consumer.
///
/// Pinned grounding is llama.cpp `31424b7c` with
/// `ggml/src/gguf.cpp` SHA-256
/// `51bd966ab0494aa20d4087975f17d8b9b8ed9c4b63d7cbffe9315ed45de5dd78`
/// (GGUF version 3). The mirrored parser bounds are: `GGUF` magic; version
/// `u32` rejecting 0, rejecting 1 (no longer supported), rejecting above
/// `GGUF_VERSION` (3) and rejecting `(version & 0xFFFF) == 0` as an endian
/// mismatch; tensor/metadata counts read as `u64` and rejected when they do
/// not fit `i64`; strings bounded by `2^30` and by the remaining bytes;
/// array element counts bounded by `2^30`; metadata keys non-empty with
/// full-string duplicate rejection and value types 0..12 (`ARRAY` re-reads an
/// element type plus a `u64` count, and a nested `ARRAY` element type is
/// rejected); `general.alignment`, when present, must be a `UINT32` scalar
/// power of two (default 32); tensor names shorter than `GGML_MAX_NAME` (64)
/// with full-string duplicate rejection; `n_dims` at most `GGML_MAX_DIMS`
/// (4) with every dimension fitting `i64` and the element product guarded by
/// `INT64_MAX / dim < current`; tensor types inside `[0, GGML_TYPE_COUNT)`;
/// tensor offsets fitting `i64`; and every tensor's `offset + size`
/// (overflow-checked) inside the data section that starts at
/// `alignUp(endOfTensorInfos, alignment)`.
///
/// Tensor byte sizes use the trait table below, taken from the pinned
/// `ggml.h` type enum (SHA-256
/// `590e00a522b8791235353a8c7388d67ff2fe929554f1834c58528b82afd67392`),
/// the pinned `ggml.c` traits (SHA-256
/// `c1e5efc6e21fbfa967b19dff2d3a3dd765cb937696bd74bc9417eb8a1ac5989f`)
/// and the pinned `ggml-common.h` block layouts (SHA-256
/// `0061131b615c5721fc88a78feeb22c1f8c450f1c2646a317d80796a653bf595c`):
/// ids 0-15 legacy/K types plus plain I8/I16/I32/I64/F64/BF16. Types
/// without a trait entry here — the removed ids 4-5 (zero traits at the
/// pin), the IQ/TQ/MXFP4/NVFP4/Q1_0/Q2_0/F8 ids, and ids at or above
/// `GGML_TYPE_COUNT` (44) — are rejected as unknown instead of admitted
/// with guessed sizes. Also mirrored from the pinned reader: row
/// divisibility (`ne[0]` a multiple of the block size) and sequential
/// tensor offsets (each offset must equal the cumulative padded size of
/// the preceding tensors). Empty tensor names are allowed (only the
/// 64-byte limit, NUL content and duplicates are checked); value bytes
/// of `BOOL` scalars are not range-checked.
library;

import 'dart:convert';
import 'dart:typed_data';

/// Fixed rejection categories for [admitGgufBytes].
///
/// Categories name the failed check only. They never carry file content,
/// keys, names, values, offsets or interior positions.
enum GgufRejectionReason {
  /// First four bytes are present but are not `GGUF`.
  badMagic,

  /// Version is 0, 1, above 3, or has a zero low 16 bits (endian mismatch).
  unsupportedVersion,

  /// A read would extend past the end of [bytes].
  truncated,

  /// A tensor count or metadata count does not fit `i64`.
  invalidCount,

  /// A string length or array element count exceeds `2^30`.
  invalidLength,

  /// A metadata value type is outside 0..12, or an array element type is
  /// `ARRAY` (nested arrays are rejected).
  invalidMetadataType,

  /// A metadata key is empty.
  emptyMetadataKey,

  /// A metadata key repeats under full-string equality.
  duplicateMetadataKey,

  /// A metadata key contains a `0x00` byte.
  nulInMetadataKey,

  /// A tensor name contains a `0x00` byte.
  nulInTensorName,

  /// A tensor name repeats under full-string equality.
  duplicateTensorName,

  /// A tensor name is 64 bytes or longer.
  tensorNameTooLong,

  /// `n_dims` exceeds 4, a dimension does not fit `i64`, the element
  /// product overflows `i64`, or the row length is not a multiple of the
  /// type's block size.
  invalidDimensions,

  /// A tensor type is outside the mirrored trait table.
  unknownTensorType,

  /// `general.architecture` is absent or is not a scalar `STRING`.
  architectureMissing,

  /// `general.architecture` is not exactly [expectedArchitecture].
  architectureMismatch,

  /// `general.alignment` is present but is not a `UINT32` scalar power of
  /// two.
  invalidAlignment,

  /// The aligned data start lies past the end of [bytes], a tensor's
  /// offset is not the cumulative padded size of the preceding tensors,
  /// or a tensor's `offset + size` (overflow-checked) leaves the data
  /// section.
  tensorDataOutOfBounds,
}

/// Outcome of [admitGgufBytes]: either admitted facts or one fixed reason.
sealed class GgufAdmission {
  const GgufAdmission();

  /// Whether the bytes passed every admission check.
  bool get admitted;
}

/// Admitted GGUF facts: the file version, the caller-supplied architecture
/// label (which the file matched exactly), and small counts.
///
/// The architecture string is the caller's own [expectedArchitecture] value,
/// echoed only to name the admitted route; no file string is returned.
final class GgufAdmitted extends GgufAdmission {
  const GgufAdmitted({
    required this.version,
    required this.architecture,
    required this.tensorCount,
    required this.metadataKeyCount,
  });

  /// GGUF version read from the header (2 or 3).
  final int version;

  /// The admitted route label, equal to the expected architecture.
  final String architecture;

  /// Number of tensor infos.
  final int tensorCount;

  /// Number of metadata entries.
  final int metadataKeyCount;

  @override
  bool get admitted => true;
}

/// Rejected GGUF bytes: exactly one fixed category, no file content.
final class GgufRejected extends GgufAdmission {
  const GgufRejected(this.reason);

  /// The single check that refused the bytes.
  final GgufRejectionReason reason;

  @override
  bool get admitted => false;
}

/// Admits [bytes] as GGUF for the route named by [expectedArchitecture].
///
/// The caller passes the exact bytes to judge; this function reads only
/// those bytes, allocates only small working state, and returns either
/// admitted counts or one [GgufRejectionReason]. [expectedArchitecture] must
/// be a non-empty label without NUL bytes (the `hunyuan-dense` route passes
/// `'hunyuan-dense'`).
///
/// Throws [ArgumentError] only for a caller-supplied [expectedArchitecture]
/// that is empty or contains NUL; every file problem is a [GgufRejected].
GgufAdmission admitGgufBytes(
  Uint8List bytes, {
  required String expectedArchitecture,
}) {
  if (expectedArchitecture.isEmpty || expectedArchitecture.contains('\x00')) {
    throw ArgumentError.value(
      '<rejected>',
      'expectedArchitecture',
      'must be a non-empty architecture label without NUL bytes',
    );
  }
  try {
    return _admit(bytes, expectedArchitecture);
  } on _Reject catch (r) {
    return GgufRejected(r.reason);
  }
}

// ---------------------------------------------------------------------------
// Private parsing.
// ---------------------------------------------------------------------------

/// Pinned bounds mirrored from `ggml/src/gguf.cpp` at the pin above.
const int _kMaxGgufVersion = 3;
const int _kMaxStringLength = 1 << 30;
const int _kMaxArrayElements = 1 << 30;

/// Tensor names must be shorter than `GGML_MAX_NAME` (64), in bytes.
const int _kMaxTensorNameBytes = 64;

/// `GGML_MAX_DIMS` (4).
const int _kMaxDims = 4;

const int _kInt64Max = 0x7FFFFFFFFFFFFFFF;
const int _kDefaultAlignment = 32;

/// Block traits `(typeSizeBytes, blockElements)` at the pin, keyed by the
/// pinned `ggml_type` ids. Ids 4-5 (removed Q4_2/Q4_3, zero traits at the
/// pin) and the IQ/TQ/MXFP4/NVFP4/Q1_0/Q2_0/F8 ids are absent on purpose:
/// they reject as unknown instead of being sized by guess.
const Map<int, _TypeTraits> _kTraits = <int, _TypeTraits>{
  0: _TypeTraits(4, 1), // F32.
  1: _TypeTraits(2, 1), // F16.
  2: _TypeTraits(18, 32), // Q4_0.
  3: _TypeTraits(20, 32), // Q4_1.
  6: _TypeTraits(22, 32), // Q5_0.
  7: _TypeTraits(24, 32), // Q5_1.
  8: _TypeTraits(34, 32), // Q8_0.
  9: _TypeTraits(36, 32), // Q8_1.
  10: _TypeTraits(84, 256), // Q2_K.
  11: _TypeTraits(110, 256), // Q3_K.
  12: _TypeTraits(144, 256), // Q4_K.
  13: _TypeTraits(176, 256), // Q5_K.
  14: _TypeTraits(210, 256), // Q6_K.
  15: _TypeTraits(292, 256), // Q8_K.
  24: _TypeTraits(1, 1), // I8.
  25: _TypeTraits(2, 1), // I16.
  26: _TypeTraits(4, 1), // I32.
  27: _TypeTraits(8, 1), // I64.
  28: _TypeTraits(8, 1), // F64.
  30: _TypeTraits(2, 1), // BF16.
};

final class _TypeTraits {
  const _TypeTraits(this.typeSize, this.blockElements);
  final int typeSize;
  final int blockElements;
}

final class _Reject implements Exception {
  const _Reject(this.reason);
  final GgufRejectionReason reason;
}

final class _TensorRef {
  const _TensorRef(this.offset, this.size);
  final int offset;
  final int size;
}

final class _Reader {
  _Reader(this.bytes) : _view = ByteData.sublistView(bytes);

  final Uint8List bytes;
  final ByteData _view;
  int pos = 0;

  int get remaining => bytes.length - pos;

  void _need(int count) {
    if (remaining < count) {
      throw const _Reject(GgufRejectionReason.truncated);
    }
  }

  int u32() {
    _need(4);
    final int value = _view.getUint32(pos, Endian.little);
    pos += 4;
    return value;
  }

  int i32() {
    _need(4);
    final int value = _view.getInt32(pos, Endian.little);
    pos += 4;
    return value;
  }

  /// Reads a little-endian `u64`. Values above `INT64_MAX` arrive as
  /// negative ints (two's complement); every caller rejects a negative
  /// result wherever the pinned parser reads `i64` or applies a small bound.
  int u64() {
    _need(8);
    final int value = _view.getUint64(pos, Endian.little);
    pos += 8;
    return value;
  }

  Uint8List take(int count) {
    _need(count);
    final Uint8List slice = bytes.sublist(pos, pos + count);
    pos += count;
    return slice;
  }
}

/// Reads a length-prefixed string's raw bytes with the pinned length bounds.
Uint8List _readRawString(_Reader r) {
  final int length = r.u64();
  if (length < 0 || length > _kMaxStringLength) {
    throw const _Reject(GgufRejectionReason.invalidLength);
  }
  return r.take(length);
}

bool _sameBytes(Uint8List a, Uint8List b) {
  if (a.length != b.length) return false;
  for (int i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

/// Fixed scalar payload size for metadata types, or -1 for `STRING`.
int _scalarSize(int type) {
  switch (type) {
    case 0:
    case 1:
    case 7:
      return 1;
    case 2:
    case 3:
      return 2;
    case 4:
    case 5:
    case 6:
      return 4;
    case 10:
    case 11:
    case 12:
      return 8;
    default:
      return -1;
  }
}

/// Validates (and skips) one scalar value of [type]; `ARRAY` is invalid here,
/// which also rejects nested arrays when called for array elements.
void _skipScalar(_Reader r, int type) {
  if (type == 8) {
    _readRawString(r);
    return;
  }
  final int size = _scalarSize(type);
  if (size < 0) {
    throw const _Reject(GgufRejectionReason.invalidMetadataType);
  }
  r.take(size);
}

/// Validates (and skips) one `ARRAY` value; the element type has already been
/// checked to be a non-`ARRAY` type in 0..12.
void _skipArray(_Reader r, int elementType) {
  final int count = r.u64();
  if (count < 0 || count > _kMaxArrayElements) {
    throw const _Reject(GgufRejectionReason.invalidLength);
  }
  if (elementType == 8) {
    for (int i = 0; i < count; i++) {
      _readRawString(r);
    }
    return;
  }
  final int size = _scalarSize(elementType);
  if (size < 0) {
    throw const _Reject(GgufRejectionReason.invalidMetadataType);
  }
  // Fail fast without iterating up to 2^30 times on a short tail.
  if (count > r.remaining ~/ size) {
    throw const _Reject(GgufRejectionReason.truncated);
  }
  r.take(count * size);
}

GgufAdmission _admit(Uint8List bytes, String expectedArchitecture) {
  final _Reader r = _Reader(bytes);

  if (r.remaining < 4) {
    throw const _Reject(GgufRejectionReason.truncated);
  }
  final Uint8List magic = r.take(4);
  if (magic[0] != 0x47 ||
      magic[1] != 0x47 ||
      magic[2] != 0x55 ||
      magic[3] != 0x46) {
    throw const _Reject(GgufRejectionReason.badMagic);
  }

  final int version = r.u32();
  if ((version & 0xFFFF) == 0 ||
      version == 0 ||
      version == 1 ||
      version > _kMaxGgufVersion) {
    throw const _Reject(GgufRejectionReason.unsupportedVersion);
  }

  final int tensorCount = r.u64();
  if (tensorCount < 0) {
    throw const _Reject(GgufRejectionReason.invalidCount);
  }
  final int metadataCount = r.u64();
  if (metadataCount < 0) {
    throw const _Reject(GgufRejectionReason.invalidCount);
  }

  Uint8List? architectureBytes;
  int alignment = _kDefaultAlignment;
  final Set<String> seenKeys = <String>{};
  for (int i = 0; i < metadataCount; i++) {
    final Uint8List rawKey = _readRawString(r);
    if (rawKey.isEmpty) {
      throw const _Reject(GgufRejectionReason.emptyMetadataKey);
    }
    if (rawKey.contains(0)) {
      throw const _Reject(GgufRejectionReason.nulInMetadataKey);
    }
    final String key = latin1.decode(rawKey);
    if (!seenKeys.add(key)) {
      throw const _Reject(GgufRejectionReason.duplicateMetadataKey);
    }
    final int type = r.u32();
    if (type > 12) {
      throw const _Reject(GgufRejectionReason.invalidMetadataType);
    }
    if (key == 'general.architecture') {
      if (type != 8) {
        throw const _Reject(GgufRejectionReason.architectureMismatch);
      }
      architectureBytes = _readRawString(r);
    } else if (key == 'general.alignment') {
      if (type != 4) {
        throw const _Reject(GgufRejectionReason.invalidAlignment);
      }
      final int value = r.u32();
      if (value == 0 || (value & (value - 1)) != 0) {
        throw const _Reject(GgufRejectionReason.invalidAlignment);
      }
      alignment = value;
    } else if (type == 9) {
      final int elementType = r.u32();
      if (elementType == 9 || elementType > 12) {
        throw const _Reject(GgufRejectionReason.invalidMetadataType);
      }
      _skipArray(r, elementType);
    } else {
      _skipScalar(r, type);
    }
  }
  if (architectureBytes == null) {
    throw const _Reject(GgufRejectionReason.architectureMissing);
  }
  if (!_sameBytes(architectureBytes, utf8.encode(expectedArchitecture))) {
    throw const _Reject(GgufRejectionReason.architectureMismatch);
  }

  final List<_TensorRef> tensors = <_TensorRef>[];
  final Set<String> seenNames = <String>{};
  for (int i = 0; i < tensorCount; i++) {
    final Uint8List rawName = _readRawString(r);
    if (rawName.length >= _kMaxTensorNameBytes) {
      throw const _Reject(GgufRejectionReason.tensorNameTooLong);
    }
    if (rawName.contains(0)) {
      throw const _Reject(GgufRejectionReason.nulInTensorName);
    }
    final String name = latin1.decode(rawName);
    if (!seenNames.add(name)) {
      throw const _Reject(GgufRejectionReason.duplicateTensorName);
    }
    final int nDims = r.u32();
    if (nDims > _kMaxDims) {
      throw const _Reject(GgufRejectionReason.invalidDimensions);
    }
    int elements = 1;
    int rowElements = 1;
    for (int d = 0; d < nDims; d++) {
      final int dim = r.u64();
      if (dim < 0) {
        throw const _Reject(GgufRejectionReason.invalidDimensions);
      }
      if (d == 0) rowElements = dim;
      if (dim != 0 && elements > _kInt64Max ~/ dim) {
        throw const _Reject(GgufRejectionReason.invalidDimensions);
      }
      elements *= dim;
    }
    final int type = r.i32();
    final _TypeTraits? traits = type < 0 ? null : _kTraits[type];
    if (traits == null) {
      throw const _Reject(GgufRejectionReason.unknownTensorType);
    }
    if (rowElements % traits.blockElements != 0) {
      throw const _Reject(GgufRejectionReason.invalidDimensions);
    }
    final int blocks = elements ~/ traits.blockElements;
    if (blocks != 0 && traits.typeSize > _kInt64Max ~/ blocks) {
      throw const _Reject(GgufRejectionReason.tensorDataOutOfBounds);
    }
    final int size = blocks * traits.typeSize;
    final int offset = r.u64();
    if (offset < 0) {
      throw const _Reject(GgufRejectionReason.tensorDataOutOfBounds);
    }
    tensors.add(_TensorRef(offset, size));
  }

  final int pad = (alignment - (r.pos % alignment)) % alignment;
  final int dataStart = r.pos + pad;
  if (dataStart < r.pos || dataStart > bytes.length) {
    throw const _Reject(GgufRejectionReason.tensorDataOutOfBounds);
  }
  final int available = bytes.length - dataStart;
  int expectedOffset = 0;
  for (final _TensorRef tensor in tensors) {
    if (tensor.offset != expectedOffset ||
        tensor.size > available ||
        tensor.offset > available - tensor.size) {
      throw const _Reject(GgufRejectionReason.tensorDataOutOfBounds);
    }
    if (tensor.size > _kInt64Max - (alignment - 1)) {
      throw const _Reject(GgufRejectionReason.tensorDataOutOfBounds);
    }
    final int padded =
        tensor.size + ((alignment - (tensor.size % alignment)) % alignment);
    if (padded > _kInt64Max - expectedOffset) {
      throw const _Reject(GgufRejectionReason.tensorDataOutOfBounds);
    }
    expectedOffset += padded;
  }

  return GgufAdmitted(
    version: version,
    architecture: expectedArchitecture,
    tensorCount: tensorCount,
    metadataKeyCount: metadataCount,
  );
}
