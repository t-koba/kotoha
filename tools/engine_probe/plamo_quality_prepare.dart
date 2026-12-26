import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';

import 'package:kotoha/editor_config.dart' show translationChunkCodeUnits;
import 'package:kotoha/src/translation_chunking.dart'
    show halvedChunk, translationChunkParts, translationContent;
import 'package:kotoha/src/translation_prompting.dart' show PlamoPrompting;

const _datasetRevision = 'fd7405c06494bc66a57b25f55d217a72f96e60dc';
const _selectedIdsDigest =
    'e8b85d24ec89e691901d44fca8dc764c45e9a4528080a9b4050dd93bdb2f6b44';
const _modelSha256 =
    '70891ec70dc7ab4205745a38307867c2881b99239f20327927633abfe4bc9ec6';
const _runtimeRevision = '22d68b8ac3be9f81121b52268de6a8d094dacc07';
const _preparedSchemaVersion = 2;

final class _Row {
  const _Row({
    required this.lp,
    required this.domain,
    required this.segmentId,
    required this.documentId,
    required this.badSource,
    required this.source,
    required this.target,
  });

  final String lp;
  final String domain;
  final int segmentId;
  final String documentId;
  final bool badSource;
  final String source;
  final String target;

  Map<String, Object?> toJson(
    String targetCode, {
    _Row? previousRow,
    String contextMode = 'none',
  }) {
    final context = contextMode == 'previous'
        ? _contextTail(previousRow)
        : null;
    final frame = const PlamoPrompting().prepare(
      sourceLanguage: lp.split('-').first,
      targetLanguage: targetCode,
      context: context,
    );
    final content = translationContent(source).current;
    if (content.isEmpty) {
      throw const FormatException('Empty source segment');
    }
    final chunks = translationChunkParts(content).toList(growable: false);
    return {
      'domain': domain,
      'segment_id': segmentId,
      'source': source,
      'reference': target,
      'chunks': [
        for (var index = 0; index < chunks.length; index++)
          {
            'index': index,
            'source_text': chunks[index].text,
            'separator_after': chunks[index].separatorAfter,
            'prompt': frame(chunks[index].text),
            'input_snapshot': sha256
                .convert(
                  utf8.encode(
                    contextMode == 'none'
                        ? '$lp\t$segmentId\t$index'
                        : '$lp\t$segmentId\t$index\t$contextMode',
                  ),
                )
                .toString(),
            if (context != null) 'context': context,
          },
      ],
    };
  }
}

String? _optionalArg(List<String> args, String name) {
  final prefix = '$name=';
  final match = args.where((arg) => arg.startsWith(prefix)).toList();
  if (match.length > 1 ||
      (match.isNotEmpty && match.single.length == prefix.length)) {
    throw ArgumentError('Expected at most one non-empty $name=... argument');
  }
  return match.isEmpty ? null : match.single.substring(prefix.length);
}

String _requiredArg(List<String> args, String name) {
  final prefix = '$name=';
  final match = args.where((arg) => arg.startsWith(prefix)).toList();
  if (match.length != 1 || match.single.length == prefix.length) {
    throw ArgumentError('Expected exactly one $name=... argument');
  }
  return match.single.substring(prefix.length);
}

Map<String, Object?> _object(Object? value, String field) {
  if (value is! Map<String, Object?>) {
    throw FormatException('Invalid $field record');
  }
  return value;
}

List<Map<String, Object?>> _array(Object? value, String field) {
  if (value is! List<Object?>) throw FormatException('Invalid $field list');
  return [for (final item in value) _object(item, field)];
}

Map<String, ({String targetCode, String name, String sha256})> _filePins(
  Map<String, Object?> manifest,
) {
  if (manifest['repository'] != 'google/wmt24pp' ||
      manifest['revision'] != _datasetRevision) {
    throw const FormatException('Unexpected WMT24++ manifest identity');
  }
  final files = _array(manifest['files'], 'dataset file');
  final result = <String, ({String targetCode, String name, String sha256})>{};
  for (final file in files) {
    final lp = file['lp'];
    final targetCode = file['target_language'];
    final name = file['name'];
    final sha = file['sha256'];
    const targetCodes = {
      'en-ja_JP': 'ja',
      'en-gu_IN': 'gu',
      'en-kn_IN': 'kn',
      'en-ml_IN': 'ml',
    };
    if (lp is! String ||
        targetCode is! String ||
        name is! String ||
        name != '$lp.jsonl' ||
        targetCode != targetCodes[lp] ||
        sha is! String ||
        !RegExp(r'^[0-9a-f]{64}$').hasMatch(sha) ||
        result.containsKey(lp)) {
      throw const FormatException('Invalid WMT24++ file pin');
    }
    result[lp] = (targetCode: targetCode, name: name, sha256: sha);
  }
  if (result.keys.toSet().difference({
        'en-ja_JP',
        'en-gu_IN',
        'en-kn_IN',
        'en-ml_IN',
      }).isNotEmpty ||
      result.length != 4) {
    throw const FormatException('Unexpected WMT24++ directions');
  }
  return result;
}

