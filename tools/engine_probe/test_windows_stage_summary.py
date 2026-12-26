"""Exercise the Windows probe's diagnostic-only stage summary contract."""
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import tempfile
import unittest
from textwrap import dedent

WORKFLOW = Path(__file__).resolve().parents[2] / '.github/workflows/engine-probe.yml'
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


def windows_job():
    workflow = WORKFLOW.read_text(encoding='utf-8')
    return re.split(r'\n  [\w-]+:\n', workflow.split('\n  windows-cpu:\n', 1)[1], maxsplit=1)[0]


class WindowsStageSummaryWriterTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.pwsh = shutil.which('pwsh')
        if cls.pwsh is None:
            if os.name == 'nt':
                raise AssertionError('pwsh is required to test the writer on Windows')
            raise unittest.SkipTest('pwsh is not installed on this non-Windows host')
        writer = windows_job().split('        id: stage-summary\n', 1)[1].split('\n      - name: ', 1)[0]
        cls.script = dedent(writer.split('\n        run: |\n', 1)[1])

    def run_writer(self, directory, overrides):
        script = directory / 'writer.ps1'
        script.write_text(self.script, encoding='utf-8')
        # Like the runner after checkout fails, this directory has no source files.
        env = {key: value for key, value in os.environ.items()
               if key.upper() not in IDENTITY and not key.upper().startswith(PREFIX)}
        env.update(IDENTITY | {'RUNNER_TEMP': str(directory), f'{PREFIX}JOB_STATUS': 'success'} | overrides)
        return subprocess.run(
            [self.pwsh, '-NoLogo', '-NoProfile', '-NonInteractive', '-File', str(script)],
            cwd=directory, env=env, capture_output=True, timeout=30,
        )

    def test_fixed_schema_keeps_only_identity_and_allowlisted_outcomes(self):
        outcomes = dict.fromkeys(STEPS, 'success')
        with tempfile.TemporaryDirectory() as directory:
            directory = Path(directory)
            result = self.run_writer(directory, {
                **{f'{PREFIX}STAGE_{stage.upper()}': value for stage, value in outcomes.items()},
                'KOTOHA_GITHUB_RUN_ID': '9' * 20,
                'KOTOHA_GITHUB_SHA': 'b' * 64,
                f'{PREFIX}STAGE_UNLISTED': 'synthetic raw output',
                'UNRELATED_ENV': 'synthetic private path',
            })
            self.assertEqual(result.returncode, 0, result.stderr)
            summary = json.loads((directory / f'{ARTIFACT}.json').read_bytes())
            self.assertEqual(summary, {
                'schema_version': 1,
                'run_id': int('9' * 20),
                'attempt': 2,
                'sha': 'b' * 64,
                'job_status_at_capture': 'success',
                'stages': outcomes,
            })
            self.assertIs(type(summary['attempt']), int)

    def test_failed_checkout_preserves_known_outcomes_and_marks_missing_outcomes_unknown(self):
        with tempfile.TemporaryDirectory() as directory:
            directory = Path(directory)
            result = self.run_writer(directory, {
                f'{PREFIX}JOB_STATUS': 'failure',
                f'{PREFIX}STAGE_CHECKOUT': 'failure',
                f'{PREFIX}STAGE_VALIDATION': 'skipped',
                f'{PREFIX}STAGE_BUILD': '',
                f'{PREFIX}STAGE_PROBE_UPLOAD': 'cancelled',
            })
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertEqual(json.loads((directory / f'{ARTIFACT}.json').read_bytes()), {
                'schema_version': 1,
                'run_id': 123456,
                'attempt': 2,
                'sha': 'a' * 40,
                'job_status_at_capture': 'failure',
                'stages': dict.fromkeys(STEPS, 'unknown') | {
                    'checkout': 'failure', 'validation': 'skipped', 'probe_upload': 'cancelled',
                },
            })

    def test_rejects_invalid_identity_and_status_without_writing_or_echoing_input(self):
        invalid = (
            ('KOTOHA_GITHUB_RUN_ID', ''),
            ('KOTOHA_GITHUB_RUN_ID', '9' * 21),
            ('KOTOHA_GITHUB_RUN_ATTEMPT', '0'),
            ('KOTOHA_GITHUB_RUN_ATTEMPT', '2\n'),
            ('KOTOHA_GITHUB_SHA', 'A' * 40),
            ('KOTOHA_GITHUB_SHA', 'a' * 41),
            (f'{PREFIX}JOB_STATUS', ''),
            (f'{PREFIX}JOB_STATUS', 'skipped'),
            (f'{PREFIX}JOB_STATUS', 'SUCCESS'),
            (f'{PREFIX}STAGE_BUILD', 'failure: synthetic raw output'),
        )
        with tempfile.TemporaryDirectory() as directory:
            directory = Path(directory)
            for key, value in invalid:
                with self.subTest(key=key, value=value):
                    result = self.run_writer(directory, {key: value})
                    self.assertEqual(result.returncode, 2, result.stderr)
                    self.assertEqual(result.stdout, b'')
                    self.assertEqual(result.stderr.splitlines(), [b'Unable to write sanitized CI stage summary'])
                    self.assertFalse((directory / f'{ARTIFACT}.json').exists())


