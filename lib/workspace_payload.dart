import 'dart:convert';
import 'dart:typed_data';

import 'unique_json.dart';
import 'workspace.dart';

/// The caller owns and clears the returned plaintext.
Uint8List encodeWorkspacePayload(TextWorkspaceDraft draft) =>
    utf8.encode(jsonEncode(draft.toJson()));

/// Borrows authenticated plaintext; the caller clears it even on failure.
TextWorkspaceDraft decodeWorkspacePayload(Uint8List plaintext) {
  try {
    return TextWorkspaceDraft.fromJson(
      decodeUniqueJson(utf8.decode(plaintext)),
    );
  } on FormatException {
    throw const FormatException('Invalid draft payload.');
  }
}