_Row _parseRow(String line, String expectedLp) {
  final value = _object(jsonDecode(line), 'dataset');
  final lp = value['lp'];
  final domain = value['domain'];
  final segmentId = value['segment_id'];
  final documentId = value['document_id'];
  final badSource = value['is_bad_source'];
  final source = value['source'];
  final target = value['target'];
  if (lp != expectedLp ||
      domain is! String ||
      domain.isEmpty ||
      segmentId is! int ||
      segmentId < 0 ||
      documentId is! String ||
      documentId.isEmpty ||
      documentId.contains('\u0000') ||
      badSource is! bool ||
      source is! String ||
      source.isEmpty ||
      source.contains('\u0000') ||
      target is! String ||
      target.isEmpty ||
      target.contains('\u0000')) {
    throw FormatException('Invalid row in $expectedLp');
  }
  return _Row(
    lp: lp as String,
    domain: domain,
    segmentId: segmentId,
    documentId: documentId,
    badSource: badSource,
    source: source,
    target: target,
  );
}

List<_Row> _readRows(
  Directory directory,
  String lp,
  String name,
  String expectedSha,
) {
  final file = File('${directory.path}/$name');
  final bytes = file.readAsBytesSync();
  if (sha256.convert(bytes).toString() != expectedSha) {
    throw FormatException('Dataset SHA-256 mismatch for $lp');
  }
  final text = utf8.decode(bytes, allowMalformed: false);
  final rows = [
    for (final line in const LineSplitter().convert(text))
      if (line.isNotEmpty) _parseRow(line, lp),
  ];
  final lastSegmentByDocument = <String, int>{};
  for (final row in rows) {
    final lastSegment = lastSegmentByDocument[row.documentId];
    if (lastSegment != null && row.segmentId <= lastSegment) {
      throw FormatException('WMT24++ document order is not stable for $lp');
    }
    lastSegmentByDocument[row.documentId] = row.segmentId;
  }
  if (rows.length != 998 ||
      rows.where((row) => row.domain == 'canary').length != 1 ||
      rows.where((row) => row.domain != 'canary' && row.badSource).length !=
          37) {
    throw FormatException('Unexpected WMT24++ row structure for $lp');
  }
  return rows;
}

List<_Row> _select(List<_Row> rows, List<String> domains, int validPerDomain) {
  final selected = <_Row>[];
  for (final domain in domains) {
    final candidates = rows
        .where((row) => row.domain == domain && !row.badSource)
        .toList();
    candidates.sort((left, right) {
      final leftHash = sha256
          .convert(utf8.encode('${left.segmentId}'))
          .toString();
      final rightHash = sha256
          .convert(utf8.encode('${right.segmentId}'))
          .toString();
      final byHash = leftHash.compareTo(rightHash);
      return byHash != 0 ? byHash : left.segmentId.compareTo(right.segmentId);
    });
    if (candidates.length < validPerDomain) {
      throw FormatException('Insufficient valid $domain segments');
    }
    selected.addAll(candidates.take(validPerDomain));
  }
  selected.sort((left, right) {
    final byDomain = left.domain.compareTo(right.domain);
    return byDomain != 0 ? byDomain : left.segmentId.compareTo(right.segmentId);
  });
  return selected;
}

String _selectionDigest(List<_Row> rows) {
  final canonical = rows
      .map((row) => '${row.domain}\t${row.segmentId}')
      .join('\n');
  return sha256.convert(utf8.encode(canonical)).toString();
}

Map<int, _Row?> _precedingRows(List<_Row> rows) {
  final result = <int, _Row?>{};
  final previousByDocument = <String, _Row>{};
  for (final row in rows) {
    result[row.segmentId] = previousByDocument[row.documentId];
    previousByDocument[row.documentId] = row;
  }
  return result;
}

String? _contextTail(_Row? previous) {
  if (previous == null || previous.badSource) return null;
  final content = translationContent(previous.source).current;
  if (content.isEmpty) return null;
  return translationChunkParts(content).last.text;
}

Map<int, ({String domain, String documentId, bool badSource, String source})>
_sourceMap(List<_Row> rows) => {
  for (final row in rows.where((row) => row.domain != 'canary'))
    row.segmentId: (
      domain: row.domain,
      documentId: row.documentId,
      badSource: row.badSource,
      source: row.source,
    ),
};

