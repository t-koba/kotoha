"""Contract tests for the opt-in PLaMo quality harness (no model inference)."""
import hashlib
import io
import json
import os
from pathlib import Path
import shutil
import tempfile
import time
import unittest
from types import SimpleNamespace
from unittest import mock

import mtme_compare
import plamo_quality

try:
    import sacrebleu
except ImportError:
    sacrebleu = None

HAS_PINNED_SACREBLEU = (
    sacrebleu is not None and
    getattr(sacrebleu, '__version__', None) == plamo_quality.SACREBLEU_VERSION
)


class _FakeSignature:
    def format(self):
        return plamo_quality.METRIC_SIGNATURE


class _FakeMetric:
    def get_signature(self):
        return _FakeSignature()

    def _extract_reference_info(self, refs):
        return {'refs': refs}

    def _compute_segment_statistics(self, hypothesis, ref_info):
        return [1, 1, 1] * 8

    def _compute_score_from_stats(self, stats):
        return SimpleNamespace(score=float(sum(stats)) / 24.0)


def _complete_stats(value=1):
    return [value, value, value] * 8


def _sample_rows(domain, complete=True, start=0, count=25, segment_ids=None):
    ids = list(range(start, start + count)) if segment_ids is None else list(segment_ids)
    rows = []
    for index, segment_id in enumerate(ids, start):
        row = {
            'domain': domain,
            'segment_id': segment_id,
            'selection_index': index,
            'status': 'complete' if complete else 'incomplete',
            'reason_codes': [] if complete else ['missing_chunk_output'],
        }
        if complete:
            row['sufficient_statistics'] = _complete_stats()
        rows.append(row)
    return rows


def _shard_report(direction, domain, rows, provenance=None):
    rows = json.loads(json.dumps(rows))
    indices = [row['selection_index'] for row in rows]
    provenance = dict(provenance or plamo_quality._canonical_provenance())
    provenance.update({
        'platform': 'Linux-test',
        'system': 'Linux',
        'libc': 'glibc 2.39',
        'machine': 'x86_64',
        'python': '3.12.0',
        'sacrebleu': plamo_quality.SACREBLEU_VERSION,
        'metric_signature': plamo_quality.METRIC_SIGNATURE,
        'runner_sha256': '2' * 64,
        'source_revision': '1' * 40,
    })
    canary = {
        'nonempty': True,
        'exact_reference_match': False,
        'output_sha256': 'a' * 64,
    }
    complete = all(row['status'] == 'complete' for row in rows)
    return {
        'schema_version': plamo_quality.REPORT_SCHEMA_VERSION,
        'kind': plamo_quality.SHARD_KIND,
        'direction': direction,
        'domain': domain,
        'sample_range': {'start': min(indices), 'count': len(indices)},
        'status': 'complete' if complete else 'incomplete',
        'provenance': provenance,
        'samples': rows,
        'canary_sentinel': canary,
        'runner_errors': [],
    }


def _write_reports(directory, reports):
    for index, report in enumerate(reports):
        (Path(directory) / f'report-{index}.json').write_text(
            json.dumps(report), encoding='utf-8')


