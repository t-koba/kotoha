#!/usr/bin/env python3
"""Opt-in, developer-only PLaMo/WMT24++ quality baseline tooling.

A run measures a bounded range of one pinned direction/domain through the
offline Kotoha native C API. It stores only sample identifiers, status, and
chrF++ sufficient statistics. Aggregate recursively merges matching ranges
and the provenance-pinned complete Japanese seed; it never averages shard
scores or retains source/reference text or generated translations.
"""
import argparse
from datetime import datetime, timezone
import hashlib
import json
import math
import os
from pathlib import Path
import platform
import re
import subprocess
import sys
import time
import urllib.request

import smoke


ROOT = Path(__file__).resolve().parent
DATASET_MANIFEST = ROOT / 'model' / 'wmt24pp_fixtures.json'
MODEL_MANIFEST = ROOT / 'model' / 'plamo_fixtures.json'
SEED_REPORT = ROOT / 'model' / 'plamo_quality_seed.json'
DATASET_MAX_BYTES = 4 * 1024 * 1024
REQUEST_LIMIT_BYTES = 900_000
RUNNER_OUTPUT_MAX_BYTES = 32 * 1024 * 1024
STOP_STRINGS = ('<|plamo:tag|>', '<|plamo:bos|>')
SAMPLE_DOMAINS = ('literary', 'news', 'social', 'speech')
SAMPLES_PER_DOMAIN = 25
DEFAULT_SAMPLE_RANGE_COUNT = 5
SAMPLES_PER_DIRECTION = len(SAMPLE_DOMAINS) * SAMPLES_PER_DOMAIN
SELECTED_IDS_DIGEST = (
    'e8b85d24ec89e691901d44fca8dc764c45e9a4528080a9b4050dd93bdb2f6b44'
)
DIRECTIONS = ('en-ja_JP', 'en-gu_IN', 'en-kn_IN', 'en-ml_IN')
SEED_DIRECTION = 'en-ja_JP'
DATASET_REVISION = 'fd7405c06494bc66a57b25f55d217a72f96e60dc'
SELECTION_RULE = '25 valid segments per non-canary domain; SHA-256 of decimal UTF-8 segment_id ascending'
MODEL_REVISION = '437115d67f543bcf630eac1cdc0735f8cdee4b2e'
MODEL_REPOSITORY = 'pfnet/plamo-3-translate-0.8b-GGUF'
MODEL_NAME = 'plamo-3-translate-0.8b-Q4_K_M.gguf'
MODEL_SHA256 = (
    '70891ec70dc7ab4205745a38307867c2881b99239f20327927633abfe4bc9ec6'
)
ENGLISH_LICENSE_SHA256 = (
    '0a91796807d0f1641a0543f2ace9a973190d3acd71a6336251988af410d6c2f7'
)
JAPANESE_LICENSE_SHA256 = (
    '835e967f5a744c4a337e474f9f23a4cb879a6ac442fcc3e3a557df07d561c68a'
)
ACCEPTED_TERMS_SHA256 = ENGLISH_LICENSE_SHA256
RUNTIME_REVISION = '22d68b8ac3be9f81121b52268de6a8d094dacc07'
RUNTIME_CONFIG = {
    'repository': 'ggml-org/llama.cpp',
    'revision': RUNTIME_REVISION,
    'compute_threads': 1,
    'sampler': 'greedy',
    'seed': 'not used by deterministic greedy sampling',
    'max_output_tokens': 128,
    'memory_budget_bytes': 0,
    'control_message_budget_bytes': 1048576,
    'event_queue_budget_bytes': 1048576,
    'stop_strings': list(STOP_STRINGS),
    'prompting': 'PlamoPrompting (PFML3), English source, no context/glossary/history/form',
    'chunk_code_units': 300,
    'input_snapshot_binding': 'Deterministic benchmark correlation ID only; not document-state provenance.',
    'inference_path': 'Developer-only Kotoha native C API harness; does not qualify Android UI or package-consent flow.',
}
SACREBLEU_VERSION = '2.5.1'
METRIC_PARAMETERS = {
    'char_order': 6,
    'word_order': 2,
    'beta': 2,
    'lowercase': False,
    'whitespace': False,
    'eps_smoothing': False,
}
METRIC_CONFIG = {'name': 'chrF++', **METRIC_PARAMETERS}
METRIC_SIGNATURE = 'nrefs:1|case:mixed|eff:yes|nc:6|nw:2|space:no|version:2.5.1'
STATISTIC_COUNT = 3 * (METRIC_PARAMETERS['char_order'] +
                       METRIC_PARAMETERS['word_order'])
SHARD_KIND = 'direction_domain_shard'
AGGREGATE_KIND = 'aggregate_report'
SEED_KIND = 'completed_direction_seed'
SEED_ARTIFACT = {
    'workflow_run': '51688840787',
    'source_revision': 'ae8b4e44497d6bb5e357c3b8356a6c28592b6804',
    'report_artifact': 'plamo-quality-report/plamo-quality-report.json',
    'report_sha256': '08eb8bb3b3fbaf3d3e3c5b28cceee5c41199f09c08d84cba70bb889481d4e32d',
    'runner_sha256': '7d152874eb82fccc28b3e17f0da81ff9586206ee5ac158592f3122fe50791535',
    'platform': 'Linux-7.0.0-1020-azure-x86_64-with-glibc2.39',
    'machine': 'x86_64',
    'python': '3.12.16',
}
SEED_SCORE = 30.809476
SEED_DOMAIN_SCORES = {
    'literary': 26.031912,
    'news': 35.302141,
    'social': 33.702089,
    'speech': 26.412336,
}
SEED_CANARY = {
    'nonempty': True,
    'exact_reference_match': False,
    'output_sha256': '63d53371c0bfda549ef45745183d39c6799bbfb421969b2b4f24db61015ed099',
}
SAFE_CODE_PATTERN = re.compile(r'[A-Za-z0-9][A-Za-z0-9_.+-]{0,63}')
SHA256_PATTERN = re.compile(r'[0-9a-f]{64}')


def _read_json(path):
    return json.loads(Path(path).read_text(encoding='utf-8'))


def _file_digest(path):
    digest = hashlib.sha256()
    size = 0
    with Path(path).open('rb') as source:
        while block := source.read(1024 * 1024):
            size += len(block)
            digest.update(block)
    return size, digest.hexdigest()


def _dataset_pins():
    manifest = _read_json(DATASET_MANIFEST)
    if (manifest.get('repository') != 'google/wmt24pp' or
            manifest.get('revision') != DATASET_REVISION):
        raise RuntimeError('unreviewed WMT24++ fixture manifest')
    files = manifest.get('files')
    if not isinstance(files, list) or len(files) != 4:
        raise RuntimeError('unreviewed WMT24++ fixture list')
    expected = {'en-ja_JP', 'en-gu_IN', 'en-kn_IN', 'en-ml_IN'}
    result = {}
    for item in files:
        if not isinstance(item, dict):
            raise RuntimeError('invalid WMT24++ fixture row')
        lp, name, digest, target = (item.get(k) for k in
                                    ('lp', 'name', 'sha256', 'target_language'))
        if (lp not in expected or lp in result or name != lp + '.jsonl' or
                not isinstance(digest, str) or
                not SHA256_PATTERN.fullmatch(digest) or
                target != {'en-ja_JP': 'ja', 'en-gu_IN': 'gu',
                           'en-kn_IN': 'kn', 'en-ml_IN': 'ml'}[lp]):
            raise RuntimeError('invalid WMT24++ fixture pin')
        result[lp] = item
    if set(result) != expected:
        raise RuntimeError('incomplete WMT24++ fixture list')
    return manifest, result


