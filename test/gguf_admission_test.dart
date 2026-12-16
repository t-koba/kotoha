import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:kotoha/gguf_admission.dart';

void _u32(BytesBuilder b, int value) {
  final ByteData data = ByteData(4)..setUint32(0, value, Endian.little);
  b.add(data.buffer.asUint8List());
}

void _i64(BytesBuilder b, int value) {
  final ByteData data = ByteData(8)..setInt64(0, value, Endian.little);
  b.add(data.buffer.asUint8List());
}

void _str(BytesBuilder b, String value) {
  final List<int> raw = utf8.encode(value);
  _i64(b, raw.length);
  b.add(raw);
}

void _rawStr(BytesBuilder b, List<int> raw) {
  _i64(b, raw.length);
  b.add(raw);
}

Uint8List _kvString(String key, String value) {
  final BytesBuilder b = BytesBuilder();
  _str(b, key);
  _u32(b, 8);
  _str(b, value);
  return b.toBytes();
}

Uint8List _kvU32(String key, int value) {
  final BytesBuilder b = BytesBuilder();
  _str(b, key);
  _u32(b, 4);
  _u32(b, value);
  return b.toBytes();
}

Uint8List _kvArrayU32(String key, List<int> values) {
  final BytesBuilder b = BytesBuilder();
  _str(b, key);
  _u32(b, 9);
  _u32(b, 4);
  _i64(b, values.length);
  for (final int value in values) {
    _u32(b, value);
  }
  return b.toBytes();
}

Uint8List _kvRaw(String key, int type, Uint8List payload) {
  final BytesBuilder b = BytesBuilder();
  _str(b, key);
  _u32(b, type);
  b.add(payload);
  return b.toBytes();
}

Uint8List _kvNestedArray(String key) {
  final BytesBuilder b = BytesBuilder();
  _str(b, key);
  _u32(b, 9);
  _u32(b, 9);
  _i64(b, 1);
  _u32(b, 0);
  return b.toBytes();
}

Uint8List _tensor(String name, List<int> dims, int type, int offset) {
  final BytesBuilder b = BytesBuilder();
  _str(b, name);
  _u32(b, dims.length);
  for (final int dim in dims) {
    _i64(b, dim);
  }
  _u32(b, type);
  _i64(b, offset);
  return b.toBytes();
}

List<Uint8List> _validKvs() => <Uint8List>[
  _kvString('general.architecture', 'hunyuan-dense'),
  _kvU32('general.alignment', 32),
  _kvString('general.name', 'kotoha-test'),
  _kvArrayU32('test.array', <int>[1, 2, 3]),
];

List<Uint8List> _validTensors() => <Uint8List>[
  // F32 [4, 8]: 32 elements, 128 bytes at offset 0.
  _tensor('w1', <int>[4, 8], 0, 0),
  // Q4_K (pinned ggml_type id 12) [256, 2]: 512 elements, 2 blocks,
  // 288 bytes at offset 128 (after the 128-byte F32 tensor, already aligned).
  _tensor('w2', <int>[256, 2], 12, 128),
];

/// Minimal valid file: architecture `hunyuan-dense`, an alignment, a string
/// and a `UINT32` array value, tensors F32 plus Q4_K, padded data section.
Uint8List _assemble({
  int version = 3,
  List<Uint8List>? kvs,
  List<Uint8List>? tensors,
  int? tensorCountOverride,
  int? kvCountOverride,
  int dataLength = 416,
}) {
  final List<Uint8List> kvList = kvs ?? _validKvs();
  final List<Uint8List> tensorList = tensors ?? _validTensors();
  final BytesBuilder b = BytesBuilder();
  b.add(const <int>[0x47, 0x47, 0x55, 0x46]);
  _u32(b, version);
  _i64(b, tensorCountOverride ?? tensorList.length);
  _i64(b, kvCountOverride ?? kvList.length);
  for (final Uint8List kv in kvList) {
    b.add(kv);
  }
  for (final Uint8List tensor in tensorList) {
    b.add(tensor);
  }
  final int pad = (32 - (b.length % 32)) % 32;
  b.add(List<int>.filled(pad, 0));
  b.add(List<int>.filled(dataLength, 0));
  return b.toBytes();
}

Uint8List _validFile() => _assemble();

void _expectReject(Uint8List bytes, GgufRejectionReason reason) {
  final GgufAdmission result = admitGgufBytes(
    bytes,
    expectedArchitecture: 'hunyuan-dense',
  );
  expect(result.admitted, isFalse);
  expect((result as GgufRejected).reason, reason);
}