class PlamoQualityTests(unittest.TestCase):
    @mock.patch.object(mtme_compare, 'REPLICATES', 100)
    def test_paired_screen_matches_identical_rows_but_not_a_stronger_competitor(self):
        candidate = [_complete_stats(i + 1) for i in range(100)]
        systems = {'same': candidate, 'weaker': [_complete_stats()] * 100}
        result = mtme_compare.paired(_FakeMetric(), candidate, systems)
        self.assertEqual(result['lower_95'], 0)
        self.assertTrue(result['noninferiority_pass'])
        systems['stronger'] = [_complete_stats(101)] * 100
        result = mtme_compare.paired(_FakeMetric(), candidate, systems)
        self.assertEqual(result['best_released'], 'stronger')
        self.assertFalse(result['noninferiority_pass'])

    def test_dataset_manifest_is_exact_and_pinned(self):
        manifest, files = plamo_quality._dataset_pins()
        self.assertEqual(manifest['revision'], 'fd7405c06494bc66a57b25f55d217a72f96e60dc')
        self.assertEqual(set(files), {
            'en-ja_JP', 'en-gu_IN', 'en-kn_IN', 'en-ml_IN',
        })
        self.assertEqual(files['en-ja_JP']['target_language'], 'ja')

    def test_request_batches_stay_within_runtime_budget(self):
        segments = [
            {'input_snapshot': str(index), 'prompt': 'x' * 80}
            for index in range(9)
        ]
        with mock.patch.object(plamo_quality, 'REQUEST_LIMIT_BYTES', 260):
            batches = list(plamo_quality._chunk_request(segments))
        self.assertGreater(len(batches), 1)
        self.assertEqual([item for batch in batches for item in batch], segments)
        for batch in batches:
            size = len(json.dumps(
                {'segments': batch}, ensure_ascii=False,
                separators=(',', ':')).encode('utf-8'))
            self.assertLessEqual(size, 260)

    @mock.patch('plamo_quality.subprocess.run')
    def test_runner_output_is_correlated_without_logging_text(self, run):
        output = '\n'.join((
            json.dumps({'kind': 'segment', 'input_snapshot': 'a' * 64,
                        'text': 'translation'}),
            json.dumps({'kind': 'terminal', 'outcome': 'succeeded'}),
        )).encode('utf-8')
        run.return_value = SimpleNamespace(returncode=0, stdout=output)
        results, terminal, valid, error = plamo_quality._runner_outputs(
            'runner', 'model', [{'input_snapshot': 'a' * 64}], 30)
        self.assertEqual(results, {'a' * 64: 'translation'})
        self.assertEqual(terminal['outcome'], 'succeeded')
        self.assertTrue(valid)
        self.assertIsNone(error)

    def test_invalid_output_retries_only_missing_chunks_with_product_separators(self):
        root = {
            'input_snapshot': '1' * 64,
            'source_text': 'abcd',
            'source_language': 'en',
            'target_language': 'gu',
            'prompt': 'root prompt',
        }
        children = [
            {
                'input_snapshot': '2' * 64,
                'source_text': 'ab',
                'source_language': 'en',
                'target_language': 'gu',
                'prompt': 'left prompt',
                'separator_after': ' ',
            },
            {
                'input_snapshot': '3' * 64,
                'source_text': 'cd',
                'source_language': 'en',
                'target_language': 'gu',
                'prompt': 'right prompt',
                'separator_after': '!',
            },
        ]

        sibling = dict(root, input_snapshot='4' * 64)

        def fake_runner(executable, model, batch, timeout):
            if batch == [root, sibling]:
                return ({sibling['input_snapshot']: 'intact'}, {
                    'outcome': 'failed',
                    'reason_code': 'native_output_failed',
                }, True, None)
            return ({
                children[0]['input_snapshot']: 'left',
                children[1]['input_snapshot']: right,
            }, {'outcome': 'succeeded', 'reason_code': None}, True, None)

        for right, expected in [('right', 'left right'), ('  <|plamo:tag|>', '')]:
            with mock.patch.object(
                    plamo_quality, '_runner_outputs', side_effect=fake_runner), \
                    mock.patch.object(
                        plamo_quality, '_split_retry_segments',
                        return_value={root['input_snapshot']: children}) as split:
                answers, failures, errors, retry_splits = (
                    plamo_quality._run_chunks_with_retries(
                        'runner', 'model', [root, sibling],
                        {root['input_snapshot']: '!', sibling['input_snapshot']: ''},
                        time.monotonic() + 30))

            self.assertEqual(answers, {root['input_snapshot']: expected,
                                       sibling['input_snapshot']: 'intact'})
            self.assertEqual(failures, {})
            self.assertEqual(errors, [])
            self.assertEqual(retry_splits, 1)
            split.assert_called_once()
            self.assertEqual(
                split.call_args.args[0][0]['separator_after'], '!')

    def test_failed_terminal_discards_outputs_from_unfinished_batch(self):
        segment = {
            'input_snapshot': '4' * 64,
            'source_text': 'short',
            'source_language': 'en',
            'target_language': 'ja',
            'prompt': 'prompt',
        }
        with mock.patch.object(
                plamo_quality, '_runner_outputs',
                return_value=({segment['input_snapshot']: 'not committed'}, {
                    'outcome': 'failed',
                    'reason_code': 'runtime_error',
                }, True, None)):
            answers, failures, errors, retry_splits = (
                plamo_quality._run_chunks_with_retries(
                    'runner', 'model', [segment],
                    {segment['input_snapshot']: ''},
                    time.monotonic() + 30))

        self.assertEqual(answers, {})
        self.assertEqual(
            failures, {segment['input_snapshot']: {'runtime_error'}})
        self.assertEqual(errors[0]['error'], 'native_terminal_failure')
        self.assertEqual(errors[0]['reason_code'], 'runtime_error')
        self.assertEqual(retry_splits, 0)

    def test_retry_helper_exit_diagnostic_is_text_free(self):
        segment = {
            'input_snapshot': 'a' * 64,
            'source_text': 'a' * 300,
            'separator_after': '\n\n',
            'source_language': 'en',
            'target_language': 'kn',
        }
        with mock.patch.object(
                plamo_quality.subprocess, 'run',
                return_value=SimpleNamespace(returncode=17, stdout=b'')):
            with self.assertRaises(plamo_quality.RetrySplitError) as raised:
                plamo_quality._split_retry_segments([segment])
        self.assertEqual(raised.exception.reason_code, 'retry_helper_exit')
        self.assertEqual(raised.exception.exit_code, 17)
        self.assertNotIn('source_text', str(raised.exception))

    def test_retry_split_failure_preserves_safe_helper_diagnostic(self):
        segment = {
            'input_snapshot': '5' * 64,
            'source_text': 'source',
            'source_language': 'en',
            'target_language': 'kn',
            'prompt': 'prompt',
        }
        with mock.patch.object(
                plamo_quality, '_runner_outputs',
                return_value=({}, {
                    'outcome': 'failed',
                    'reason_code': 'output_truncated',
                }, True, None)), mock.patch.object(
                    plamo_quality, '_split_retry_segments',
                    side_effect=plamo_quality.RetrySplitError(
                        'retry_helper_exit', exit_code=17)):
            answers, failures, errors, retry_splits = (
                plamo_quality._run_chunks_with_retries(
                    'runner', 'model', [segment],
                    {segment['input_snapshot']: ''},
                    time.monotonic() + 30))
        self.assertEqual(answers, {})
        self.assertEqual(
            failures, {segment['input_snapshot']: {'retry_split_failed'}})
        self.assertEqual(errors, [{
            'batch': 0,
            'error': 'retry_split_failed',
            'reason_code': 'retry_helper_exit',
            'helper_exit_code': 17,
        }])
        self.assertEqual(retry_splits, 0)
        self.assertNotIn('source_text', json.dumps(errors))

    def test_generation_budget_is_explicit_per_job_policy(self):
        self.assertEqual(
            plamo_quality.RUNTIME_CONFIG['generation_budget'],
            {
                'max_prompt_tokens': 2048,
                'minimum_output_tokens': 128,
                'output_tokens_per_prompt_token': 8,
            },
        )
        self.assertNotIn('max_output_tokens', plamo_quality.RUNTIME_CONFIG)

    def test_runner_receives_the_reported_generation_budget(self):
        terminal = b'{"kind":"terminal","outcome":"succeeded",' \
            b'"reason_code":""}\n'
        with mock.patch.object(
                plamo_quality.subprocess, 'run',
                return_value=SimpleNamespace(stdout=terminal, returncode=0)) as run:
            outputs, event, valid, error = plamo_quality._runner_outputs(
                'runner', 'model', [], 1)
        request = json.loads(run.call_args.kwargs['input'])
        self.assertEqual(
            request['generation_budget'],
            plamo_quality.RUNTIME_CONFIG['generation_budget'],
        )
        self.assertEqual(outputs, {})
        self.assertEqual(event['outcome'], 'succeeded')
        self.assertTrue(valid)
        self.assertIsNone(error)

    def test_product_output_cleanup_matches_prompting_stops(self):
        self.assertEqual(
            plamo_quality._parse_output('  translated  <|plamo:tag|>'),
            'translated',
        )

    def test_quality_workflow_is_manual_and_resumes_text_free_ranges(self):
        workflow = (Path(__file__).resolve().parents[2] /
                    '.github/workflows/plamo-quality.yml').read_text(encoding='utf-8')
        self.assertIn('workflow_dispatch:', workflow)
        self.assertIn(
            'push:\n    branches: [mizu]\n    paths:\n'
            '      - .github/workflows/plamo-quality.yml',
            workflow,
        )
        for path in (
                'tools/engine_probe/plamo_quality.py',
                'tools/engine_probe/plamo_quality_prepare.dart',
                'tools/engine_probe/test_plamo_quality.py',
                'tools/engine_probe/requirements-quality.txt',
                'tools/engine_probe/smoke.py',
                'tools/engine_probe/model/**'):
            self.assertIn('      - ' + path, workflow)
        contract_job = (
            workflow.split('  quality_contract:\n', 1)[1]
            .split('\n  direction_plan:\n', 1)[0]
        )
        self.assertIn('python -m unittest test_plamo_quality -v', contract_job)
        self.assertNotIn("if: github.event_name == 'workflow_dispatch'", contract_job)
        plan_job = workflow.split('  direction_plan:\n', 1)[1].split('\n  shard:\n', 1)[0]
        shard_job = workflow.split('  shard:\n', 1)[1].split('\n  aggregate:\n', 1)[0]
        self.assertIn('needs: [direction_plan, quality_contract]', shard_job)
        self.assertIn('Verify the product retry-split bridge', shard_job)
        self.assertNotIn('Test quality report and metric contracts', shard_job)
        self.assertIn("if: github.event_name == 'workflow_dispatch'", shard_job)
        self.assertIn("github.event_name == 'workflow_call'", shard_job)
        self.assertIn('sample_start:', workflow)
        self.assertIn('sample_count:', workflow)
        self.assertIn('start + count > 25', plan_job)
        self.assertIn('${{ matrix.direction }}-${{ matrix.start }}', shard_job)
        self.assertIn(
            'default: 0a91796807d0f1641a0543f2ace9a973190d3acd71a6336251988af410d6c2f7',
            workflow,
        )
        self.assertNotIn('commercial_use_authorized', workflow)
        self.assertNotIn('commercial-use-authorized', workflow)
        self.assertIn('--terms-accepted-sha256', workflow)
        self.assertIn('--sample-start "$SAMPLE_START"', workflow)
        self.assertIn('--sample-count "$SAMPLE_COUNT"', workflow)
        self.assertIn('--context-mode "$CONTEXT_MODE"', workflow)
        aggregate_job = workflow.split('  aggregate:\n', 1)[1]
        self.assertIn('${WORKFLOW_FILE:-plamo-quality.yml}/runs?head_sha=${GITHUB_SHA}',
                      aggregate_job)
        self.assertIn('--directions "$DIRECTION_INPUT"', aggregate_job)
        self.assertIn('--pattern "plamo-quality-shards-$id-*"', aggregate_job)
        self.assertIn('retention-days: 30', workflow)
        self.assertIn('Test quality report and metric contracts', workflow)
        self.assertIn('sudo unshare -n -- env', workflow)
        self.assertIn('tools/engine_probe/plamo_quality.py aggregate', workflow)
        self.assertIn('--source-revision "$GITHUB_SHA"', workflow)
        self.assertIn('Upload text-free shard evidence', workflow)
        self.assertIn('Remove downloaded model, licenses, dataset, and temporary inputs', workflow)
        self.assertLess(
            workflow.index('Validate the pinned PLaMo license digest'),
            workflow.index('Acquire pinned WMT24++ reference files'),
        )

    def test_document_context_workflow_is_fixed_to_supported_directions(self):
        workflow = (Path(__file__).resolve().parents[2] /
                    '.github/workflows/plamo-context-quality.yml').read_text(
                        encoding='utf-8')
        self.assertIn(
            'push:\n    branches: [mizu]\n    paths:\n'
            '      - .github/workflows/plamo-context-quality.yml\n'
            '  workflow_dispatch:',
            workflow,
        )
        self.assertIn(
            "if: github.event_name == 'workflow_dispatch'",
            workflow,
        )
        self.assertIn('workflow_dispatch:', workflow)
        self.assertIn('direction: supported', workflow)
        self.assertIn('context_mode: previous', workflow)
        self.assertIn('sample_count: 25', workflow)
        self.assertIn('uses: ./.github/workflows/plamo-quality.yml', workflow)
        self.assertIn('accept_terms_sha256: ${{ inputs.accept_terms_sha256 }}', workflow)

    def test_sample_selection_accepts_complete_matching_digest(self):
        pairs = [
            (domain, segment_id)
            for domain in reversed(plamo_quality.SAMPLE_DOMAINS)
            for segment_id in reversed(range(plamo_quality.SAMPLES_PER_DOMAIN))
        ]
        canonical = '\n'.join(
            f'{domain}\t{segment_id}' for domain, segment_id in sorted(pairs)
        )
        digest = hashlib.sha256(canonical.encode('utf-8')).hexdigest()
        _, dataset_pins = plamo_quality._dataset_pins()
        samples = {
            lp: [
                {'domain': domain, 'segment_id': segment_id}
                for domain, segment_id in pairs
            ]
            for lp in dataset_pins
        }
        with mock.patch.object(plamo_quality, 'SELECTED_IDS_DIGEST', digest):
            plamo_quality._validate_sample_selection(samples, dataset_pins)

    def test_measure_rejects_incomplete_pinned_sample_payload_before_inference(self):
        manifest, pins = plamo_quality._dataset_pins()
        manifest_bytes = plamo_quality.DATASET_MANIFEST.read_bytes()
        prepared = {
            'schema_version': plamo_quality.PREPARED_SCHEMA_VERSION,
            'dataset': {
                'repository': manifest['repository'],
                'revision': manifest['revision'],
                'selection_rule': plamo_quality.SELECTION_RULE,
                'manifest_sha256': hashlib.sha256(manifest_bytes).hexdigest(),
                'selected_id_digest': plamo_quality.SELECTED_IDS_DIGEST,
                'files': {
                    lp: {
                        'sha256': pin['sha256'],
                        'rows': 998,
                        'target_language': pin['target_language'],
                    }
                    for lp, pin in pins.items()
                },
            },
            'samples': {lp: [] for lp in pins},
        }
        with tempfile.TemporaryDirectory() as temporary:
            path = Path(temporary) / 'prepared.json'
            path.write_text(json.dumps(prepared), encoding='utf-8')
            with mock.patch.dict(os.environ, {
                'KOTOHA_PLAMO_TERMS_ACCEPTED_SHA256':
                    '0a91796807d0f1641a0543f2ace9a973190d3acd71a6336251988af410d6c2f7',
            }):
                with self.assertRaisesRegex(
                    RuntimeError, 'prepared benchmark sample selection is incomplete'
                ):
                    plamo_quality._measure(
                        path, Path('missing-runner'), Path('missing-model'), 1,
                        'en-ja_JP', 'literary')

    def test_measure_rejects_previous_prepared_schema(self):
        with tempfile.TemporaryDirectory() as temporary:
            path = Path(temporary) / 'prepared.json'
            path.write_text(json.dumps({'schema_version': 1}), encoding='utf-8')
            with mock.patch.dict(os.environ, {
                'KOTOHA_PLAMO_TERMS_ACCEPTED_SHA256':
                    plamo_quality.ACCEPTED_TERMS_SHA256,
            }):
                with self.assertRaisesRegex(
                        RuntimeError, 'prepared benchmark inputs are not the pinned'):
                    plamo_quality._measure(
                        path, Path('missing-runner'), Path('missing-model'), 1,
                        'en-ja_JP', 'literary')

    def test_inference_refuses_without_exact_license_digest(self):
        prepared = {
            'schema_version': 1,
            'dataset': {
                'revision': 'fd7405c06494bc66a57b25f55d217a72f96e60dc',
                'selected_id_digest':
                    'e8b85d24ec89e691901d44fca8dc764c45e9a4528080a9b4050dd93bdb2f6b44',
            },
        }
        with tempfile.TemporaryDirectory() as temporary:
            path = Path(temporary) / 'prepared.json'
            path.write_text(json.dumps(prepared), encoding='utf-8')
            with mock.patch.dict(os.environ, {}, clear=True):
                with self.assertRaisesRegex(
                    RuntimeError, 'exact pinned PLaMo English license digest'
                ):
                    plamo_quality._measure(
                        path, Path('missing-runner'), Path('missing-model'), 1,
                        'en-ja_JP', 'literary')

    def test_measure_preserves_timeout_prefix_without_completing_missing_sample(
            self):
        manifest, pins = plamo_quality._dataset_pins()
        model_manifest, model_pins, model_pin = plamo_quality._model_pins()
        pairs = [
            (domain, segment_id)
            for domain in plamo_quality.SAMPLE_DOMAINS
            for segment_id in range(plamo_quality.SAMPLES_PER_DOMAIN)
        ]
        canonical = '\n'.join(
            f'{domain}\t{segment_id}' for domain, segment_id in sorted(pairs)
        )
        digest = hashlib.sha256(canonical.encode('utf-8')).hexdigest()
        direction = 'en-gu_IN'
        domain = 'news'
        missing_snapshot = hashlib.sha256(
            f'{direction}\t{domain}\t0\t0'.encode('utf-8')).hexdigest()
        canary_snapshots = {}
        samples = {}
        for lp in pins:
            rows = []
            for sample_domain, segment_id in pairs:
                row = {'domain': sample_domain, 'segment_id': segment_id}
                if lp == direction and sample_domain == domain:
                    snapshot = hashlib.sha256(
                        f'{lp}\t{sample_domain}\t{segment_id}\t0'
                        .encode('utf-8')).hexdigest()
                    row.update({
                        'source': 'secret-source',
                        'reference': f'secret-reference-{segment_id}',
                        'chunks': [{
                            'index': 0,
                            'source_text': 'secret-source',
                            'separator_after': '',
                            'prompt': 'secret-prompt',
                            'input_snapshot': snapshot,
                        }],
                    })
                rows.append(row)
            samples[lp] = rows
        canaries = {}
        for lp in pins:
            snapshot = hashlib.sha256(
                f'canary\t{lp}'.encode('utf-8')).hexdigest()
            canary_snapshots[lp] = snapshot
            canaries[lp] = {
                'domain': 'canary',
                'segment_id': 0,
                'reference': 'secret-canary-reference',
                'chunks': [{
                    'index': 0,
                    'source_text': 'secret-source',
                    'separator_after': '',
                    'prompt': 'secret-prompt',
                    'input_snapshot': snapshot,
                }],
            }
        prepared = {
            'schema_version': plamo_quality.PREPARED_SCHEMA_VERSION,
            'dataset': {
                'repository': manifest['repository'],
                'revision': manifest['revision'],
                'selection_rule': plamo_quality.SELECTION_RULE,
                'manifest_sha256': hashlib.sha256(
                    plamo_quality.DATASET_MANIFEST.read_bytes()).hexdigest(),
                'selected_id_digest': digest,
                'files': {
                    lp: {
                        'sha256': pin['sha256'],
                        'rows': 998,
                        'target_language': pin['target_language'],
                    }
                    for lp, pin in pins.items()
                },
            },
            'model': {
                'repository': plamo_quality.MODEL_REPOSITORY,
                'revision': model_manifest['revision'],
                'sha256': model_pin['sha256'],
            },
            'runtime': plamo_quality.RUNTIME_CONFIG,
            'canaries': canaries,
            'samples': samples,
        }

        def fake_run(command, **kwargs):
            request = json.loads(kwargs['input'])
            records = []
            includes_missing = False
            for segment in request['segments']:
                snapshot = segment['input_snapshot']
                if snapshot == missing_snapshot:
                    includes_missing = True
                    continue
                text = ('secret-canary-reference'
                        if snapshot == canary_snapshots[direction]
                        else 'secret-translation<|plamo:tag|>')
                records.append({
                    'kind': 'segment',
                    'input_snapshot': snapshot,
                    'text': text,
                })
            if includes_missing:
                partial = ''.join(
                    json.dumps(record) + '\n' for record in records
                ).encode('utf-8')
                raise plamo_quality.subprocess.TimeoutExpired(
                    command, kwargs['timeout'], output=partial)
            records.append({
                'kind': 'terminal',
                'outcome': 'succeeded',
                'reason_code': None,
            })
            return SimpleNamespace(
                returncode=0,
                stdout=''.join(
                    json.dumps(record) + '\n' for record in records
                ).encode('utf-8'),
            )

        with tempfile.TemporaryDirectory() as temporary:
            directory = Path(temporary)
            prepared_path = directory / 'prepared.json'
            prepared_path.write_text(json.dumps(prepared), encoding='utf-8')
            runner = directory / 'runner'
            runner.write_bytes(b'runner')
            model = directory / 'model' / model_pin['sha256']
            with mock.patch.object(
                    plamo_quality, 'SELECTED_IDS_DIGEST', digest), \
                    mock.patch.object(
                        plamo_quality, '_metric', return_value=_FakeMetric()), \
                    mock.patch.object(plamo_quality.smoke, 'verify_file'), \
                    mock.patch.object(
                        plamo_quality.subprocess, 'run',
                        side_effect=fake_run), \
                    mock.patch.object(plamo_quality, 'platform') as host, \
                    mock.patch.dict(os.environ, {
                        'KOTOHA_PLAMO_TERMS_ACCEPTED_SHA256':
                            plamo_quality.ACCEPTED_TERMS_SHA256,
                        'GITHUB_SHA': '1' * 40,
                        'GITHUB_RUN_ID': '12345',
                    }):
                # These are Linux shards even when the probe tests run on Windows.
                host.system.return_value = 'Linux'
                host.machine.return_value = 'x86_64'
                host.libc_ver.return_value = ('glibc', '2.39')
                host.python_version.return_value = '3.12.0'
                host.platform.side_effect = ['Linux-1020-azure', 'Linux-1018-aws']
                report, complete = plamo_quality._measure(
                    prepared_path, runner, model, 60, direction, domain)
                plamo_quality._validate_provenance(report['provenance'])
                range_report, range_complete = plamo_quality._measure(
                    prepared_path, runner, model, 60, direction, domain,
                    sample_start=2, sample_count=3)
        self.assertFalse(complete)
        self.assertEqual(report['schema_version'], plamo_quality.REPORT_SCHEMA_VERSION)
        self.assertEqual(report['kind'], plamo_quality.SHARD_KIND)
        self.assertEqual(report['direction'], direction)
        self.assertEqual(report['domain'], domain)
        self.assertEqual(report['status'], 'incomplete')
        self.assertEqual(len(report['samples']), 25)
        by_id = {row['segment_id']: row for row in report['samples']}
        self.assertEqual(by_id[0]['status'], 'incomplete')
        self.assertEqual(by_id[0]['reason_codes'],
                         ['missing_chunk_output', 'timeout'])
        self.assertNotIn('sufficient_statistics', by_id[0])
        for segment_id in range(1, 25):
            row = by_id[segment_id]
            self.assertEqual(row['status'], 'complete')
            self.assertEqual(row['reason_codes'], [])
            self.assertEqual(row['sufficient_statistics'],
                             _complete_stats())
        self.assertEqual(report['retry_splits'], 0)
        self.assertEqual(report['chunks_requested'], 26)
        self.assertEqual(report['chunks_completed'], 25)
        self.assertIn(
            'halvedChunk', report['runtime_scope']['consumer_retry_policy'])
        self.assertTrue(report['canary_sentinel']['nonempty'])
        self.assertTrue(report['canary_sentinel']['exact_reference_match'])
        with mock.patch.object(plamo_quality, 'SELECTED_IDS_DIGEST', digest):
            plamo_quality._merge_shard_reports([report, range_report])
        self.assertTrue(range_complete)
        self.assertEqual(range_report['sample_range'], {'start': 2, 'count': 3})
        self.assertEqual([row['selection_index'] for row in range_report['samples']],
                         [2, 3, 4])
        self.assertEqual(report['runner_errors'], [{
            'direction': direction,
            'domain': domain,
            'batch': 0,
            'error': 'timeout',
        }])
        serialized = json.dumps(report)
        for forbidden in ('secret-source', 'secret-reference',
                          'secret-translation', 'secret-prompt',
                          'secret-canary-reference'):
            self.assertNotIn(forbidden, serialized)

    def test_chrf_segment_statistics_match_public_corpus_score(self):
        if not HAS_PINNED_SACREBLEU:
            self.skipTest('sacrebleu 2.5.1 is not installed')
        metric = plamo_quality._metric()
        hypotheses = [
            'The quick brown fox jumps over the lazy dog.',
            'これはテストです。',
            'kitten sitting on mat',
        ]
        references = [
            'A quick brown fox jumped over a lazy dog.',
            'これはテストです。',
            'the kitten is sitting on the mat',
        ]
        statistics = [
            plamo_quality._segment_statistics(metric, hypothesis, reference)
            for hypothesis, reference in zip(hypotheses, references)
        ]
        for row in statistics:
            self.assertEqual(len(row), plamo_quality.STATISTIC_COUNT)
            self.assertEqual(len(row) % 3, 0)
        pooled = plamo_quality._pool_statistics(statistics)
        from_stats = metric._compute_score_from_stats(pooled).score
        corpus = metric.corpus_score(hypotheses, [references]).score
        self.assertAlmostEqual(from_stats, corpus, places=9)
        self.assertEqual(
            plamo_quality._score_from_statistics(metric, statistics),
            round(corpus, 6),
        )

    def test_mtme_comparator_reads_only_selected_directions(self):
        direction = 'en-ja_JP'
        systems = [
            'Gemini-1.5-Flash', 'Gemini-1.5-Pro', 'Google', 'Microsoft',
            'Yandex', 'Aya23', 'CommandR-plus', 'DeepL', 'Unbabel-Tower70B',
        ]
        payloads = {
            f'mt-metrics-eval-v2/wmt24pp/sources/{direction}.jsonl':
                b'{"source":"source"}\n',
        }
        for system in systems:
            payloads[
                f'mt-metrics-eval-v2/wmt24pp/system-outputs/{direction}/{system}.jsonl'
            ] = b'{"hypothesis":"translation"}\n'

        class _Stream:
            def __enter__(self):
                return self

            def __exit__(self, *_):
                return False

            def __iter__(self):
                return iter(SimpleNamespace(name=name) for name in payloads)

            def extractfile(self, member):
                return io.BytesIO(payloads[member.name])

        with mock.patch.object(
                mtme_compare.quality, '_file_digest',
                return_value=(0, mtme_compare.ARCHIVE_SHA256)), \
                mock.patch.object(mtme_compare.tarfile, 'open', return_value=_Stream()):
            outputs = mtme_compare.released_files('archive.tgz', (direction,))
        self.assertEqual(set(outputs), {direction})
        self.assertEqual(set(outputs[direction]), {'source', *systems})

    def test_context_variant_provenance_and_supported_directions_are_pinned(self):
        self.assertEqual(
            plamo_quality._parse_directions('supported'),
            plamo_quality.SUPPORTED_DIRECTIONS,
        )
        self.assertEqual(
            plamo_quality._parse_directions('en-ml_IN,en-ja_JP'),
            ('en-ja_JP', 'en-ml_IN'),
        )
        with self.assertRaisesRegex(RuntimeError, 'direction selection is invalid'):
            plamo_quality._parse_directions('en-ja_JP,en-ja_JP')

        baseline = plamo_quality._canonical_provenance('none')
        context = plamo_quality._canonical_provenance('previous')
        self.assertNotEqual(baseline['runtime'], context['runtime'])
        self.assertEqual(context['runtime']['context_strategy'], 'previous')
        plamo_quality._validate_provenance(context)

    def test_aggregate_context_mode_is_separate_and_direction_subset_is_exact(self):
        direction = 'en-ja_JP'
        provenance = plamo_quality._canonical_provenance('previous')
        shard = _shard_report(
            direction, 'literary', _sample_rows('literary', complete=False),
            provenance=provenance)
        extra_direction = _shard_report(
            'en-kn_IN', 'literary', _sample_rows('literary', complete=False),
            provenance=provenance)
        with tempfile.TemporaryDirectory() as temporary:
            _write_reports(temporary, [shard, extra_direction])
            report, complete = plamo_quality._aggregate_reports(
                temporary, directions=(direction,), context_mode='previous')
            self.assertFalse(complete)
            self.assertEqual(set(report['directions']), {direction})
            with self.assertRaisesRegex(RuntimeError, 'context strategy'):
                plamo_quality._aggregate_reports(
                    temporary, directions=(direction,), context_mode='none')

    def test_aggregate_without_reports_marks_every_pinned_sample_missing(self):
        with tempfile.TemporaryDirectory() as temporary:
            report, complete = plamo_quality._aggregate_reports(temporary)
        self.assertFalse(complete)
        self.assertEqual(report['status'], 'incomplete')
        self.assertIsNone(report['quality_claim'])
        self.assertEqual(set(report['directions']), set(plamo_quality.DIRECTIONS))
        for summary in report['directions'].values():
            self.assertEqual(summary['status'], 'incomplete')
            self.assertEqual(summary['complete_examples'], 0)
            self.assertEqual(summary['incomplete_examples'], 100)
            self.assertIsNone(summary['score'])
            self.assertEqual(
                summary['by_domain']['literary']['samples'][0]['status'],
                'missing',
            )
            self.assertEqual(
                summary['by_domain']['literary']['samples'][0]['reason_codes'],
                ['no_reported_sample'],
            )

    def test_aggregate_resumes_disjoint_and_retried_sample_ranges(self):
        direction = 'en-gu_IN'
        domain = 'literary'
        reports = [
            _shard_report(direction, domain,
                          _sample_rows(domain, complete=False, start=0, count=13)),
            _shard_report(direction, domain,
                          _sample_rows(domain, complete=True, start=13, count=12)),
            _shard_report(direction, domain,
                          _sample_rows(domain, complete=True, start=0, count=13)),
        ]
        with tempfile.TemporaryDirectory() as temporary:
            for index, shard in enumerate(reports):
                artifact_dir = Path(temporary) / f'artifact-{index}'
                artifact_dir.mkdir()
                _write_reports(artifact_dir, [shard])
            report, complete = plamo_quality._aggregate_reports(temporary)
        self.assertFalse(complete)
        summary = report['directions'][direction]
        self.assertEqual(summary['status'], 'incomplete')
        self.assertEqual(summary['complete_examples'], 25)
        self.assertEqual(summary['incomplete_examples'], 75)
        domain_summary = summary['by_domain'][domain]
        self.assertEqual(domain_summary['complete_examples'], 25)
        self.assertEqual(domain_summary['incomplete_examples'], 0)
        self.assertEqual(domain_summary['status'], 'complete')
        self.assertIsNone(domain_summary['score'])
        self.assertEqual(
            [row['selection_index'] for row in domain_summary['samples']],
            list(range(25)),
        )

    def test_aggregate_records_failed_shard_ranges_as_missing(self):
        failed = {
            'schema_version': plamo_quality.REPORT_SCHEMA_VERSION,
            'kind': plamo_quality.SHARD_KIND,
            'status': 'failed',
            'direction': 'en-gu_IN',
            'domain': 'literary',
            'sample_range': {'start': 4, 'count': 3},
            'failure_kind': 'RuntimeError',
        }
        with tempfile.TemporaryDirectory() as temporary:
            _write_reports(temporary, [failed])
            source_revision = 'a' * 40
            report, complete = plamo_quality._aggregate_reports(
                temporary, source_revision)
        self.assertEqual(report['source_revision'], source_revision)
        self.assertFalse(complete)
        samples = report['directions']['en-gu_IN']['by_domain']['literary']['samples']
        self.assertEqual(samples[4]['reason_codes'], ['shard_failed'])
        self.assertEqual(samples[6]['reason_codes'], ['shard_failed'])
        self.assertEqual(samples[3]['reason_codes'], ['no_reported_sample'])
        self.assertEqual(report['runner_errors'][0]['error'], 'shard_failed')

    def test_aggregate_rejects_conflicting_complete_statistics(self):
        direction = 'en-gu_IN'
        domain = 'literary'
        first = _shard_report(
            direction, domain, _sample_rows(domain, complete=True))
        rows = _sample_rows(domain, complete=True)
        rows[0]['sufficient_statistics'] = _complete_stats(2)
        second = _shard_report(direction, domain, rows)
        with tempfile.TemporaryDirectory() as temporary:
            _write_reports(temporary, [first, second])
            with self.assertRaisesRegex(
                    RuntimeError, 'conflicting complete sample statistics'):
                plamo_quality._aggregate_reports(temporary)

    def test_aggregate_rejects_incompatible_provenance(self):
        direction = 'en-gu_IN'
        domain = 'literary'
        base = _shard_report(
            direction, domain, _sample_rows(domain, complete=False))
        mutations = [
            ('model_sha256', '0' * 64),
            ('model_revision', '0' * 40),
            ('dataset_revision', '0' * 40),
            ('dataset_manifest_sha256', '0' * 64),
            ('selected_id_digest', '0' * 64),
            ('runtime_revision', '0' * 40),
            ('runtime', {}),
            ('sacrebleu', '2.4.0'),
            ('metric_signature', 'nrefs:1|case:lower'),
            ('accepted_english_terms_sha256', '0' * 64),
            ('japanese_license_sha256', '0' * 64),
        ]
        for field, value in mutations:
            with self.subTest(field=field):
                report = json.loads(json.dumps(base))
                report['provenance'][field] = value
                with tempfile.TemporaryDirectory() as temporary:
                    _write_reports(temporary, [report])
                    with self.assertRaises(RuntimeError):
                        plamo_quality._aggregate_reports(temporary)
        report = json.loads(json.dumps(base))
        report['provenance']['metric']['beta'] = 3
        with tempfile.TemporaryDirectory() as temporary:
            _write_reports(temporary, [report])
            with self.assertRaises(RuntimeError):
                plamo_quality._aggregate_reports(temporary)

        first = _shard_report(
            direction, domain, _sample_rows(domain, complete=True))
        with tempfile.TemporaryDirectory() as temporary:
            _write_reports(temporary, [first])
            with self.assertRaisesRegex(RuntimeError, 'source revision'):
                plamo_quality._aggregate_reports(temporary, '3' * 40)

        second = _shard_report(
            direction, domain, _sample_rows(domain, complete=True))
        second['provenance']['runner_sha256'] = '3' * 64
        with tempfile.TemporaryDirectory() as temporary:
            _write_reports(temporary, [first, second])
            with self.assertRaisesRegex(RuntimeError, 'incompatible environments'):
                plamo_quality._aggregate_reports(temporary)

    def test_aggregate_rejects_old_schema_and_missing_or_duplicate_rows(self):
        direction = 'en-gu_IN'
        domain = 'literary'
        base = _shard_report(
            direction, domain, _sample_rows(domain, complete=False))
        old = json.loads(json.dumps(base))
        old['schema_version'] = plamo_quality.REPORT_SCHEMA_VERSION - 1
        missing = json.loads(json.dumps(base))
        missing['samples'] = missing['samples'][:-1]
        duplicate = json.loads(json.dumps(base))
        duplicate['samples'][1]['segment_id'] = 0
        for name, report, pattern in (
            ('old-schema', old, 'schema version'),
            ('missing-row', missing, 'sample rows'),
            ('duplicate-row', duplicate, 'identity'),
        ):
            with self.subTest(name=name):
                with tempfile.TemporaryDirectory() as temporary:
                    _write_reports(temporary, [report])
                    with self.assertRaisesRegex(RuntimeError, pattern):
                        plamo_quality._aggregate_reports(temporary)

    def test_aggregate_complete_uses_pooled_statistics(self):
        canonical = '\n'.join(
            f'{domain}\t{segment_id}'
            for domain in plamo_quality.SAMPLE_DOMAINS
            for segment_id in range(plamo_quality.SAMPLES_PER_DOMAIN)
        )
        digest = hashlib.sha256(canonical.encode('utf-8')).hexdigest()
        with mock.patch.object(plamo_quality, 'SELECTED_IDS_DIGEST', digest):
            reports = [
                _shard_report(direction, domain,
                              _sample_rows(domain, complete=True))
                for direction in plamo_quality.DIRECTIONS
                for domain in plamo_quality.SAMPLE_DOMAINS
            ]
            with tempfile.TemporaryDirectory() as temporary:
                _write_reports(temporary, reports)
                with mock.patch.object(
                        plamo_quality, '_metric', return_value=_FakeMetric()):
                    report, complete = plamo_quality._aggregate_reports(temporary)
        self.assertTrue(complete)
        self.assertEqual(report['status'], 'complete')
        self.assertIsNone(report['quality_claim'])
        for direction in plamo_quality.DIRECTIONS:
            summary = report['directions'][direction]
            self.assertEqual(summary['status'], 'complete')
            self.assertEqual(summary['complete_examples'], 100)
            self.assertEqual(summary['incomplete_examples'], 0)
            self.assertEqual(summary['score'], 100.0)
            for domain in plamo_quality.SAMPLE_DOMAINS:
                self.assertEqual(
                    summary['by_domain'][domain]['score'], 25.0)