def _model_pins():
    manifest = _read_json(MODEL_MANIFEST)
    files = manifest.get('files')
    if (manifest.get('revision') != MODEL_REVISION or
            not isinstance(files, list)):
        raise RuntimeError('unreviewed PLaMo fixture manifest')
    pins = {}
    for item in files:
        if (not isinstance(item, dict) or
                not isinstance(item.get('name'), str) or
                item['name'] in pins):
            raise RuntimeError('invalid PLaMo fixture row')
        pins[item['name']] = item
    if (pins.get(MODEL_NAME, {}).get('sha256') != MODEL_SHA256 or
            pins.get('LICENSE/en', {}).get('sha256') != ENGLISH_LICENSE_SHA256 or
            pins.get('LICENSE/ja', {}).get('sha256') != JAPANESE_LICENSE_SHA256):
        raise RuntimeError('unreviewed PLaMo fixture pins')
    return manifest, pins, pins[MODEL_NAME]


def _canonical_provenance():
    return {
        'model_sha256': MODEL_SHA256,
        'model_revision': MODEL_REVISION,
        'dataset_revision': DATASET_REVISION,
        'dataset_manifest_sha256':
            hashlib.sha256(DATASET_MANIFEST.read_bytes()).hexdigest(),
        'selected_id_digest': SELECTED_IDS_DIGEST,
        'runtime_revision': RUNTIME_REVISION,
        'runtime': RUNTIME_CONFIG,
        'sacrebleu': SACREBLEU_VERSION,
        'metric_signature': METRIC_SIGNATURE,
        'metric': dict(METRIC_CONFIG),
        'accepted_english_terms_sha256': ACCEPTED_TERMS_SHA256,
        'japanese_license_sha256': JAPANESE_LICENSE_SHA256,
    }


def _validate_metric_config(config):
    if not isinstance(config, dict) or set(config) != set(METRIC_CONFIG):
        raise RuntimeError('metric provenance does not match the pinned chrF++ setup')
    for key, expected in METRIC_CONFIG.items():
        actual = config[key]
        if type(expected) is bool:
            if type(actual) is not bool or actual is not expected:
                raise RuntimeError('metric provenance does not match the pinned chrF++ setup')
        elif type(expected) is int:
            if type(actual) is not int or actual != expected:
                raise RuntimeError('metric provenance does not match the pinned chrF++ setup')
        elif actual != expected:
            raise RuntimeError('metric provenance does not match the pinned chrF++ setup')


def _validate_provenance(provenance):
    _dataset_pins()
    _model_pins()
    if not isinstance(provenance, dict):
        raise RuntimeError('report provenance is missing')
    expected = _canonical_provenance()
    for key, value in expected.items():
        if key == 'metric':
            continue
        if provenance.get(key) != value:
            raise RuntimeError(
                f'provenance {key} does not match the pinned evaluation')
    _validate_metric_config(provenance.get('metric'))


def _metric():
    import sacrebleu
    from sacrebleu.metrics import CHRF
    if getattr(sacrebleu, '__version__', None) != SACREBLEU_VERSION:
        raise RuntimeError('sacrebleu version does not match the pinned evaluation')
    metric = CHRF(**METRIC_PARAMETERS)
    # CHRF includes the reference count in its signature, which SacreBLEU
    # establishes only after evaluating a corpus. Prime that public state with
    # one fixed reference before validating the pinned signature.
    metric.corpus_score(['signature probe'], [['signature probe']])
    if metric.get_signature().format() != METRIC_SIGNATURE:
        raise RuntimeError('chrF++ metric signature does not match the pinned evaluation')
    return metric


def _flatten_statistics(stats):
    if not isinstance(stats, (list, tuple)) or not stats:
        raise RuntimeError('CHRF++ segment statistics are empty')
    flat = []
    for item in stats:
        if isinstance(item, (list, tuple)):
            flat.extend(item)
        else:
            flat.append(item)
    if len(flat) != STATISTIC_COUNT:
        raise RuntimeError('CHRF++ segment statistics do not match the pinned orders')
    values = []
    for value in flat:
        if type(value) is not int or value < 0:
            raise RuntimeError('CHRF++ segment statistics are invalid')
        values.append(value)
    for index in range(0, STATISTIC_COUNT, 3):
        hyp, ref, match = values[index:index + 3]
        if match > hyp or match > ref:
            raise RuntimeError('CHRF++ segment statistics are invalid')
    return values


def _segment_statistics(metric, hypothesis, reference):
    reference_info = metric._extract_reference_info([reference])
    stats = metric._compute_segment_statistics(hypothesis, reference_info)
    return _flatten_statistics(stats)


def _pool_statistics(statistics):
    if not statistics:
        raise RuntimeError('no CHRF++ statistics to pool')
    pooled = [0] * STATISTIC_COUNT
    for row in statistics:
        values = _flatten_statistics(row)
        for index, value in enumerate(values):
            pooled[index] += value
    return pooled


def _score_from_statistics(metric, statistics):
    if not statistics:
        return None
    pooled = _pool_statistics(statistics)
    return round(metric._compute_score_from_stats(pooled).score, 6)


def acquire_dataset(directory, timeout_seconds):
    manifest, files = _dataset_pins()
    directory = Path(directory)
    directory.mkdir(parents=True, exist_ok=True)
    revision = manifest['revision']
    for item in files.values():
        target = directory / item['name']
        url = (f"https://huggingface.co/datasets/google/wmt24pp/resolve/"
               f"{revision}/{item['name']}?download=true")
        request = urllib.request.Request(
            url, headers={'User-Agent': 'Kotoha-developer-quality-probe/1'})
        temporary = target.with_name(target.name + '.pending')
        try:
            digest = hashlib.sha256()
            size = 0
            with urllib.request.urlopen(request, timeout=timeout_seconds) as response, \
                    temporary.open('xb') as output:
                while block := response.read(64 * 1024):
                    size += len(block)
                    if size > DATASET_MAX_BYTES:
                        raise RuntimeError('WMT24++ file exceeds the format bound')
                    digest.update(block)
                    output.write(block)
            if digest.hexdigest() != item['sha256']:
                raise RuntimeError('WMT24++ file SHA-256 mismatch')
            temporary.replace(target)
        except BaseException:
            try:
                temporary.unlink()
            except FileNotFoundError:
                pass
            raise
    print('Acquired and SHA-256 verified four pinned WMT24++ files.', flush=True)


def _chunk_request(segments):
    current = []
    for segment in segments:
        current = current + [segment]
        encoded = json.dumps(
            {'segments': current}, ensure_ascii=False,
            separators=(',', ':')).encode('utf-8')
        if len(encoded) <= REQUEST_LIMIT_BYTES:
            continue
        if len(current) == 1:
            raise RuntimeError('one prepared chunk exceeds the runtime request budget')
        yield current[:-1]
        current = [segment]
        encoded = json.dumps(
            {'segments': current}, ensure_ascii=False,
            separators=(',', ':')).encode('utf-8')
        if len(encoded) > REQUEST_LIMIT_BYTES:
            raise RuntimeError('one prepared chunk exceeds the runtime request budget')
    if current:
        yield current