void _splitRetries() {
  final input = _object(jsonDecode(stdin.readLineSync() ?? ''), 'retry input');
  final segments = _array(input['segments'], 'retry segment');
  final seen = <String>{};
  final childRows = <String, List<Map<String, Object?>>>{};
  const targetCodes = {'ja', 'gu', 'kn', 'ml'};
  const snapshotPattern = r'^[0-9a-f]{64}$';
  final prompting = const PlamoPrompting();
  for (final segment in segments) {
    final snapshot = segment['input_snapshot'];
    final sourceText = segment['source_text'];
    final separatorAfter = segment['separator_after'];
    final sourceLanguage = segment['source_language'];
    final targetLanguage = segment['target_language'];
    final context = segment['context'];
    if (snapshot is! String ||
        !RegExp(snapshotPattern).hasMatch(snapshot) ||
        !seen.add(snapshot) ||
        sourceText is! String ||
        sourceText.isEmpty ||
        separatorAfter is! String ||
        targetLanguage is! String ||
        sourceLanguage is! String ||
        (context != null && context is! String) ||
        !(sourceLanguage == 'en' && targetCodes.contains(targetLanguage) ||
            sourceLanguage == 'ja' && targetLanguage == 'en')) {
      throw const FormatException('Invalid retry segment');
    }
    final halves = halvedChunk((
      text: sourceText,
      separatorAfter: separatorAfter,
    ));
    if (halves == null) {
      childRows[snapshot] = const [];
      continue;
    }
    if (halves.map((part) => part.text + part.separatorAfter).join() !=
        sourceText + separatorAfter) {
      throw const FormatException('Retry split did not preserve source text');
    }
    final frame = prompting.prepare(
      sourceLanguage: sourceLanguage,
      targetLanguage: targetLanguage,
      context: context as String?,
    );
    childRows[snapshot] = [
      for (var index = 0; index < halves.length; index++)
        {
          'input_snapshot': sha256
              .convert(utf8.encode('$snapshot\t$index'))
              .toString(),
          'source_text': halves[index].text,
          'separator_after': halves[index].separatorAfter,
          'source_language': sourceLanguage,
          'target_language': targetLanguage,
          'prompt': frame(halves[index].text),
          if (context != null) 'context': context,
        },
    ];
  }
  stdout.writeln(jsonEncode({'children': childRows}));
}

