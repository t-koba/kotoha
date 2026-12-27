import 'dart:convert';
import 'dart:typed_data';

import 'unique_json.dart';
import 'workspace.dart';

/// The caller owns and clears the returned plaintext.
/// [maxBytes] limits encoded bytes, not the draft or its JSON object graph.
Uint8List encodeWorkspacePayload(TextWorkspaceDraft draft, {int? maxBytes}) {
  final sink = _PayloadSink(maxBytes);
  try {
    JsonUtf8Encoder().startChunkedConversion(sink)
      ..add(draft.toJson())
      ..close();
    final bytes = Uint8List(sink.length);
    var offset = 0;
    for (final chunk in sink.chunks) {
      bytes.setAll(offset, chunk);
      offset += chunk.length;
    }
    return bytes;
  } on JsonUnsupportedObjectError {
    throw const FormatException('Invalid draft payload.');
  } finally {
    for (final chunk in sink.chunks) {
      chunk.fillRange(0, chunk.length, 0);
    }
  }
}

class _PayloadSink extends ByteConversionSink {
  _PayloadSink(this.maxBytes);

  final int? maxBytes;
  final chunks = <Uint8List>[];
  int length = 0;

  @override
  void add(List<int> chunk) => addSlice(chunk, 0, chunk.length, false);

  @override
  void addSlice(List<int> chunk, int start, int end, bool isLast) {
    try {
      final size = end - start;
      final limit = maxBytes;
      if (limit != null && length + size > limit) {
        throw const FormatException('Draft payload exceeds byte limit.');
      }
      // ByteConversionSink slices cannot be retained after this call.
      final copy = Uint8List(size);
      chunks.add(copy);
      copy.setRange(0, size, chunk, start);
      length += size;
    } finally {
      // JsonUtf8Encoder emits fresh writable buffers, including the last slice.
      chunk.fillRange(start, end, 0);
    }
  }

  @override
  void close() {}
}

/// Borrows authenticated plaintext; the caller clears it even on failure.
TextWorkspaceDraft decodeWorkspacePayload(Uint8List plaintext) =>
    decodeWorkspacePayloadWithVersion(plaintext).draft;

/// Like [decodeWorkspacePayload], but also reports the stored
/// `format_version`. App-owned draft storage uses it to recognise legacy
/// payloads it must rewrite in the current format; user-held files (portable
/// backups, plaintext exports) keep older versions readable as interchange
/// and are never rewritten in place.
({TextWorkspaceDraft draft, int formatVersion})
decodeWorkspacePayloadWithVersion(Uint8List plaintext) {
  try {
    final value = decodeUniqueJson(utf8.decode(plaintext));
    final version = value is Map<String, dynamic>
        ? value['format_version']
        : null;
    if (version is! int) {
      throw const FormatException('Invalid draft payload.');
    }
    return (draft: TextWorkspaceDraft.fromJson(value), formatVersion: version);
  } on FormatException {
    throw const FormatException('Invalid draft payload.');
  }
}