def _runner_outputs(executable, model, segments, timeout_seconds):
    request = json.dumps(
        {'segments': segments}, ensure_ascii=False,
        separators=(',', ':')).encode('utf-8')
    try:
        result = subprocess.run(
            [str(executable), str(model)], input=request,
            stdout=subprocess.PIPE, stderr=subprocess.DEVNULL,
            timeout=timeout_seconds, check=False)
        stdout = result.stdout
        returncode = result.returncode
        timed_out = False
    except subprocess.TimeoutExpired as error:
        stdout = error.stdout or b''
        returncode = None
        timed_out = True
    if len(stdout) > RUNNER_OUTPUT_MAX_BYTES:
        return {}, None, False, 'runner_output_limit'
    outputs = {}
    terminal = None
    parse_error = False
    try:
        text = stdout.decode('utf-8', errors='strict')
        for line in text.splitlines():
            if not line:
                continue
            record = json.loads(line)
            if not isinstance(record, dict):
                raise ValueError('record')
            if record.get('kind') == 'segment':
                snapshot = record.get('input_snapshot')
                answer = record.get('text')
                if (not isinstance(snapshot, str) or snapshot in outputs or
                        not isinstance(answer, str)):
                    raise ValueError('segment')
                outputs[snapshot] = answer
            elif record.get('kind') == 'terminal':
                if terminal is not None:
                    raise ValueError('terminal')
                terminal = {
                    'outcome': record.get('outcome'),
                    'reason_code': record.get('reason_code'),
                }
            else:
                raise ValueError('kind')
    except (UnicodeError, ValueError, json.JSONDecodeError):
        parse_error = True
    error = None
    if timed_out:
        error = 'timeout'
    elif returncode != 0:
        error = f'runner_exit_{returncode}'
    elif parse_error:
        error = 'invalid_runner_output'
    elif terminal is None:
        error = 'missing_terminal_event'
    return outputs, terminal, error is None, error


def _split_truncated_segments(segments):
    parents = {}
    request_segments = []
    for segment in segments:
        snapshot = segment.get('input_snapshot')
        source_text = segment.get('source_text')
        separator_after = segment.get('separator_after')
        target_language = segment.get('target_language')
        if (not isinstance(snapshot, str) or
                not SHA256_PATTERN.fullmatch(snapshot) or
                not isinstance(source_text, str) or not source_text or
                not isinstance(separator_after, str) or
                target_language not in ('ja', 'gu', 'kn', 'ml') or
                snapshot in parents):
            raise RuntimeError('retry split input is invalid')
        parents[snapshot] = (source_text, separator_after, target_language)
        request_segments.append({
            'input_snapshot': snapshot,
            'source_text': source_text,
            'separator_after': separator_after,
            'target_language': target_language,
        })
    if not request_segments:
        return {}
    project_root = ROOT.parents[1]
    try:
        result = subprocess.run(
            ['dart', 'run', 'tools/engine_probe/plamo_quality_prepare.dart',
             '--split-retries'],
            input=json.dumps({'segments': request_segments}, ensure_ascii=False,
                             separators=(',', ':')).encode('utf-8'),
            stdout=subprocess.PIPE, stderr=subprocess.DEVNULL,
            timeout=120, check=False, cwd=project_root)
    except (OSError, subprocess.TimeoutExpired) as error:
        raise RuntimeError('product chunk retry helper failed') from error
    if result.returncode != 0:
        raise RuntimeError('product chunk retry helper failed')
    try:
        response = json.loads(result.stdout.decode('utf-8', errors='strict'))
    except (UnicodeError, ValueError) as error:
        raise RuntimeError(
            'product chunk retry helper returned invalid output') from error
    children_by_parent = (response.get('children')
                          if isinstance(response, dict) else None)
    if (not isinstance(children_by_parent, dict) or
            set(children_by_parent) != set(parents)):
        raise RuntimeError('product chunk retry helper returned invalid output')
    child_ids = set(parents)
    for parent, children in children_by_parent.items():
        if not isinstance(children, list) or len(children) not in (0, 2):
            raise RuntimeError('product chunk retry helper returned invalid output')
        source_text, separator_after, target_language = parents[parent]
        rebuilt = []
        for child in children:
            if (not isinstance(child, dict) or
                    set(child) != {'input_snapshot', 'source_text',
                                   'separator_after', 'source_language',
                                   'target_language', 'prompt'} or
                    not isinstance(child.get('input_snapshot'), str) or
                    not SHA256_PATTERN.fullmatch(child['input_snapshot']) or
                    child['input_snapshot'] in child_ids or
                    not isinstance(child.get('source_text'), str) or
                    not child['source_text'] or
                    not isinstance(child.get('separator_after'), str) or
                    child.get('source_language') != 'en' or
                    child.get('target_language') != target_language or
                    not isinstance(child.get('prompt'), str)):
                raise RuntimeError('product chunk retry helper returned invalid output')
            child_ids.add(child['input_snapshot'])
            rebuilt.append(child['source_text'] + child['separator_after'])
        if children and ''.join(rebuilt) != source_text + separator_after:
            raise RuntimeError('product chunk retry helper changed source text')
    return children_by_parent