class RetrySplitIntegrationTests(unittest.TestCase):
    @unittest.skipUnless(shutil.which('dart'), 'Dart SDK is not installed')
    def test_product_retry_helper_preserves_product_sized_chunks(self):
        segments = [
            {
                'input_snapshot': f'{index:064x}',
                'source_text': 'x' * 300,
                'separator_after': '\n\n' if index % 2 else '',
                'source_language': 'ja' if index % 5 == 4 else 'en',
                'target_language': ('ja', 'gu', 'kn', 'ml', 'en')[index % 5],
                **({'context': f'prior source {index}'} if index % 3 == 0 else {}),
            }
            for index in range(15)
        ]
        children_by_parent = plamo_quality._split_retry_segments(segments)
        self.assertEqual(set(children_by_parent), {
            segment['input_snapshot'] for segment in segments
        })
        for segment in segments:
            with self.subTest(target_language=segment['target_language']):
                children = children_by_parent[segment['input_snapshot']]
                self.assertEqual(len(children), 2)
                self.assertEqual(
                    ''.join(child['source_text'] + child['separator_after']
                            for child in children),
                    segment['source_text'] + segment['separator_after'],
                )
                self.assertTrue(all(
                    child['target_language'] == segment['target_language']
                    for child in children))
                self.assertTrue(all(child['prompt'] for child in children))
                if 'context' in segment:
                    self.assertTrue(all(
                        child['context'] == segment['context']
                        for child in children))
                else:
                    self.assertTrue(all('context' not in child for child in children))

    def test_native_wire_request_omits_retry_only_context_metadata(self):
        segment = {
            'input_snapshot': 'a' * 64,
            'source_text': 'short',
            'source_language': 'en',
            'target_language': 'ja',
            'prompt': 'prompt with context',
            'context': 'previous source',
        }
        self.assertEqual(
            plamo_quality._wire_segments([segment]),
            [{key: value for key, value in segment.items() if key != 'context'}],
        )


if __name__ == '__main__':
    unittest.main()
