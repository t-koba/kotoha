#!/usr/bin/env python3
"""Opt-in, developer-only PLaMo/WMT24++ quality baseline tooling.

Dataset acquisition is pinned by wmt24pp_fixtures.json. Inference is performed
by plamo-quality-runner against the exact Kotoha native C API and is expected to
run without network access. The report contains aggregate metrics and identifiers,
not input text or generated translations.
"""
import argparse
from datetime import datetime, timezone
import hashlib
import json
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
DATASET_MAX_BYTES = 4 * 1024 * 1024
REQUEST_LIMIT_BYTES = 900_000
RUNNER_OUTPUT_MAX_BYTES = 32 * 1024 * 1024
STOP_STRINGS = ('<|plamo:tag|>', '<|plamo:bos|>')
SAMPLE_DOMAINS = ('literary', 'news', 'social', 'speech')
SAMPLES_PER_DOMAIN = 25
SAMPLES_PER_DIRECTION = len(SAMPLE_DOMAINS) * SAMPLES_PER_DOMAIN
SELECTED_IDS_DIGEST = (
    'e8b85d24ec89e691901d44fca8dc764c45e9a4528080a9b4050dd93bdb2f6b44'
)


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
            manifest.get('revision') != 'fd7405c06494bc66a57b25f55d217a72f96e60dc'):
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
                not re.fullmatch(r'[0-9a-f]{64}', digest) or
                target != {'en-ja_JP': 'ja', 'en-gu_IN': 'gu',
                           'en-kn_IN': 'kn', 'en-ml_IN': 'ml'}[lp]):
            raise RuntimeError('invalid WMT24++ fixture pin')
        result[lp] = item
    if set(result) != expected:
        raise RuntimeError('incomplete WMT24++ fixture list')
    return manifest, result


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
        candidate = current + [segment]
        encoded = json.dumps(
            {'segments': candidate}, ensure_ascii=False,
            separators=(',', ':')).encode('utf-8')
        if len(encoded) <= REQUEST_LIMIT_BYTES:
            current = candidate
            continue
        if not current:
            raise RuntimeError('one prepared chunk exceeds the runtime request budget')
        yield current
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


def _parse_output(text):
    result = text
    for stop in STOP_STRINGS:
        if result.endswith(stop):
            result = result[:-len(stop)]
    return result.strip()


def _score(metric, records):
    usable = [row for row in records if row['complete']]
    if not usable:
        return None
    return round(metric.corpus_score(
        [row['hypothesis'] for row in usable],
        [[row['reference'] for row in usable]],
    ).score, 6)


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