def _run_chunks_with_retries(executable, model, segments, separators, deadline):
    active = [
        {
            'segment': segment,
            'root_snapshot': segment['input_snapshot'],
            'path': (),
            'separator_after': separators[segment['input_snapshot']],
        }
        for segment in segments
    ]
    leaves = {}
    failures = {}
    runner_errors = []
    retry_splits = 0
    batch_index = 0
    while active:
        work_by_snapshot = {
            work['segment']['input_snapshot']: work for work in active
        }
        if len(work_by_snapshot) != len(active):
            raise RuntimeError('retry input snapshots are not unique')
        try:
            batches = list(_chunk_request(
                [work['segment'] for work in active]))
        except RuntimeError:
            for work in active:
                failures.setdefault(work['root_snapshot'], set()).add(
                    'request_too_large')
            runner_errors.append({
                'batch': batch_index,
                'error': 'request_too_large',
            })
            break
        next_active = []
        timed_out = False
        for batch_number, batch in enumerate(batches):
            if time.monotonic() >= deadline:
                for remaining_batch in batches[batch_number:]:
                    for segment in remaining_batch:
                        work = work_by_snapshot[segment['input_snapshot']]
                        failures.setdefault(work['root_snapshot'], set()).add(
                            'overall_timeout')
                runner_errors.append({
                    'batch': batch_index,
                    'error': 'overall_timeout',
                })
                timed_out = True
                break
            works = [work_by_snapshot[segment['input_snapshot']]
                     for segment in batch]
            batch_snapshots = {segment['input_snapshot'] for segment in batch}
            outputs, terminal, valid, error = _runner_outputs(
                executable, model, batch, deadline - time.monotonic())
            for snapshot in outputs:
                if snapshot not in batch_snapshots:
                    runner_errors.append({
                        'batch': batch_index,
                        'error': 'unknown_input_snapshot',
                    })
            truncation = (
                valid and terminal is not None and
                terminal.get('outcome') == 'failed' and
                terminal.get('reason_code') == 'output_truncated'
            )
            succeeded = (
                valid and terminal is not None and
                terminal.get('outcome') == 'succeeded'
            )
            if not (truncation or succeeded):
                if not valid:
                    failure = error or 'runner_protocol_error'
                else:
                    failure = terminal.get('reason_code') or 'native_terminal_failure'
                for work in works:
                    failures.setdefault(work['root_snapshot'], set()).add(failure)
                runner_errors.append({
                    'batch': batch_index,
                    'error': failure if not valid else 'native_terminal_failure',
                    **({'reason_code': failure} if terminal else {}),
                })
                batch_index += 1
                continue
            for work in works:
                snapshot = work['segment']['input_snapshot']
                if snapshot in outputs:
                    leaves.setdefault(work['root_snapshot'], []).append((
                        work['path'], _parse_output(outputs[snapshot]),
                        work['separator_after']))
            missing = [work for work in works
                       if work['segment']['input_snapshot'] not in outputs]
            if not missing:
                batch_index += 1
                continue
            if truncation:
                try:
                    split_input = [
                        {
                            **work['segment'],
                            'separator_after': work['separator_after'],
                        }
                        for work in missing
                    ]
                    children_by_parent = _split_truncated_segments(split_input)
                except RuntimeError:
                    for work in missing:
                        failures.setdefault(work['root_snapshot'], set()).add(
                            'retry_split_failed')
                    runner_errors.append({
                        'batch': batch_index,
                        'error': 'retry_split_failed',
                        'reason_code': 'output_truncated',
                    })
                    batch_index += 1
                    continue
                unsplittable = False
                for work in missing:
                    parent = work['segment']['input_snapshot']
                    children = children_by_parent[parent]
                    if len(children) != 2:
                        failures.setdefault(work['root_snapshot'], set()).add(
                            'output_truncated')
                        unsplittable = True
                        continue
                    retry_splits += 1
                    for child_index, child in enumerate(children):
                        next_active.append({
                            'segment': {
                                key: child[key]
                                for key in ('input_snapshot', 'source_text',
                                            'source_language', 'target_language',
                                            'prompt')
                            },
                            'root_snapshot': work['root_snapshot'],
                            'path': work['path'] + (child_index,),
                            'separator_after': child['separator_after'],
                        })
                if unsplittable:
                    runner_errors.append({
                        'batch': batch_index,
                        'error': 'native_terminal_failure',
                        'reason_code': 'output_truncated',
                    })
            else:
                for work in missing:
                    failures.setdefault(work['root_snapshot'], set()).add(
                        'missing_chunk_output')
            batch_index += 1
        if timed_out:
            for work in next_active:
                failures.setdefault(work['root_snapshot'], set()).add(
                    'overall_timeout')
            break
        active = next_active
    answers = {}
    for root_snapshot, pieces in leaves.items():
        if root_snapshot in failures:
            continue
        pieces.sort(key=lambda piece: piece[0])
        answers[root_snapshot] = ''.join(
            text + (separator if index + 1 < len(pieces) else '')
            for index, (_, text, separator) in enumerate(pieces))
    return answers, failures, runner_errors, retry_splits


def _parse_output(text):
    result = text
    for stop in STOP_STRINGS:
        if result.endswith(stop):
            result = result[:-len(stop)]
    return result.strip()


def _validate_sample_selection(samples, dataset_pins):
    if not isinstance(samples, dict) or set(samples) != set(dataset_pins):
        raise RuntimeError('prepared benchmark sample directions do not match the pins')
    for lp, rows in samples.items():
        if not isinstance(rows, list) or len(rows) != SAMPLES_PER_DIRECTION:
            raise RuntimeError('prepared benchmark sample selection is incomplete')
        pairs = []
        for row in rows:
            if (not isinstance(row, dict) or
                    row.get('domain') not in SAMPLE_DOMAINS or
                    type(row.get('segment_id')) is not int or
                    row['segment_id'] < 0):
                raise RuntimeError('prepared benchmark sample identity is invalid')
            pairs.append((row['domain'], row['segment_id']))
        if (len(set(pairs)) != SAMPLES_PER_DIRECTION or
                any(sum(domain == expected for domain, _ in pairs) !=
                    SAMPLES_PER_DOMAIN for expected in SAMPLE_DOMAINS)):
            raise RuntimeError('prepared benchmark sample selection is incomplete')
        canonical = '\n'.join(
            f'{domain}\t{segment_id}'
            for domain, segment_id in sorted(pairs)
        )
        if hashlib.sha256(canonical.encode('utf-8')).hexdigest() != SELECTED_IDS_DIGEST:
            raise RuntimeError('prepared benchmark sample selection does not match the pinned IDs')


