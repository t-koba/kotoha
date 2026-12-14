import 'dart:typed_data';

import 'draft_envelope.dart';
import 'src/draft_operations.dart';

export 'src/draft_operations.dart'
    show DraftConflict, DraftReadbackFailure, DraftSnapshot;

/// Composes the envelope and file layers into a full draft save/reopen path.
/// The default constructor takes an immutable copy of the supplied key for its lifetime.
/// It never generates or persists keys. Encryption and storage are delegated to the supplied layers.
class DraftStore extends DraftOperations {
  DraftStore({
    required super.fileStore,
    required this.envelope,
    required Uint8List key,
  }) : super(
         key: Uint8List.fromList(key),
         seal: envelope.seal,
         open: envelope.open,
       );

  /// For a scoped operation whose owner keeps the bytes unchanged until all
  /// calls finish, then clears them. No second key copy outlives that scope.
  DraftStore.borrowingKey({
    required super.fileStore,
    required this.envelope,
    required super.key,
  }) : super(seal: envelope.seal, open: envelope.open);

  final DraftEnvelopeCodec envelope;
}
