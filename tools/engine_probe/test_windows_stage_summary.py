"""Exercise the Windows probe's diagnostic-only stage summary contract."""
import json
import os
from pathlib import Path
import re
import subprocess
import sys
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[2]
MODULE = 'tools.engine_probe.windows_stage_summary'
ARTIFACT = 'windows-x64-engine-probe-stage-summary'
PREFIX = 'KOTOHA_WINDOWS_PROBE_'
IDENTITY = {
    'KOTOHA_GITHUB_RUN_ID': '123456',
    'KOTOHA_GITHUB_RUN_ATTEMPT': '2',
    'KOTOHA_GITHUB_SHA': 'a' * 40,
}
STEPS = {
    'checkout': 'Check out source',
    'validation': 'Check Python validation and output boundaries (synthetic files, not inference)',
    'configure': 'Configure developer-only Windows x64 CPU engine probe',
    'build': 'Build upstream llama-simple (not linked to Flutter)',
    'fixture_acquisition': 'Acquire only the reviewed public test fixtures outside the workspace',
    'smoke': 'Exercise real loader rejections and consent-bound public translation smoke',
    'fixture_cleanup': 'Remove downloaded test weights, complete terms and card',
    'compiler_reads': 'Record selected actual compiler reads for review',
    'windows_simd': 'Capture Windows SIMD preprocessing evidence',
    'linkage': 'Record executable linkage for review',
    'runtime_providers': 'Capture loader-resolved runtime providers (pre-entrypoint, no model)',
    'probe_upload': 'Retain Windows probe summaries and selected metadata',
}


class WindowsStageSummaryTests(unittest.TestCase):
    def run_writer(self, output, env):
        system_env = {'SystemRoot': os.environ['SystemRoot']} if 'SystemRoot' in os.environ else {}
        return subprocess.run(
            [sys.executable, '-B', '-m', MODULE, '--output', str(output)],
            cwd=ROOT, env=system_env | IDENTITY | env, capture_output=True,
        )

    def test_fixed_schema_keeps_only_identity_and_allowlisted_outcomes(self):
        outcomes = {'checkout': 'success', 'configure': 'failure', 'build': 'skipped', 'smoke': 'cancelled'}
        with tempfile.TemporaryDirectory() as directory:
            output = Path(directory) / 'summary.json'
            result = self.run_writer(output, {
                **{f'{PREFIX}STAGE_{stage.upper()}': value for stage, value in outcomes.items()},
                f'{PREFIX}JOB_STATUS': 'failure',
                f'{PREFIX}STAGE_UNLISTED': 'synthetic raw output',
                'UNRELATED_ENV': 'synthetic private path',
            })
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertEqual(json.loads(output.read_bytes()), {
                'schema_version': 1,
                'run_id': 123456,
                'attempt': 2,
                'sha': 'a' * 40,
                'job_status_at_capture': 'failure',
                'stages': dict.fromkeys(STEPS, 'unknown') | outcomes,
            })

    def test_rejects_invalid_identity_and_outcomes_without_writing_or_echoing_input(self):
        invalid = {
            'KOTOHA_GITHUB_RUN_ID': '',
            'KOTOHA_GITHUB_RUN_ATTEMPT': '0',
            'KOTOHA_GITHUB_SHA': 'synthetic invalid SHA',
            f'{PREFIX}JOB_STATUS': 'neutral',
            f'{PREFIX}STAGE_BUILD': 'failure: synthetic raw output',
        }
        with tempfile.TemporaryDirectory() as directory:
            output = Path(directory) / 'summary.json'
            for key, value in invalid.items():
                with self.subTest(key=key):
                    result = self.run_writer(output, {key: value})
                    self.assertEqual(result.returncode, 2)
                    self.assertEqual(result.stdout, b'')
                    self.assertEqual(result.stderr.splitlines(), [b'Unable to write sanitized CI stage summary'])
                    self.assertFalse(output.exists())

    def test_workflow_maps_each_outcome_and_preserves_gates(self):
        workflow = (ROOT / '.github/workflows/engine-probe.yml').read_text(encoding='utf-8')
        job = re.split(r'\n  [\w-]+:\n', workflow.split('\n  windows-cpu:\n', 1)[1], maxsplit=1)[0]
        header, *probe_steps, writer, uploader = re.split(r'^      - name: ', job, flags=re.M)
        self.assertNotRegex(header, r'(?m)^    (?:if|continue-on-error):')
        self.assertEqual([step.splitlines()[0] for step in probe_steps], list(STEPS.values()))
        expected_env = {
            'KOTOHA_GITHUB_RUN_ID': 'github.run_id',
            'KOTOHA_GITHUB_RUN_ATTEMPT': 'github.run_attempt',
            'KOTOHA_GITHUB_SHA': 'github.sha',
            f'{PREFIX}JOB_STATUS': 'job.status',
        }
        for index, (stage, block) in enumerate(zip(STEPS, probe_steps)):
            with self.subTest(stage=stage):
                step_id = stage.replace('_', '-')
                self.assertEqual(re.findall(r'(?m)^        id: (.+)$', block), [step_id])
                self.assertEqual(len(re.findall(rf'(?m)^        id: {step_id}$', job)), 1)
                expected_env[f'{PREFIX}STAGE_{stage.upper()}'] = f'steps.{step_id}.outcome'
                self.assertNotRegex(block, r'(?m)^        continue-on-error:')
                self.assertEqual(re.findall(r'(?m)^        if: (.+)$', block),
                                 [] if index < 6 else ['always()'])
                if stage not in ('checkout', 'fixture_cleanup', 'probe_upload'):
                    self.assertIn('exit $LASTEXITCODE', block)
        self.assertIn('          name: windows-x64-engine-probe\n', probe_steps[-1])

        env = re.search(r'(?m)^        env:\n((?:^ {10}.+\n)+)', writer)
        self.assertIsNotNone(env)
        self.assertCountEqual(env[1].splitlines(), [
            f'          {key}: ${{{{ {expression} }}}}' for key, expression in expected_env.items()
        ])
        self.assertIn('        id: stage-summary\n', writer)
        self.assertIn(f'        run: python -m {MODULE} --output "$env:RUNNER_TEMP/{ARTIFACT}.json"\n', writer)
        guard = "${{ always() && steps.stage-summary.outcome == 'success' }}"
        for step, condition in ((writer, 'always()'), (uploader, guard)):
            self.assertEqual(re.findall(r'(?m)^        if: (.+)$', step), [condition])
            self.assertEqual(re.findall(r'(?m)^        continue-on-error: (.+)$', step), ['true'])
        self.assertIn('        uses: actions/upload-artifact@', uploader)
        self.assertIn(f'          name: {ARTIFACT}-${{{{ github.run_attempt }}}}\n', uploader)
        self.assertEqual(re.findall(r'(?m)^          path: (.+)$', uploader),
                         [f'${{{{ runner.temp }}}}/{ARTIFACT}.json'])
        self.assertIn('          if-no-files-found: error\n', uploader)