def _measure(prepared, executable, model, timeout_seconds, direction, domain,
             sample_start=0, sample_count=SAMPLES_PER_DOMAIN):
    start = time.monotonic()
    if os.environ.get('KOTOHA_PLAMO_TERMS_ACCEPTED_SHA256') != ACCEPTED_TERMS_SHA256:
        raise RuntimeError('the exact pinned PLaMo English license digest was not accepted')
    if (type(sample_start) is not int or type(sample_count) is not int or
            sample_start < 0 or sample_count < 1 or
            sample_start + sample_count > SAMPLES_PER_DOMAIN):
        raise RuntimeError('sample range is outside the pinned domain selection')
    expected = _read_json(prepared)
    if (expected.get('schema_version') != 1 or
            expected.get('dataset', {}).get('repository') != 'google/wmt24pp' or
            expected.get('dataset', {}).get('revision') != DATASET_REVISION or
            expected.get('dataset', {}).get('selection_rule') != SELECTION_RULE or
            expected.get('dataset', {}).get('selected_id_digest') !=
            SELECTED_IDS_DIGEST):
        raise RuntimeError('prepared benchmark inputs are not the pinned WMT24++ sample')
    dataset_manifest_bytes = DATASET_MANIFEST.read_bytes()
    if expected['dataset'].get('manifest_sha256') != hashlib.sha256(
            dataset_manifest_bytes).hexdigest():
        raise RuntimeError('prepared benchmark input manifest digest mismatch')
    _, dataset_pins = _dataset_pins()
    if direction not in dataset_pins:
        raise RuntimeError('requested direction is not a pinned WMT24++ direction')
    if domain not in SAMPLE_DOMAINS:
        raise RuntimeError('requested domain is not a pinned WMT24++ domain')
    prepared_files = expected['dataset'].get('files', {})
    if set(prepared_files) != set(dataset_pins):
        raise RuntimeError('prepared benchmark directions do not match the manifest')
    for lp, pin in dataset_pins.items():
        row = prepared_files[lp]
        if (not isinstance(row, dict) or row.get('sha256') != pin['sha256'] or
                row.get('rows') != 998 or
                row.get('target_language') != pin['target_language']):
            raise RuntimeError('prepared benchmark file metadata does not match its pin')
    _validate_sample_selection(expected.get('samples'), dataset_pins)
    domain_samples = sorted(
        (sample for sample in expected['samples'][direction]
         if isinstance(sample, dict) and sample.get('domain') == domain),
        key=lambda sample: sample.get('segment_id', -1),
    )
    if len(domain_samples) != SAMPLES_PER_DOMAIN:
        raise RuntimeError('prepared benchmark domain selection is incomplete')
    samples = domain_samples[sample_start:sample_start + sample_count]
    model_manifest, pins, model_pin = _model_pins()
    expected_model = {
        'repository': MODEL_REPOSITORY,
        'revision': model_manifest['revision'],
        'sha256': model_pin['sha256'],
    }
    if (expected.get('model') != expected_model or
            expected.get('runtime') != RUNTIME_CONFIG):
        raise RuntimeError('prepared model/runtime settings do not match the pinned route')
    fixture_dir = Path(model).parent
    for name in ('LICENSE/en', 'LICENSE/ja', model_pin['name']):
        pin = pins[name]
        smoke.verify_file(fixture_dir / pin['sha256'], pin,
                          gguf=name == model_pin['name'])

    metric = _metric()
    metric_signature = metric.get_signature().format()

    target_language = dataset_pins[direction]['target_language']
    chunks = []
    chunk_owner = {}
    for selection_index, sample in enumerate(samples, sample_start):
        if (type(sample.get('segment_id')) is not int or
                not isinstance(sample.get('chunks'), list) or
                len(sample['chunks']) == 0):
            raise RuntimeError('selected WMT segment has no chunks')
        for chunk in sample['chunks']:
            snapshot = chunk['input_snapshot']
            if snapshot in chunk_owner:
                raise RuntimeError('prepared input snapshot is not unique')
            chunk_owner[snapshot] = {
                'index': chunk['index'],
                'separator_after': chunk['separator_after'],
                'text': None,
                'received': False,
                'failure_codes': [],
            }
            chunks.append({
                'input_snapshot': snapshot,
                'source_text': chunk['source_text'],
                'source_language': 'en',
                'target_language': target_language,
                'prompt': chunk['prompt'],
            })
    canary = expected['canaries'][direction]
    if not isinstance(canary, dict) or len(canary['chunks']) != 1:
        raise RuntimeError('pinned WMT canary unexpectedly split')
    canary_chunk = canary['chunks'][0]
    canary_snapshot = canary_chunk['input_snapshot']
    if canary_snapshot in chunk_owner:
        raise RuntimeError('canary input snapshot collides with scored input')
    chunk_owner[canary_snapshot] = {
        'index': 0,
        'separator_after': canary_chunk['separator_after'],
        'text': None,
        'received': False,
        'failure_codes': [],
    }
    chunks.append({
        'input_snapshot': canary_snapshot,
        'source_text': canary_chunk['source_text'],
        'source_language': 'en',
        'target_language': target_language,
        'prompt': canary_chunk['prompt'],
    })

    deadline = time.monotonic() + timeout_seconds
    separators = {
        snapshot: owner['separator_after']
        for snapshot, owner in chunk_owner.items()
    }
    outputs, failures, runner_errors, retry_splits = _run_chunks_with_retries(
        executable, model, chunks, separators, deadline)
    for snapshot, text in outputs.items():
        owner = chunk_owner.get(snapshot)
        if owner is None:
            runner_errors.append({
                'direction': direction,
                'domain': domain,
                'error': 'unknown_input_snapshot',
            })
            continue
        owner['text'] = text
        owner['received'] = True
    for snapshot, codes in failures.items():
        owner = chunk_owner.get(snapshot)
        if owner is not None:
            owner['failure_codes'].extend(codes)
    runner_errors = [
        {
            'direction': direction,
            'domain': domain,
            **error_record,
        }
        for error_record in runner_errors
    ]
    completed_chunks = sum(
        owner['received'] for owner in chunk_owner.values())

    rows = []
    complete_count = 0
    for selection_index, sample in enumerate(samples, sample_start):
        piece_answers = []
        missing = 0
        reasons = set()
        for chunk in sample['chunks']:
            owner = chunk_owner[chunk['input_snapshot']]
            answer = owner['text']
            if not answer:
                missing += 1
                reasons.add('empty_chunk_output' if owner['received']
                            else 'missing_chunk_output')
                reasons.update(owner['failure_codes'])
                continue
            piece_answers.append((chunk['index'], answer,
                                  chunk['separator_after']))
        complete = missing == 0 and len(piece_answers) == len(sample['chunks'])
        row = {
            'domain': sample['domain'],
            'segment_id': sample['segment_id'],
            'selection_index': selection_index,
            'status': 'complete' if complete else 'incomplete',
            'reason_codes': [],
        }
        if complete:
            piece_answers.sort(key=lambda item: item[0])
            hypothesis = ''.join(answer + separator
                                 for _, answer, separator in piece_answers)
            row['sufficient_statistics'] = _segment_statistics(
                metric, hypothesis, sample['reference'])
            complete_count += 1
        else:
            row['reason_codes'] = sorted(reasons)
        rows.append(row)

    canary_text = chunk_owner[canary_snapshot]['text']
    canary_sentinel = {
        'nonempty': bool(canary_text),
        'exact_reference_match': bool(
            canary_text and canary_text == canary['reference'].strip()),
        'output_sha256': (hashlib.sha256(canary_text.encode('utf-8')).hexdigest()
                          if canary_text else None),
    }
    all_complete = (
        len(samples) == sample_count and
        complete_count == sample_count and
        canary_sentinel['nonempty'] and
        not runner_errors
    )

    runner_sha256 = _file_digest(executable)[1]
    environment = {
        'platform': platform.platform(),
        'machine': platform.machine(),
        'python': platform.python_version(),
        'sacrebleu': SACREBLEU_VERSION,
        'metric_signature': metric_signature,
        'runner_sha256': runner_sha256,
        'source_revision': os.environ.get('GITHUB_SHA'),
    }
    provenance = _canonical_provenance()
    provenance.update({
        'runner_sha256': runner_sha256,
        'platform': environment['platform'],
        'machine': environment['machine'],
        'python': environment['python'],
        'source_revision': environment['source_revision'],
        'workflow_run': os.environ.get('GITHUB_RUN_ID'),
    })
    report = {
        'schema_version': 2,
        'kind': SHARD_KIND,
        'captured_at_utc': datetime.now(timezone.utc).isoformat(),
        'status': 'complete' if all_complete else 'incomplete',
        'direction': direction,
        'domain': domain,
        'sample_range': {'start': sample_start, 'count': sample_count},
        'provenance': provenance,
        'runtime_scope': {
            'inference_path': 'Kotoha native C API through a developer-only host harness',
            'consumer_retry_policy': (
                'Product halvedChunk retry after output_truncated, '
                'preserving separators'
            ),
            'excluded': 'Android UI, package import/consent flow, and target-device performance',
            'input_snapshot': 'Deterministic benchmark correlation only; not document-state provenance.',
            'outputs': 'Raw translations are retained only in process memory and are not written to the report.',
        },
        'samples': rows,
        'canary_sentinel': canary_sentinel,
        'runner_errors': runner_errors,
        'chunks_requested': len(chunks),
        'chunks_completed': completed_chunks,
        'retry_splits': retry_splits,
        'elapsed_seconds': round(time.monotonic() - start, 3),
        'comparator': {
            'status': 'unavailable',
            'reason': 'No exact released MTME system output has been obtained and aligned to this sample.',
            'noninferiority_verdict': None,
        },
        'quality_claim': None,
        'device_performance_claim': None,
        'human_quality_claim': None,
    }
    return report, all_complete


def _valid_score(value):
    return (type(value) in (int, float) and math.isfinite(value) and
            0.0 <= value <= 100.0)


