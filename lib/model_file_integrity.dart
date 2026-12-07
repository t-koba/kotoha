import 'package:flutter/services.dart';

import 'model_terms_import.dart';

/// Caller-selected resource policy for model-file verification and copying.
///
/// Defaults preserve the initial Android increment: at most 64 files, 2 GiB
/// per file and 4 GiB total. These are policy defaults, not format limits; a
/// product configuration may choose other positive bounds representable by
/// the channel (signed 32-bit file count and signed 64-bit byte counts).
final class ModelFileIntegrityPolicy {
  const ModelFileIntegrityPolicy({
    this.maxFiles = 64,
    this.maxFileBytes = 2 * 1024 * 1024 * 1024,
    this.maxTotalBytes = 4 * 1024 * 1024 * 1024,
  });

  final int maxFiles;
  final int maxFileBytes;
  final int maxTotalBytes;

  /// Whether this policy can be represented by the native channel contract.
  bool get isValid =>
      maxFiles > 0 &&
      maxFiles <= 0x7fffffff &&
      maxFileBytes > 0 &&
      maxFileBytes <= 0x7fffffffffffffff &&
      maxTotalBytes > 0 &&
      maxTotalBytes <= 0x7fffffffffffffff;

  /// Whether every declared file fits the configured count and byte limits.
  /// This reports policy eligibility only, not device capacity or fit.
  bool allowsFiles(List<DeclaredModelFile> files) {
    if (!isValid || files.isEmpty || files.length > maxFiles) return false;
    var total = 0;
    for (final file in files) {
      if (file.sizeBytes <= 0 ||
          file.sizeBytes > maxFileBytes ||
          file.sizeBytes > maxTotalBytes - total) {
        return false;
      }
      total += file.sizeBytes;
    }
    return true;
  }
}

/// Explicit, session-only integrity check for manifest-declared non-terms
/// files. The native side streams each file in place through a fixed buffer
/// and returns only a boolean; no bytes enter Dart, nothing is cached or
/// persisted, and no engine is involved. A matching digest is not proof of
/// origin, authenticity, or licensing.
class ModelFileIntegrity {
  const ModelFileIntegrity({
    MethodChannel? channel,
    this.policy = const ModelFileIntegrityPolicy(),
  }) : _channel = channel ?? const MethodChannel(channelName);

  static const String channelName = 'org.kotoha/model_package';
  final MethodChannel _channel;
  final ModelFileIntegrityPolicy policy;

  /// Returns true only when the native side confirms every declared file.
  /// Invalid or over-policy requests, platform errors, false, or unexpected
  /// replies fail closed.
  Future<bool> verify(List<DeclaredModelFile> files) async {
    if (!policy.allowsFiles(files)) return false;
    try {
      final reply = await _channel.invokeMethod<bool>('verifyFiles', {
        'files': files.map((file) => file.toPlatformArguments()).toList(),
        'maxFiles': policy.maxFiles,
        'maxFileBytes': policy.maxFileBytes,
        'maxTotalBytes': policy.maxTotalBytes,
      });
      return reply == true;
    } catch (_) {
      return false;
    }
  }
}
