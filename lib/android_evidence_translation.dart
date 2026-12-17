import 'dart:convert';

import 'package:flutter/services.dart';

import 'consent_store.dart';
import 'job_lifecycle.dart';
import 'model_runtime_grant.dart';

/// One debug-only Android translation operation. [result] completes only after
/// native model teardown and release of the stored-package lease.
final class AndroidEvidenceTranslationJob {
  AndroidEvidenceTranslationJob._(
    this.id,
    this.lifecycle,
    this._channel,
    String manifestDigest,
    String modelId,
    String termsDigest,
    Uint8List prompt,
    String sourceText,
    String inputSnapshot,
    String sourceLanguage,
    String targetLanguage,
  ) {
    result = _execute(
      manifestDigest,
      modelId,
      termsDigest,
      prompt,
      sourceText,
      inputSnapshot,
      sourceLanguage,
      targetLanguage,
    );
  }

  final int id;
  final JobLifecycle lifecycle;
  final MethodChannel _channel;

  /// In-memory output only; callers may place it in an editable controller.
  late final Future<String> result;

  /// Requests cooperative native cancellation. The job retains its grant until
  /// [result] settles after native and package-file teardown.
  Future<void> cancel() async {
    if (lifecycle.isTerminal || lifecycle.state == JobState.cancelRequested) {
      return;
    }
    lifecycle.requestCancel();
    await _channel.invokeMethod<bool>('cancel', {'jobId': id});
  }

  Future<String> _execute(
    String manifestDigest,
    String modelId,
    String termsDigest,
    Uint8List prompt,
    String sourceText,
    String inputSnapshot,
    String sourceLanguage,
    String targetLanguage,
  ) async {
    try {
      final output = await _channel.invokeMethod<Uint8List>('translate', {
        'jobId': id,
        'manifestDigest': manifestDigest,
        'modelId': modelId,
        'termsDigest': termsDigest,
        'promptUtf8': prompt,
        'sourceText': sourceText,
        'inputSnapshot': inputSnapshot,
        'sourceLanguage': sourceLanguage,
        'targetLanguage': targetLanguage,
      });
      if (lifecycle.state == JobState.cancelRequested) {
        lifecycle.confirmCancelled();
        throw const AndroidEvidenceTranslationCancelled();
      }
      if (output == null) throw StateError('Missing native translation output');
      final translated = utf8.decode(output);
      lifecycle.succeed();
      return translated;
    } on PlatformException catch (error) {
      if (!lifecycle.isTerminal) {
        if (lifecycle.state == JobState.cancelRequested &&
            error.code == 'cancelled') {
          lifecycle.confirmCancelled();
          throw const AndroidEvidenceTranslationCancelled();
        }
        lifecycle.fail();
      }
      rethrow;
    } catch (_) {
      if (!lifecycle.isTerminal) {
        if (lifecycle.state == JobState.cancelRequested) {
          lifecycle.confirmCancelled();
        } else {
          lifecycle.fail();
        }
      }
      rethrow;
    }
  }
}

/// Fixed cancellation signal; it carries no user text or model identity.
final class AndroidEvidenceTranslationCancelled implements Exception {
  const AndroidEvidenceTranslationCancelled();

  @override
  String toString() => 'AndroidEvidenceTranslationCancelled';
}

/// Debug/evidence-only text consumer for the pinned Android llama.cpp route.
/// It never stores input/output text and returns the translation in memory.
final class AndroidEvidenceTranslation {
  AndroidEvidenceTranslation({MethodChannel? channel})
    : _channel = channel ?? const MethodChannel('org.kotoha/evidence_runtime');

  final MethodChannel _channel;
  static int _nextJobId = 1;
  static final _snapshotPattern = RegExp(r'^[a-f0-9]{64}$');
  static const _translationCapability = 'translation.text';
  static const _localParty = 'kotoha.local';

  static const _targetNames = <String, String>{
    'ar': 'Arabic',
    'en': 'English',
    'gu': 'Gujarati',
    'ja': 'Japanese',
    'kn': 'Kannada',
    'ml': 'Malayalam',
  };

  /// Starts one grant-owned text translation. [inputSnapshot] is the caller's
  /// explicit 64-character lowercase SHA-256-shaped identifier from storage
  /// `segment_snapshots.snapshot_id`; it is carried unchanged to the native
  /// request and must match the committed event. Unsupported target tags fail
  /// before claiming the grant; only this route's mapped target names are
  /// formatted into the English Hy-MT3 instruction template.
  AndroidEvidenceTranslationJob start({
    required ModelRuntimeGrant grant,
    required String sourceText,
    required String inputSnapshot,
  }) {
    grant.requireCurrent();
    if (grant.purpose != ConsentPurpose.translation ||
        grant.capabilityId != _translationCapability ||
        grant.partyId != _localParty) {
      throw ArgumentError(
        'Evidence consumer requires a local translation runtime grant',
      );
    }
    if (!_snapshotPattern.hasMatch(inputSnapshot)) {
      throw ArgumentError('Invalid input snapshot');
    }
    if (grant.request.inputType != 'text' ||
        grant.request.outputType != 'translations') {
      throw ArgumentError(
        'Evidence consumer accepts text-to-text requests only',
      );
    }
    final sourceBytes = utf8.encode(sourceText);
    if (sourceBytes.length > 64 * 1024) {
      throw ArgumentError('Translation text is too large');
    }
    if (sourceText.contains('\u0000')) {
      throw ArgumentError('Translation text contains NUL');
    }
    final target = _targetNames[grant.request.targetLanguage];
    if (target == null) {
      throw ArgumentError('Unsupported evidence target language');
    }
    final prompt = utf8.encode(
      'Translate the following text into $target. Note that you should only output '
      'the translated result without any additional explanation:\n\n$sourceText',
    );
    if (prompt.length > 64 * 1024) {
      throw ArgumentError('Translation prompt is too large');
    }

    final lifecycle = JobLifecycle(grant);
    try {
      lifecycle.toWaiting();
      lifecycle.toRunning();
    } catch (_) {
      if (!lifecycle.isTerminal) {
        lifecycle.fail();
      }
      rethrow;
    }
    final id = _nextJobId++;
    return AndroidEvidenceTranslationJob._(
      id,
      lifecycle,
      _channel,
      grant.manifestDigest,
      grant.modelId,
      grant.termsDigest,
      Uint8List.fromList(prompt),
      sourceText,
      inputSnapshot,
      grant.request.sourceLanguage,
      grant.request.targetLanguage,
    );
  }
}