def _load_seed():
    try:
        seed = _read_json(SEED_REPORT)
    except (OSError, ValueError) as error:
        raise RuntimeError('completed direction seed is unavailable') from error
    if not isinstance(seed, dict):
        raise RuntimeError('completed direction seed is invalid')
    if (set(seed) != {
            'schema_version', 'kind', 'direction', 'status', 'score',
            'requested_examples', 'complete_examples', 'missing_chunks',
            'canary_sentinel', 'by_domain', 'provenance'} or
            seed.get('schema_version') != 1 or seed.get('kind') != SEED_KIND):
        raise RuntimeError('completed direction seed has an unexpected schema')
    if seed.get('direction') != SEED_DIRECTION:
        raise RuntimeError('completed direction seed is not the pinned Japanese direction')
    provenance = seed.get('provenance')
    _validate_provenance(provenance)
    if set(provenance) != set(_canonical_provenance()) | set(SEED_ARTIFACT):
        raise RuntimeError('completed direction seed provenance shape changed')
    if any(provenance.get(key) != value
           for key, value in SEED_ARTIFACT.items()):
        raise RuntimeError('completed direction seed artifact provenance changed')
    canary = seed.get('canary_sentinel')
    if canary != SEED_CANARY:
        raise RuntimeError('completed direction seed canary changed')
    if (seed.get('status') != 'complete' or
            seed.get('requested_examples') != SAMPLES_PER_DIRECTION or
            seed.get('complete_examples') != SAMPLES_PER_DIRECTION or
            seed.get('missing_chunks') != 0):
        raise RuntimeError('completed direction seed is not complete')
    if seed.get('score') != SEED_SCORE:
        raise RuntimeError('completed direction seed score changed')
    by_domain = seed.get('by_domain')
    if not isinstance(by_domain, dict) or set(by_domain) != set(SAMPLE_DOMAINS):
        raise RuntimeError('completed direction seed domains do not match the pinned selection')
    for domain in SAMPLE_DOMAINS:
        row = by_domain[domain]
        if (not isinstance(row, dict) or set(row) != {
                'score', 'requested_examples', 'complete_examples'} or
                row.get('requested_examples') != SAMPLES_PER_DOMAIN or
                row.get('complete_examples') != SAMPLES_PER_DOMAIN or
                row.get('score') != SEED_DOMAIN_SCORES[domain]):
            raise RuntimeError('completed direction seed domain summary is invalid')
    return seed


def _validate_reason_codes(codes, description):
    if not isinstance(codes, list):
        raise RuntimeError(f'invalid {description}')
    for code in codes:
        if (not isinstance(code, str) or
                not SAFE_CODE_PATTERN.fullmatch(code)):
            raise RuntimeError(f'invalid {description}')
    return codes


def _validate_shard_report(report):
    if not isinstance(report, dict) or report.get('schema_version') != 2:
        raise RuntimeError('shard report schema version is not 2')
    if report.get('kind') != SHARD_KIND:
        raise RuntimeError('report is not a direction/domain shard')
    status = report.get('status')
    if status not in ('complete', 'incomplete', 'failed'):
        raise RuntimeError('shard report status is invalid')
    direction, domain = report.get('direction'), report.get('domain')
    if direction not in DIRECTIONS or direction == SEED_DIRECTION:
        raise RuntimeError('shard direction is not one of the unfinished directions')
    if domain not in SAMPLE_DOMAINS:
        raise RuntimeError('shard domain is not one of the pinned domains')
    if status == 'failed':
        sample_range = report.get('sample_range')
        if (not isinstance(sample_range, dict) or
                set(sample_range) != {'start', 'count'} or
                type(sample_range['start']) is not int or
                type(sample_range['count']) is not int or
                sample_range['start'] < 0 or sample_range['count'] < 1 or
                sample_range['start'] + sample_range['count'] > SAMPLES_PER_DOMAIN):
            raise RuntimeError('failed shard sample range is invalid')
        _validate_reason_codes([report.get('failure_kind')], 'shard failure code')
        return (direction, domain, [], None, None, None,
                [{'error': 'shard_failed', 'reason_code': report['failure_kind']}],
                sample_range)

    provenance = report.get('provenance')
    _validate_provenance(provenance)
    environment = {
        key: provenance.get(key)
        for key in ('runner_sha256', 'platform', 'machine', 'python',
                    'source_revision', 'sacrebleu', 'metric_signature')
    }
    if (not isinstance(environment['runner_sha256'], str) or
            not SHA256_PATTERN.fullmatch(environment['runner_sha256']) or
            any(not isinstance(environment[key], str) or not environment[key]
                for key in ('platform', 'machine', 'python')) or
            not isinstance(environment['source_revision'], str) or
            not re.fullmatch(r'(?:[0-9a-f]{40}|[0-9a-f]{64})',
                             environment['source_revision'])):
        raise RuntimeError('shard environment provenance is invalid')
    signature = tuple(environment[key] for key in (
        'runner_sha256', 'platform', 'machine', 'python', 'source_revision',
        'sacrebleu', 'metric_signature'))

    sample_range = report.get('sample_range')
    if (not isinstance(sample_range, dict) or
            set(sample_range) != {'start', 'count'} or
            type(sample_range['start']) is not int or
            type(sample_range['count']) is not int or
            sample_range['start'] < 0 or sample_range['count'] < 1 or
            sample_range['start'] + sample_range['count'] > SAMPLES_PER_DOMAIN):
        raise RuntimeError('shard sample range is invalid')
    canary = report.get('canary_sentinel')
    if (not isinstance(canary, dict) or
            type(canary.get('nonempty')) is not bool or
            type(canary.get('exact_reference_match')) is not bool):
        raise RuntimeError('invalid canary sentinel')
    digest = canary.get('output_sha256')
    if digest is not None and (not isinstance(digest, str) or
                               not SHA256_PATTERN.fullmatch(digest)):
        raise RuntimeError('invalid canary sentinel')
    if canary['nonempty'] != (digest is not None):
        raise RuntimeError('canary sentinel digest does not match its status')

    errors = report.get('runner_errors')
    if not isinstance(errors, list):
        raise RuntimeError('invalid runner errors')
    for error in errors:
        if not isinstance(error, dict):
            raise RuntimeError('invalid runner errors')
        _validate_reason_codes([error.get('error')], 'runner error code')
        if error.get('reason_code') is not None:
            _validate_reason_codes([error.get('reason_code')], 'runner reason code')
        if error.get('batch') is not None and (
                type(error['batch']) is not int or error['batch'] < 0):
            raise RuntimeError('invalid runner error batch')

    raw_rows = report.get('samples')
    count, start = sample_range['count'], sample_range['start']
    if not isinstance(raw_rows, list) or len(raw_rows) != count:
        raise RuntimeError('shard sample rows do not match its sample range')
    rows, indices, seen = [], set(), set()
    for raw in raw_rows:
        if (not isinstance(raw, dict) or raw.get('domain') != domain or
                type(raw.get('segment_id')) is not int or
                raw['segment_id'] < 0 or type(raw.get('selection_index')) is not int):
            raise RuntimeError('invalid shard sample identity')
        index = raw['selection_index']
        if (index < start or index >= start + count or index in indices or
                raw['segment_id'] in seen):
            raise RuntimeError('shard sample identity is invalid or duplicated')
        indices.add(index)
        seen.add(raw['segment_id'])
        row_status = raw.get('status')
        if row_status == 'complete':
            reasons = raw.get('reason_codes', [])
            _validate_reason_codes(reasons, 'sample reason codes')
            if reasons:
                raise RuntimeError('complete sample must not carry reason codes')
            statistics = _flatten_statistics(raw.get('sufficient_statistics'))
        elif row_status == 'incomplete':
            reasons = raw.get('reason_codes')
            if not isinstance(reasons, list) or not reasons:
                raise RuntimeError('incomplete sample requires safe reason codes')
            _validate_reason_codes(reasons, 'sample reason codes')
            if raw.get('sufficient_statistics') is not None:
                raise RuntimeError('incomplete sample must not carry CHRF++ statistics')
            statistics = None
        else:
            raise RuntimeError('shard sample status is invalid')
        rows.append({
            'domain': domain,
            'segment_id': raw['segment_id'],
            'selection_index': index,
            'status': row_status,
            'reason_codes': sorted(set(reasons)),
            'sufficient_statistics': statistics,
        })
    if indices != set(range(start, start + count)):
        raise RuntimeError('shard sample indices do not match its sample range')
    computed_status = (
        'complete' if all(row['status'] == 'complete' for row in rows) and
        canary['nonempty'] and not errors else 'incomplete'
    )
    if status != computed_status:
        raise RuntimeError('shard status does not match its sample and canary results')
    return direction, domain, rows, signature, environment, canary, errors, sample_range