void main() {
  test('valid file is admitted with route facts', () {
    final GgufAdmission result = admitGgufBytes(
      _validFile(),
      expectedArchitecture: 'hunyuan-dense',
    );
    expect(result.admitted, isTrue);
    final GgufAdmitted admitted = result as GgufAdmitted;
    expect(admitted.version, 3);
    expect(admitted.architecture, 'hunyuan-dense');
    expect(admitted.tensorCount, 2);
    expect(admitted.metadataKeyCount, 4);
  });

  test('bad magic is rejected', () {
    final Uint8List bytes = _validFile();
    bytes[0] = 0x42;
    _expectReject(bytes, GgufRejectionReason.badMagic);
  });

  test('unsupported versions are rejected', () {
    for (final int version in <int>[0, 1, 4, 0x00010000]) {
      _expectReject(
        _assemble(version: version),
        GgufRejectionReason.unsupportedVersion,
      );
    }
  });

  test('version 2 is admitted', () {
    final GgufAdmission result = admitGgufBytes(
      _assemble(version: 2),
      expectedArchitecture: 'hunyuan-dense',
    );
    expect(result.admitted, isTrue);
    expect((result as GgufAdmitted).version, 2);
  });

  test('truncated header is rejected', () {
    _expectReject(_validFile().sublist(0, 10), GgufRejectionReason.truncated);
  });

  test('empty input is rejected without reading magic', () {
    _expectReject(Uint8List(0), GgufRejectionReason.truncated);
  });

  test('negative tensor count is rejected', () {
    _expectReject(
      _assemble(tensorCountOverride: -1),
      GgufRejectionReason.invalidCount,
    );
  });

  test('NUL in metadata key is rejected', () {
    final List<Uint8List> kvs = _validKvs()..add(_kvString('a\x00b', 'x'));
    _expectReject(_assemble(kvs: kvs), GgufRejectionReason.nulInMetadataKey);
  });

  test('NUL in tensor name is rejected', () {
    _expectReject(
      _assemble(
        tensors: <Uint8List>[
          _tensor('w\x001', <int>[4], 0, 0),
        ],
        dataLength: 16,
      ),
      GgufRejectionReason.nulInTensorName,
    );
  });

  test('missing architecture is rejected', () {
    final List<Uint8List> kvs = _validKvs().skip(1).toList();
    _expectReject(_assemble(kvs: kvs), GgufRejectionReason.architectureMissing);
  });

  test('wrong architecture is rejected', () {
    final List<Uint8List> kvs = <Uint8List>[
      _kvString('general.architecture', 'hrm-text'),
      _kvU32('general.alignment', 32),
    ];
    _expectReject(
      _assemble(kvs: kvs, tensors: <Uint8List>[], dataLength: 0),
      GgufRejectionReason.architectureMismatch,
    );
  });

  test('non-string architecture is rejected', () {
    final List<Uint8List> kvs = <Uint8List>[_kvU32('general.architecture', 1)];
    _expectReject(
      _assemble(kvs: kvs, tensors: <Uint8List>[], dataLength: 0),
      GgufRejectionReason.architectureMismatch,
    );
  });

  test('duplicate metadata key is rejected', () {
    final List<Uint8List> kvs = _validKvs()
      ..add(_kvString('general.name', 'again'));
    _expectReject(
      _assemble(kvs: kvs),
      GgufRejectionReason.duplicateMetadataKey,
    );
  });

  test('empty metadata key is rejected', () {
    final List<Uint8List> kvs = _validKvs()..add(_kvString('', 'x'));
    _expectReject(_assemble(kvs: kvs), GgufRejectionReason.emptyMetadataKey);
  });

  test('duplicate tensor name is rejected', () {
    _expectReject(
      _assemble(
        tensors: <Uint8List>[
          _tensor('w1', <int>[4], 0, 0),
          _tensor('w1', <int>[4], 0, 16),
        ],
        dataLength: 32,
      ),
      GgufRejectionReason.duplicateTensorName,
    );
  });

  test('64-byte tensor name is rejected', () {
    _expectReject(
      _assemble(
        tensors: <Uint8List>[
          _tensor('a' * 64, <int>[4], 0, 0),
        ],
        dataLength: 16,
      ),
      GgufRejectionReason.tensorNameTooLong,
    );
  });

  test('n_dims above 4 is rejected', () {
    _expectReject(
      _assemble(
        tensors: <Uint8List>[
          _tensor('w', <int>[1, 1, 1, 1, 1], 0, 0),
        ],
        dataLength: 16,
      ),
      GgufRejectionReason.invalidDimensions,
    );
  });

  test('negative dimension is rejected', () {
    _expectReject(
      _assemble(
        tensors: <Uint8List>[
          _tensor('w', <int>[4, -1], 0, 0),
        ],
        dataLength: 16,
      ),
      GgufRejectionReason.invalidDimensions,
    );
  });

  test('element-product overflow is rejected', () {
    _expectReject(
      _assemble(
        tensors: <Uint8List>[
          _tensor('w', <int>[0x4000000000000000, 4], 0, 0),
        ],
        dataLength: 16,
      ),
      GgufRejectionReason.invalidDimensions,
    );
  });

  test('quantized block remainder is rejected', () {
    _expectReject(
      _assemble(
        tensors: <Uint8List>[
          _tensor('wq', <int>[100], 12, 0),
        ],
        dataLength: 416,
      ),
      GgufRejectionReason.invalidDimensions,
    );
  });

  test('unknown tensor type is rejected', () {
    _expectReject(
      _assemble(
        tensors: <Uint8List>[
          _tensor('w', <int>[4], 99, 0),
        ],
        dataLength: 16,
      ),
      GgufRejectionReason.unknownTensorType,
    );
  });

  test('gap between sequential tensor offsets is rejected', () {
    _expectReject(
      _assemble(
        tensors: <Uint8List>[
          _tensor('w1', <int>[4, 8], 0, 0),
          _tensor('w2', <int>[256, 2], 12, 256),
        ],
        dataLength: 544,
      ),
      GgufRejectionReason.tensorDataOutOfBounds,
    );
  });

  test('row length not a block multiple is rejected', () {
    _expectReject(
      _assemble(
        tensors: <Uint8List>[
          _tensor('wq', <int>[128, 2], 12, 0),
        ],
        dataLength: 144,
      ),
      GgufRejectionReason.invalidDimensions,
    );
  });

  test('Q8_1 and I32 tensors are admitted', () {
    final GgufAdmission result = admitGgufBytes(
      _assemble(
        tensors: <Uint8List>[
          _tensor('a', <int>[32], 9, 0),
          _tensor('b', <int>[3], 26, 64),
        ],
        dataLength: 76,
      ),
      expectedArchitecture: 'hunyuan-dense',
    );
    expect(result.admitted, isTrue);
  });

  test('tensor extending past EOF is rejected', () {
    _expectReject(
      _assemble(dataLength: 406),
      GgufRejectionReason.tensorDataOutOfBounds,
    );
  });

  test('truncated string metadata is rejected', () {
    _expectReject(_validFile().sublist(0, 40), GgufRejectionReason.truncated);
  });

  test('truncated array metadata is rejected', () {
    final BytesBuilder b = BytesBuilder();
    b.add(const <int>[0x47, 0x47, 0x55, 0x46]);
    _u32(b, 3);
    _i64(b, 0);
    _i64(b, 2);
    b.add(_kvString('general.architecture', 'hunyuan-dense'));
    _str(b, 'test.array');
    _u32(b, 9);
    _u32(b, 4);
    _i64(b, 5);
    _u32(b, 1);
    _u32(b, 2);
    _expectReject(b.toBytes(), GgufRejectionReason.truncated);
  });

  test('invalid metadata type is rejected', () {
    final BytesBuilder payload = BytesBuilder();
    _u32(payload, 0);
    final List<Uint8List> kvs = _validKvs()
      ..add(_kvRaw('bad.type', 99, payload.toBytes()));
    _expectReject(_assemble(kvs: kvs), GgufRejectionReason.invalidMetadataType);
  });

  test('nested array element type is rejected', () {
    final List<Uint8List> kvs = _validKvs()..add(_kvNestedArray('nested'));
    _expectReject(_assemble(kvs: kvs), GgufRejectionReason.invalidMetadataType);
  });

  test('non-power-of-two alignment is rejected', () {
    final List<Uint8List> kvs = <Uint8List>[
      _kvString('general.architecture', 'hunyuan-dense'),
      _kvU32('general.alignment', 30),
    ];
    _expectReject(
      _assemble(kvs: kvs, tensors: <Uint8List>[], dataLength: 0),
      GgufRejectionReason.invalidAlignment,
    );
  });

  test('non-UINT32 alignment is rejected', () {
    final List<Uint8List> kvs = <Uint8List>[
      _kvString('general.architecture', 'hunyuan-dense'),
      _kvString('general.alignment', '32'),
    ];
    _expectReject(
      _assemble(kvs: kvs, tensors: <Uint8List>[], dataLength: 0),
      GgufRejectionReason.invalidAlignment,
    );
  });

  test('raw NUL key bytes are rejected', () {
    final BytesBuilder key = BytesBuilder();
    _rawStr(key, <int>[0x61, 0x00, 0x62]);
    _u32(key, 4);
    _u32(key, 1);
    final List<Uint8List> kvs = _validKvs()..add(key.toBytes());
    _expectReject(_assemble(kvs: kvs), GgufRejectionReason.nulInMetadataKey);
  });
}