void main(List<String> args) {
  try {
    if (args.length == 1 && args.single == '--split-retries') {
      _splitRetries();
      return;
    }
    if (args.length == 1 && args.single == '--ja-en') {
      final rows = _array(jsonDecode(stdin.readLineSync() ?? ''), 'WMT23');
      stdout.writeln(
        jsonEncode({
          'chunk_code_units': translationChunkCodeUnits,
          'samples': [
            for (final row in rows)
              _Row(
                lp: 'ja-en',
                domain: row['domain'] as String,
                segmentId: row['segment_id'] as int,
                documentId: '',
                badSource: false,
                source: row['source'] as String,
                target: row['reference'] as String,
              ).toJson('en'),
          ],
        }),
      );
      return;
    }
    final contextMode = _optionalArg(args, '--context-mode') ?? 'none';
    if (contextMode != 'none' && contextMode != 'previous') {
      throw ArgumentError('Unsupported PLaMo context strategy');
    }
    if (args.where((arg) => !arg.startsWith('--context-mode=')).length != 3 ||
        args.length > 4) {
      throw ArgumentError(
        'Use --manifest=<file> --data-dir=<directory> --output=<file> '
        '[--context-mode=none|previous]',
      );
    }
    final manifestFile = File(_requiredArg(args, '--manifest'));
    final directory = Directory(_requiredArg(args, '--data-dir'));
    final output = File(_requiredArg(args, '--output'));
    final manifestBytes = manifestFile.readAsBytesSync();
    final manifest = _object(
      jsonDecode(utf8.decode(manifestBytes, allowMalformed: false)),
      'manifest',
    );
    final selection = _object(manifest['selection'], 'selection');
    final domainsValue = selection['domains'];
    final validPerDomain = selection['valid_per_domain'];
    final expectedDigest = selection['selected_id_digest'];
    if (domainsValue is! List<Object?> ||
        domainsValue.any((domain) => domain is! String) ||
        validPerDomain is! int ||
        validPerDomain != 25 ||
        selection['exclude_bad_source'] != true ||
        selection['exclude_canary_from_scores'] != true ||
        expectedDigest != _selectedIdsDigest ||
        translationChunkCodeUnits != 300) {
      throw const FormatException(
        'The pinned WMT24++ sample or chunk policy changed',
      );
    }
    final domains = domainsValue.cast<String>();
    final filePins = _filePins(manifest);
    final allRows = <String, List<_Row>>{};
    final selectedByPair = <String, List<_Row>>{};
    String? commonSelectionDigest;
    Map<
      int,
      ({String domain, String documentId, bool badSource, String source})
    >?
    commonSources;
    final precedingByPair = <String, Map<int, _Row?>>{};
    for (final entry in filePins.entries) {
      final rows = _readRows(
        directory,
        entry.key,
        entry.value.name,
        entry.value.sha256,
      );
      final sources = _sourceMap(rows);
      if (commonSources != null && sources.length != commonSources.length) {
        throw const FormatException('WMT24++ source maps do not align');
      }
      if (commonSources != null) {
        for (final sourceEntry in commonSources.entries) {
          if (sources[sourceEntry.key] != sourceEntry.value) {
            throw const FormatException('WMT24++ source maps do not align');
          }
        }
      }
      commonSources ??= sources;
      final selected = _select(rows, domains, validPerDomain);
      final selectedDigest = _selectionDigest(selected);
      if (selectedDigest != expectedDigest ||
          (commonSelectionDigest != null &&
              selectedDigest != commonSelectionDigest)) {
        throw const FormatException(
          'WMT24++ deterministic sample selection changed',
        );
      }
      commonSelectionDigest = selectedDigest;
      allRows[entry.key] = rows;
      selectedByPair[entry.key] = selected;
      precedingByPair[entry.key] = _precedingRows(rows);
    }

    final result = <String, Object?>{
      'schema_version': _preparedSchemaVersion,
      'dataset': {
        'repository': manifest['repository'],
        'revision': manifest['revision'],
        'manifest_sha256': sha256.convert(manifestBytes).toString(),
        'selection_rule': '25 valid segments per non-canary domain; SHA-256 of decimal UTF-8 segment_id ascending',
        'selected_id_digest': commonSelectionDigest,
        'files': {
          for (final entry in filePins.entries)
            entry.key: {
              'sha256': entry.value.sha256,
              'rows': 998,
              'target_language': entry.value.targetCode,
            },
        },
      },
      'model': {
        'repository': 'pfnet/plamo-3-translate-0.8b-GGUF',
        'revision': '437115d67f543bcf630eac1cdc0735f8cdee4b2e',
        'sha256': _modelSha256,
      },
      'runtime': {
        'repository': 'ggml-org/llama.cpp',
        'revision': _runtimeRevision,
        'compute_threads': 1,
        'sampler': 'greedy',
        'seed': 'not used by deterministic greedy sampling',
        'generation_budget': {
          'max_prompt_tokens': 2048,
          'minimum_output_tokens': 128,
          'output_tokens_per_prompt_token': 8,
        },
        'max_output_text_bytes': 65536,
        'memory_budget_bytes': 0,
        'control_message_budget_bytes': 1048576,
        'event_queue_budget_bytes': 1048576,
        'stop_strings': ['<|plamo:tag|>', '<|plamo:bos|>'],
        'prompting': contextMode == 'none'
            ? 'PlamoPrompting (PFML3), English source, no context/glossary/history/form'
            : 'PlamoPrompting (PFML3), English source, previous same-document source '
                  'segment last product chunk, no glossary/history/form',
        'context_strategy': contextMode,
        'chunk_code_units': translationChunkCodeUnits,
        'input_snapshot_binding': 'Deterministic benchmark correlation ID only; not document-state provenance.',
        'inference_path': 'Developer-only Kotoha native C API harness; does not qualify Android UI or package-consent flow.',
      },
      'canaries': {
        for (final entry in filePins.entries)
          entry.key: allRows[entry.key]!
              .singleWhere((row) => row.domain == 'canary')
              .toJson(
                entry.value.targetCode,
                contextMode: contextMode,
                previousRow:
                    precedingByPair[entry.key]![allRows[entry.key]!
                        .singleWhere((row) => row.domain == 'canary')
                        .segmentId],
              ),
      },
      'samples': {
        for (final entry in filePins.entries)
          entry.key: [
            for (final row in selectedByPair[entry.key]!)
              row.toJson(
                entry.value.targetCode,
                contextMode: contextMode,
                previousRow: precedingByPair[entry.key]![row.segmentId],
              ),
          ],
      },
    };
    output.writeAsStringSync('${jsonEncode(result)}\n', flush: true);
  } on Object catch (error) {
    stderr.writeln(
      'PLaMo quality input preparation failed: ${error.runtimeType}',
    );
    exitCode = 2;
  }
}