def _merge_shard_reports(reports):
    merged, selection_ids, environments, canaries = {}, {}, {}, {}
    errors, missing_reasons = {}, {}
    for report in reports:
        direction, domain, rows, signature, environment, canary, runner_errors, sample_range = (
            _validate_shard_report(report))
        if signature is not None:
            previous = environments.setdefault(direction, environment)
            previous_signature = tuple(previous[key] for key in environment)
            if previous_signature != signature:
                raise RuntimeError('shard reports for one direction have incompatible environments')
        if canary is not None:
            canaries.setdefault((direction, domain), []).append(canary)
        if report.get('status') == 'failed':
            for index in range(sample_range['start'],
                               sample_range['start'] + sample_range['count']):
                missing_reasons.setdefault((direction, domain, index), set()).add(
                    'shard_failed')
        for error in runner_errors:
            item = {
                'direction': direction,
                'domain': domain,
                'error': error['error'],
            }
            if error.get('batch') is not None:
                item['batch'] = error['batch']
            if error.get('reason_code') is not None:
                item['reason_code'] = error['reason_code']
            errors[json.dumps(item, sort_keys=True)] = item
        for row in rows:
            index_key = (direction, domain, row['selection_index'])
            known_id = selection_ids.setdefault(index_key, row['segment_id'])
            if known_id != row['segment_id']:
                raise RuntimeError('shard sample index maps to conflicting segment IDs')
            identity = (direction, domain, row['segment_id'])
            current = merged.get(identity)
            if current is None:
                merged[identity] = row
            elif current['selection_index'] != row['selection_index']:
                raise RuntimeError('shard sample identity maps to conflicting selection indices')
            elif current['status'] == 'complete' and row['status'] == 'complete':
                if current['sufficient_statistics'] != row['sufficient_statistics']:
                    raise RuntimeError('shard reports contain conflicting complete sample statistics')
            elif row['status'] == 'complete':
                merged[identity] = row
            elif current['status'] != 'complete':
                merged[identity] = {
                    **current,
                    'reason_codes': sorted(set(current['reason_codes']) |
                                           set(row['reason_codes'])),
                }
    return merged, environments, canaries, list(errors.values()), missing_reasons


def _aggregate_reports(reports_dir, source_revision=None):
    seed = _load_seed()
    directory = Path(reports_dir)
    if not directory.is_dir():
        raise RuntimeError('shard reports directory is missing')
    reports = []
    for path in sorted(directory.rglob('*.json')):
        try:
            reports.append(_read_json(path))
        except (OSError, ValueError) as error:
            raise RuntimeError('shard report is not valid JSON') from error
    merged, environments, canaries, runner_errors, missing_reasons = (
        _merge_shard_reports(reports))
    if source_revision is not None:
        if not isinstance(source_revision, str) or not re.fullmatch(
                r'(?:[0-9a-f]{40}|[0-9a-f]{64})', source_revision):
            raise RuntimeError('aggregate source revision is invalid')
        if any(environment['source_revision'] != source_revision
               for environment in environments.values()):
            raise RuntimeError('shard source revision does not match the aggregate')

    ids_by_domain_index = {}
    domain_rows = {
        (direction, domain): []
        for direction in DIRECTIONS if direction != SEED_DIRECTION
        for domain in SAMPLE_DOMAINS
    }
    for (direction, domain, _), row in merged.items():
        key = (domain, row['selection_index'])
        known_id = ids_by_domain_index.setdefault(key, row['segment_id'])
        if known_id != row['segment_id']:
            raise RuntimeError('pinned sample identity differs across directions')
        domain_rows[(direction, domain)].append(row)
    for rows in domain_rows.values():
        rows.sort(key=lambda row: row['selection_index'])

    directions = {}
    all_complete = True
    for direction in DIRECTIONS:
        if direction == SEED_DIRECTION:
            # The retained v1 report has the full selection digest, not all IDs.
            by_domain = {}
            for domain in SAMPLE_DOMAINS:
                seed_domain = seed['by_domain'][domain]
                by_domain[domain] = {
                    'status': 'complete',
                    'requested_examples': SAMPLES_PER_DOMAIN,
                    'complete_examples': SAMPLES_PER_DOMAIN,
                    'incomplete_examples': 0,
                    'score': seed_domain['score'],
                    'canary_nonempty': seed['canary_sentinel']['nonempty'],
                    'samples': [
                        {
                            'selection_index': index,
                            'segment_id': ids_by_domain_index.get((domain, index)),
                            'status': 'complete',
                            'reason_codes': [],
                        }
                        for index in range(SAMPLES_PER_DOMAIN)
                    ],
                }
            directions[direction] = {
                'status': 'complete',
                'requested_examples': SAMPLES_PER_DIRECTION,
                'complete_examples': SAMPLES_PER_DIRECTION,
                'incomplete_examples': 0,
                'score': seed['score'],
                'environment': {
                    key: seed['provenance'][key]
                    for key in ('runner_sha256', 'platform', 'machine', 'python',
                                'source_revision', 'sacrebleu', 'metric_signature')
                },
                'by_domain': by_domain,
            }
            continue

        by_domain = {}
        full_selection = True
        direction_complete = True
        direction_statistics = []
        direction_complete_count = 0
        for domain in SAMPLE_DOMAINS:
            rows = domain_rows[(direction, domain)]
            by_index = {row['selection_index']: row for row in rows}
            if set(by_index) != set(range(SAMPLES_PER_DOMAIN)):
                full_selection = False
            complete_count = sum(row['status'] == 'complete' for row in rows)
            direction_complete_count += complete_count
            canary_nonempty = any(
                item['nonempty'] for item in canaries.get((direction, domain), []))
            domain_complete = (
                len(by_index) == SAMPLES_PER_DOMAIN and
                complete_count == SAMPLES_PER_DOMAIN and canary_nonempty
            )
            direction_complete = direction_complete and domain_complete
            if domain_complete:
                domain_statistics = [
                    by_index[index]['sufficient_statistics']
                    for index in range(SAMPLES_PER_DOMAIN)
                ]
                direction_statistics.extend(domain_statistics)
            else:
                domain_statistics = []
            samples = []
            for index in range(SAMPLES_PER_DOMAIN):
                row = by_index.get(index)
                if row is None:
                    samples.append({
                        'selection_index': index,
                        'segment_id': ids_by_domain_index.get((domain, index)),
                        'status': 'missing',
                        'reason_codes': sorted(missing_reasons.get(
                            (direction, domain, index), {'no_reported_sample'})),
                    })
                else:
                    samples.append({
                        'selection_index': index,
                        'segment_id': row['segment_id'],
                        'status': row['status'],
                        'reason_codes': row['reason_codes'],
                    })
            by_domain[domain] = {
                'status': 'complete' if domain_complete else 'incomplete',
                'requested_examples': SAMPLES_PER_DOMAIN,
                'complete_examples': complete_count,
                'incomplete_examples': SAMPLES_PER_DOMAIN - complete_count,
                'score': None,
                'canary_nonempty': canary_nonempty,
                'samples': samples,
            }

        if full_selection:
            canonical = '\n'.join(
                f'{domain}\t{by_domain[domain]["samples"][index]["segment_id"]}'
                for domain in SAMPLE_DOMAINS
                for index in range(SAMPLES_PER_DOMAIN)
            )
            if hashlib.sha256(canonical.encode('utf-8')).hexdigest() != SELECTED_IDS_DIGEST:
                raise RuntimeError('shard sample identities do not match the pinned selection')
            metric = _metric()
            for domain in SAMPLE_DOMAINS:
                rows = domain_rows[(direction, domain)]
                if (len(rows) == SAMPLES_PER_DOMAIN and all(
                        row['status'] == 'complete' for row in rows) and
                        by_domain[domain]['canary_nonempty']):
                    by_domain[domain]['score'] = _score_from_statistics(
                        metric, [row['sufficient_statistics'] for row in rows])
            if direction_complete:
                directions[direction] = {
                    'status': 'complete',
                    'requested_examples': SAMPLES_PER_DIRECTION,
                    'complete_examples': SAMPLES_PER_DIRECTION,
                    'incomplete_examples': 0,
                    'score': _score_from_statistics(metric, direction_statistics),
                    'environment': environments.get(direction),
                    'by_domain': by_domain,
                }
            else:
                directions[direction] = {
                    'status': 'incomplete',
                    'requested_examples': SAMPLES_PER_DIRECTION,
                    'complete_examples': direction_complete_count,
                    'incomplete_examples': SAMPLES_PER_DIRECTION - direction_complete_count,
                    'score': None,
                    'environment': environments.get(direction),
                    'by_domain': by_domain,
                }
        else:
            directions[direction] = {
                'status': 'incomplete',
                'requested_examples': SAMPLES_PER_DIRECTION,
                'complete_examples': direction_complete_count,
                'incomplete_examples': SAMPLES_PER_DIRECTION - direction_complete_count,
                'score': None,
                'environment': environments.get(direction),
                'by_domain': by_domain,
            }
        all_complete = all_complete and directions[direction]['status'] == 'complete'

    report = {
        'schema_version': 2,
        'kind': AGGREGATE_KIND,
        'captured_at_utc': datetime.now(timezone.utc).isoformat(),
        'status': 'complete' if all_complete else 'incomplete',
        'provenance': _canonical_provenance(),
        'source_revision': source_revision,
        'aggregation': 'Pooled per-order chrF++ sufficient statistics from complete original samples.',
        'directions': directions,
        'runner_errors': runner_errors,
        'quality_claim': None,
        'device_performance_claim': None,
        'human_quality_claim': None,
    }
    return report, all_complete