def _measure(prepared, executable, model, timeout_seconds):
    start = time.monotonic()
    expected = _read_json(prepared)
    if (expected.get('schema_version') != 1 or
            expected.get('dataset', {}).get('revision') !=
            'fd7405c06494bc66a57b25f55d217a72f96e60dc' or
            expected.get('dataset', {}).get('selected_id_digest') !=
            SELECTED_IDS_DIGEST):
        raise RuntimeError('prepared benchmark inputs are not the pinned WMT24++ sample')
    if os.environ.get('KOTOHA_PLAMO_TERMS_ACCEPTED_SHA256') != (
            '0a91796807d0f1641a0543f2ace9a973190d3acd71a6336251988af410d6c2f7'):
        raise RuntimeError('the exact pinned PLaMo English license digest was not accepted')
    dataset_manifest_bytes = DATASET_MANIFEST.read_bytes()
    if expected['dataset'].get('manifest_sha256') != hashlib.sha256(
            dataset_manifest_bytes).hexdigest():
        raise RuntimeError('prepared benchmark input manifest digest mismatch')
    _, dataset_pins = _dataset_pins()
    prepared_files = expected['dataset'].get('files', {})
    if set(prepared_files) != set(dataset_pins):
        raise RuntimeError('prepared benchmark directions do not match the manifest')
    for lp, pin in dataset_pins.items():
        row = prepared_files[lp]
        if (row.get('sha256') != pin['sha256'] or row.get('rows') != 998 or
                row.get('target_language') != pin['target_language']):
            raise RuntimeError('prepared benchmark file metadata does not match its pin')
    _validate_sample_selection(expected.get('samples'), dataset_pins)
    model_manifest = _read_json(MODEL_MANIFEST)
    pins = {item['name']: item for item in model_manifest['files']}
    model_pin = pins['plamo-3-translate-0.8b-Q4_K_M.gguf']
    if (expected.get('model', {}).get('sha256') != model_pin['sha256'] or
            expected.get('model', {}).get('revision') != model_manifest['revision'] or
            expected.get('runtime', {}).get('revision') !=
            '22d68b8ac3be9f81121b52268de6a8d094dacc07' or
            expected.get('runtime', {}).get('compute_threads') != 1 or
            expected.get('runtime', {}).get('sampler') != 'greedy' or
            expected.get('runtime', {}).get('max_output_tokens') != 128 or
            expected.get('runtime', {}).get('memory_budget_bytes') != 0 or
            expected.get('runtime', {}).get('control_message_budget_bytes') != 1048576 or
            expected.get('runtime', {}).get('event_queue_budget_bytes') != 1048576 or
            expected.get('runtime', {}).get('chunk_code_units') != 300):
        raise RuntimeError('prepared model/runtime settings do not match the pinned route')
    fixture_dir = Path(model).parent
    for name in ('LICENSE/en', 'LICENSE/ja', model_pin['name']):
        pin = pins[name]
        smoke.verify_file(fixture_dir / pin['sha256'], pin,
                          gguf=name == model_pin['name'])

    from sacrebleu.metrics import CHRF
    import sacrebleu

    metric = CHRF(
        char_order=6,
        word_order=2,
        beta=2,
        lowercase=False,
        whitespace=False,
        eps_smoothing=False,
    )
    directions = {}
    canary_results = {}
    runner_errors = []
    total_chunks = 0
    completed_chunks = 0
    deadline = time.monotonic() + timeout_seconds
    for lp, samples in expected['samples'].items():
        target_language = dataset_pins[lp]['target_language']
        chunks = []
        chunk_owner = {}
        for sample in samples:
            if len(sample['chunks']) == 0:
                raise RuntimeError('selected WMT segment has no chunks')
            for chunk in sample['chunks']:
                snapshot = chunk['input_snapshot']
                if snapshot in chunk_owner:
                    raise RuntimeError('prepared input snapshot is not unique')
                native = {
                    'input_snapshot': snapshot,
                    'source_text': chunk['source_text'],
                    'source_language': 'en',
                    'target_language': target_language,
                    'prompt': chunk['prompt'],
                }
                chunk_owner[snapshot] = {
                    'sample': sample,
                    'index': chunk['index'],
                    'separator_after': chunk['separator_after'],
                    'text': None,
                }
                chunks.append(native)
        canary = expected['canaries'][lp]
        if len(canary['chunks']) != 1:
            raise RuntimeError('pinned WMT canary unexpectedly split')
        canary_chunk = canary['chunks'][0]
        canary_snapshot = canary_chunk['input_snapshot']
        if canary_snapshot in chunk_owner:
            raise RuntimeError('canary input snapshot collides with scored input')
        chunk_owner[canary_snapshot] = {
            'sample': canary,
            'index': 0,
            'separator_after': canary_chunk['separator_after'],
            'text': None,
            'canary': True,
        }
        chunks.append({
            'input_snapshot': canary_snapshot,
            'source_text': canary_chunk['source_text'],
            'source_language': 'en',
            'target_language': target_language,
            'prompt': canary_chunk['prompt'],
        })

        for batch_index, batch in enumerate(_chunk_request(chunks)):
            remaining = deadline - time.monotonic()
            if remaining <= 0:
                runner_errors.append({'direction': lp, 'batch': batch_index,
                                      'error': 'overall_timeout'})
                break
            outputs, terminal, valid, error = _runner_outputs(
                executable, model, batch, remaining)
            for snapshot, text in outputs.items():
                owner = chunk_owner.get(snapshot)
                if owner is None:
                    runner_errors.append({'direction': lp, 'batch': batch_index,
                                          'error': 'unknown_input_snapshot'})
                    continue
                owner['text'] = _parse_output(text)
                completed_chunks += 1
            if not valid:
                runner_errors.append({'direction': lp, 'batch': batch_index,
                                      'error': error})
            elif terminal and terminal['outcome'] != 'succeeded':
                runner_errors.append({
                    'direction': lp,
                    'batch': batch_index,
                    'error': 'native_terminal_failure',
                    'reason_code': terminal['reason_code'],
                })
            if not valid or (terminal and terminal['outcome'] != 'succeeded'):
                # The process emits every committed segment before the terminal
                # event, including when one segment exceeded the token ceiling.
                continue
        total_chunks += len(chunks)
        records = []
        incomplete_ids = []
        failed_chunks = 0
        domain_rows = {domain: [] for domain in
                       ('literary', 'news', 'social', 'speech')}
        for sample in samples:
            piece_answers = []
            missing = 0
            for chunk in sample['chunks']:
                owner = chunk_owner[chunk['input_snapshot']]
                answer = owner['text']
                if not answer:
                    missing += 1
                    continue
                piece_answers.append((chunk['index'], answer,
                                      chunk['separator_after']))
            failed_chunks += missing
            complete = missing == 0 and len(piece_answers) == len(sample['chunks'])
            if complete:
                piece_answers.sort(key=lambda item: item[0])
                hypothesis = ''.join(answer + separator
                                     for _, answer, separator in piece_answers)
            else:
                hypothesis = ''
                incomplete_ids.append(sample['segment_id'])
            row = {
                'domain': sample['domain'],
                'segment_id': sample['segment_id'],
                'reference': sample['reference'],
                'hypothesis': hypothesis,
                'complete': complete,
                'missing_chunks': missing,
            }
            records.append(row)
            domain_rows[sample['domain']].append(row)
        direction_report = {
            'requested_examples': len(samples),
            'complete_examples': sum(row['complete'] for row in records),
            'incomplete_examples': len(incomplete_ids),
            'incomplete_segment_ids': incomplete_ids,
            'missing_chunks': failed_chunks,
            'chrF++_complete_examples_only': _score(metric, records),
            'by_domain': {
                domain: {
                    'requested_examples': len(rows),
                    'complete_examples': sum(row['complete'] for row in rows),
                    'incomplete_examples': sum(not row['complete'] for row in rows),
                    'missing_chunks': sum(row['missing_chunks'] for row in rows),
                    'chrF++_complete_examples_only': _score(metric, rows),
                }
                for domain, rows in domain_rows.items()
            },
        }
        directions[lp] = direction_report

        canary_text = chunk_owner[canary_snapshot]['text']
        canary_results[lp] = {
            'nonempty': bool(canary_text),
            'exact_reference_match': bool(
                canary_text and canary_text == canary['reference'].strip()),
            'output_sha256': (hashlib.sha256(canary_text.encode('utf-8')).hexdigest()
                              if canary_text else None),
        }

    metric_signature = metric.get_signature().format()
    all_complete = (
        len(directions) == 4 and
        all(item['incomplete_examples'] == 0 for item in directions.values()) and
        all(item['nonempty'] for item in canary_results.values()) and
        not runner_errors
    )
    report = {
        'schema_version': 1,
        'captured_at_utc': datetime.now(timezone.utc).isoformat(),
        'status': 'complete' if all_complete else 'incomplete',
        'model': expected['model'],
        'dataset': expected['dataset'],
        'runtime': expected['runtime'],
        'runtime_scope': {
            'inference_path': 'Kotoha native C API through a developer-only host harness',
            'excluded': 'Android UI, package import/consent flow, and target-device performance',
            'input_snapshot': 'Deterministic benchmark correlation only; not document-state provenance.',
            'outputs': 'Raw translations are retained only in process memory and are not written to the report.',
        },
        'environment': {
            'platform': platform.platform(),
            'machine': platform.machine(),
            'python': platform.python_version(),
            'sacrebleu': sacrebleu.__version__,
            'metric_signature': metric_signature,
            'runner_sha256': _file_digest(executable)[1],
            'source_revision': os.environ.get('GITHUB_SHA'),
        },
        'license_terms': {
            'english_sha256': '0a91796807d0f1641a0543f2ace9a973190d3acd71a6336251988af410d6c2f7',
            'japanese_sha256': '835e967f5a744c4a337e474f9f23a4cb879a6ac442fcc3e3a557df07d561c68a',
            'accepted_english_sha256': os.environ['KOTOHA_PLAMO_TERMS_ACCEPTED_SHA256'],
        },
        'metric': {
            'name': 'chrF++',
            'char_order': 6,
            'word_order': 2,
            'beta': 2,
            'lowercase': False,
            'whitespace': False,
            'eps_smoothing': False,
            'signature': metric_signature,
            'note': 'Scores below include only complete samples; any incomplete output makes the benchmark status incomplete.',
        },
        'directions': directions,
        'canary_sentinels': canary_results,
        'runner_errors': runner_errors,
        'chunks_requested': total_chunks,
        'chunks_completed': completed_chunks,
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
    args = parser.parse_args()
    try:
        if args.command == 'acquire':
            acquire_dataset(args.data_dir, args.timeout_seconds)
            return 0
        if args.command == 'run':
            os.environ['KOTOHA_PLAMO_TERMS_ACCEPTED_SHA256'] = args.terms_accepted_sha256
        report, complete = _measure(
            args.prepared, args.runner, args.model, args.timeout_seconds)
        _write_report(args.output, report)
        print(json.dumps({
            'status': report['status'],
            'directions': {
                lp: {'complete': value['complete_examples'],
                     'incomplete': value['incomplete_examples']}
                for lp, value in report['directions'].items()
            },
            'metric_signature': report['metric']['signature'],
        }, sort_keys=True), flush=True)
        return 0 if complete else 1
    except (OSError, RuntimeError, ValueError, KeyError, TypeError,
            ImportError, AttributeError) as error:
        report = {
            'schema_version': 1,
            'captured_at_utc': datetime.now(timezone.utc).isoformat(),
            'status': 'failed',
            'failure_kind': type(error).__name__,
            'quality_claim': None,
            'device_performance_claim': None,
            'human_quality_claim': None,
        }
        if args.command == 'run':
            _write_report(args.output, report)
        print(f'PLaMo quality {args.command} failed: {type(error).__name__}',
              file=sys.stderr, flush=True)
        return 2


if __name__ == '__main__':
    raise SystemExit(main())
