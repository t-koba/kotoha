"""Contract tests for the opt-in PLaMo quality harness (no model inference)."""
import hashlib
import json
import os
from pathlib import Path
import tempfile
import unittest
from types import SimpleNamespace
from unittest import mock

import plamo_quality


class PlamoQualityTests(unittest.TestCase):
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

    def test_product_output_cleanup_matches_prompting_stops(self):
        self.assertEqual(
            plamo_quality._parse_output('  translated  <|plamo:tag|>'),
            'translated',
        )

    def test_quality_workflow_is_manual_and_uses_only_the_pinned_terms_digest(self):
        workflow = (Path(__file__).resolve().parents[2] /
                    '.github/workflows/plamo-quality.yml').read_text(encoding='utf-8')
        self.assertIn('workflow_dispatch:', workflow)
        self.assertIn(
            'push:\n    branches: [mizu]\n    paths:\n'
            '      - .github/workflows/plamo-quality.yml',
            workflow,
        )
        baseline_header = workflow.split('\n  baseline:\n', 1)[1].split(
            '\n    steps:\n', 1
        )[0]
        self.assertIn(
            "if: github.event_name == 'workflow_dispatch'", baseline_header
        )
        self.assertIn(
            'default: 0a91796807d0f1641a0543f2ace9a973190d3acd71a6336251988af410d6c2f7',
            workflow,
        )
        self.assertNotIn('commercial_use_authorized', workflow)
        self.assertNotIn('commercial-use-authorized', workflow)
        self.assertIn('--terms-accepted-sha256', workflow)
        self.assertIn('id: setup-python', workflow)
        self.assertIn('steps.setup-python.outputs.python-path', workflow)
        self.assertIn('sudo unshare -n -- env GITHUB_SHA="${GITHUB_SHA}"', workflow)
        self.assertIn(
            'PYTHONDONTWRITEBYTECODE="${PYTHONDONTWRITEBYTECODE}"',
            workflow,
        )
        self.assertIn('tools/engine_probe/plamo_quality.py run', workflow)
        self.assertIn('Validate the pinned PLaMo license digest', workflow)
        self.assertLess(
            workflow.index('Validate the pinned PLaMo license digest'),
            workflow.index('Acquire pinned WMT24++ reference files'),
        )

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
            'schema_version': 1,
            'dataset': {
                'revision': manifest['revision'],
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
                        path, Path('missing-runner'), Path('missing-model'), 1
                    )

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
                    plamo_quality._measure(path, Path('missing-runner'),
                                           Path('missing-model'), 1)


if __name__ == '__main__':
    unittest.main()