def _write_report(path, report):
    path = Path(path)
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(json.dumps(report, ensure_ascii=True, sort_keys=True, indent=2) + '\n',
                    encoding='utf-8')


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    subparsers = parser.add_subparsers(dest='command', required=True)
    acquire = subparsers.add_parser('acquire')
    acquire.add_argument('--data-dir', required=True, type=Path)
    acquire.add_argument('--timeout-seconds', required=True, type=float)
    run = subparsers.add_parser('run')
    run.add_argument('--runner', required=True, type=Path)
    run.add_argument('--model', required=True, type=Path)
    run.add_argument('--prepared', required=True, type=Path)
    run.add_argument('--output', required=True, type=Path)
    run.add_argument('--timeout-seconds', required=True, type=float)
    run.add_argument('--terms-accepted-sha256', required=True)
    run.add_argument('--direction', required=True, choices=DIRECTIONS)
    run.add_argument('--domain', required=True, choices=SAMPLE_DOMAINS)
    run.add_argument('--sample-start', type=int, default=0)
    run.add_argument('--sample-count', type=int, default=DEFAULT_SAMPLE_RANGE_COUNT)
    aggregate = subparsers.add_parser('aggregate')
    aggregate.add_argument('--reports-dir', required=True, type=Path)
    aggregate.add_argument('--output', required=True, type=Path)
    aggregate.add_argument('--source-revision')
    args = parser.parse_args()
    try:
        if args.command == 'acquire':
            acquire_dataset(args.data_dir, args.timeout_seconds)
            return 0
        if args.command == 'run':
            os.environ['KOTOHA_PLAMO_TERMS_ACCEPTED_SHA256'] = args.terms_accepted_sha256
            report, complete = _measure(
                args.prepared, args.runner, args.model, args.timeout_seconds,
                args.direction, args.domain, args.sample_start, args.sample_count)
            _write_report(args.output, report)
            complete_examples = sum(
                row['status'] == 'complete' for row in report['samples'])
            print(json.dumps({
                'status': report['status'],
                'direction': report['direction'],
                'domain': report['domain'],
                'complete_examples': complete_examples,
                'incomplete_examples': len(report['samples']) - complete_examples,
                'elapsed_seconds': report['elapsed_seconds'],
                'complete_examples_per_hour': round(
                    3600 * complete_examples /
                    max(report['elapsed_seconds'], 0.001), 2),
                'metric_signature': report['provenance']['metric_signature'],
            }, sort_keys=True), flush=True)
            return 0 if complete else 1
        if args.command == 'aggregate':
            report, complete = _aggregate_reports(
                args.reports_dir, args.source_revision)
            _write_report(args.output, report)
            print(json.dumps({
                'status': report['status'],
                'directions': {
                    lp: {'complete': value['complete_examples'],
                         'incomplete': value['incomplete_examples']}
                    for lp, value in report['directions'].items()
                },
            }, sort_keys=True), flush=True)
            return 0 if complete else 1
    except (OSError, RuntimeError, ValueError, KeyError, TypeError,
            ImportError, AttributeError) as error:
        report = {
            'schema_version': 2,
            'kind': (SHARD_KIND if args.command == 'run' else
                     AGGREGATE_KIND if args.command == 'aggregate' else
                     'quality_tool'),
            'captured_at_utc': datetime.now(timezone.utc).isoformat(),
            'status': 'failed',
            'failure_kind': type(error).__name__,
            'quality_claim': None,
            'device_performance_claim': None,
            'human_quality_claim': None,
        }
        if args.command == 'run':
            report['direction'] = args.direction
            report['domain'] = args.domain
            report['sample_range'] = {
                'start': args.sample_start,
                'count': args.sample_count,
            }
        if args.command in ('run', 'aggregate'):
            _write_report(args.output, report)
        print(f'PLaMo quality {args.command} failed: {type(error).__name__}',
              file=sys.stderr, flush=True)
        return 2


if __name__ == '__main__':
    raise SystemExit(main())