class WindowsStageSummaryWorkflowTests(unittest.TestCase):
    def test_workflow_maps_each_outcome_and_preserves_gates(self):
        job = windows_job()
        header, *probe_steps, writer, uploader, _ = re.split(r'^      - name: ', job, flags=re.M)
        self.assertEqual(re.findall(r'(?m)^    if: (.+)$', header), ["github.event_name != 'workflow_dispatch' || inputs.run_model_smoke"])
        self.assertNotRegex(header, r'(?m)^    continue-on-error:')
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
                conditions = [] if index < 6 else ['always()']
                if stage in ('compiler_reads', 'windows_simd'):
                    # An attempted build can leave useful compiler evidence even on failure.
                    conditions = ["${{ always() && steps.build.outcome != 'skipped' }}"]
                elif stage in ('linkage', 'runtime_providers'):
                    # Keep capture eligible even after smoke fails, but only after a successful build.
                    conditions = ["${{ always() && steps.build.outcome == 'success' }}"]
                self.assertEqual(re.findall(r'(?m)^        if: (.+)$', block), conditions)
                if stage not in ('checkout', 'fixture_cleanup', 'probe_upload'):
                    self.assertIn('exit $LASTEXITCODE', block)
        self.assertIn('          name: windows-x64-engine-probe\n', probe_steps[-1])

        env = re.search(r'(?m)^        env:\n((?:^ {10}.+\n)+)', writer)
        self.assertIsNotNone(env)
        self.assertCountEqual(env[1].splitlines(), [
            f'          {key}: ${{{{ {expression} }}}}' for key, expression in expected_env.items()
        ])
        self.assertIn('        id: stage-summary\n', writer)
        self.assertIn('        shell: pwsh\n', writer)
        self.assertIn('        working-directory: ${{ runner.temp }}\n', writer)
        self.assertNotIn('${{', writer.split('\n        run: |\n', 1)[1])
        guard = "${{ always() && steps.stage-summary.outcome == 'success' }}"
        for step, condition in ((writer, 'always()'), (uploader, guard)):
            self.assertEqual(re.findall(r'(?m)^        if: (.+)$', step), [condition])
            self.assertEqual(re.findall(r'(?m)^        continue-on-error: (.+)$', step), ['true'])
        self.assertIn('        uses: actions/upload-artifact@', uploader)
        self.assertIn(f'          name: {ARTIFACT}-${{{{ github.run_attempt }}}}\n', uploader)
        self.assertEqual(re.findall(r'(?m)^          path: (.+)$', uploader),
                         [f'${{{{ runner.temp }}}}/{ARTIFACT}.json'])
        self.assertIn('          if-no-files-found: error\n', uploader)

    def test_linkage_fails_when_build_executable_is_missing_or_a_directory(self):
        pwsh = shutil.which('pwsh')
        if pwsh is None and os.name != 'nt':
            self.skipTest('pwsh is not installed on this non-Windows host')
        self.assertIsNotNone(pwsh, 'pwsh is required to test linkage on Windows')
        linkage = windows_job().split('        id: linkage\n', 1)[1].split('\n      - name: ', 1)[0]
        with tempfile.TemporaryDirectory() as directory:
            directory = Path(directory)
            script = directory / 'linkage.ps1'
            script.write_text(dedent(linkage.split('\n        run: |\n', 1)[1]), encoding='utf-8')
            for executable_is_directory in (False, True):
                with self.subTest(executable_is_directory=executable_is_directory):
                    if executable_is_directory:
                        (directory / 'build/engine-probe/bin/Release/llama-simple.exe').mkdir(parents=True)
                    result = subprocess.run(
                        [pwsh, '-NoLogo', '-NoProfile', '-NonInteractive', '-File', str(script)],
                        cwd=directory, capture_output=True, timeout=30,
                    )
                    self.assertNotEqual(result.returncode, 0, result.stdout)
                    self.assertIn(b'Linkage capture requires a regular llama-simple.exe file', result.stderr)
