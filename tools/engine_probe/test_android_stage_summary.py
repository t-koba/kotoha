"""Exercise the Android probe's diagnostic-only stage summary contract."""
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
ARTIFACT = 'android-api35-x86_64-engine-probe-stage-summary'
PREFIX = 'KOTOHA_ANDROID_PROBE_'
IDENTITY = {
    'KOTOHA_GITHUB_EVENT_NAME': 'push',
    'KOTOHA_GITHUB_RUN_ID': '123456',
    'KOTOHA_GITHUB_RUN_ATTEMPT': '2',
    'KOTOHA_GITHUB_SHA': 'a' * 40,
    'KOTOHA_ANDROID_PROBE_JOB_STATUS': 'success',
    'KOTOHA_ANDROID_PROBE_REQUESTED_MODEL_SMOKE': 'false',
    'KOTOHA_ANDROID_PROBE_EFFECTIVE_MODEL_SMOKE': 'true',
}
STEPS = {
    'checkout': 'Check out source',
    'flutter': 'Read pinned Flutter toolchain defaults',
    'java': 'Set up Java for Android SDK tools',
    'synthetic': 'Check orchestration (synthetic files/transport, not native evidence)',
    'probe': 'Cross-build, capture selected reads and run real owned-emulator inference',
}


def android_job():
    workflow = WORKFLOW.read_text(encoding='utf-8')
    return re.split(r'\n  [\w-]+:\n', workflow.split('\n  android-cpu:\n', 1)[1], maxsplit=1)[0]


class AndroidStageSummaryWriterTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.bash = shutil.which('bash')
        if cls.bash is None:
            raise unittest.SkipTest('bash is required to test the writer')
        job = android_job()
        writer = job.split('        id: stage-summary\n', 1)[1].split('\n      - name: ', 1)[0]
        cls.script = dedent(writer.split('\n        run: |\n', 1)[1])
        if '${{' in cls.script:
            raise AssertionError('writer must not contain GitHub expressions')

    def run_writer(self, directory, overrides):
        script = directory / 'writer.sh'
        script.write_text(self.script, encoding='utf-8')
        # Like the runner after checkout fails, this directory has no source files.
        env = {k: v for k, v in os.environ.items()
               if k not in IDENTITY and not k.startswith(PREFIX)}
        env.update(IDENTITY | {'RUNNER_TEMP': str(directory),
                               f'{PREFIX}JOB_STATUS': 'success'} | overrides)
        return subprocess.run(
            [self.bash, str(script)],
            cwd=directory, env=env, capture_output=True, timeout=30,
        )

    def test_fixed_schema_keeps_only_identity_and_allowlisted_outcomes(self):
        outcomes = dict.fromkeys(STEPS, 'success')
        with tempfile.TemporaryDirectory() as directory:
            directory = Path(directory)
            result = self.run_writer(directory, {
                **{f'{PREFIX}STAGE_{s.upper()}': v for s, v in outcomes.items()},
                'KOTOHA_GITHUB_EVENT_NAME': 'workflow_dispatch',
                'KOTOHA_GITHUB_RUN_ID': '9' * 20,
                'KOTOHA_GITHUB_SHA': 'b' * 64,
                f'{PREFIX}REQUESTED_MODEL_SMOKE': 'true',
                f'{PREFIX}EFFECTIVE_MODEL_SMOKE': 'false',
                f'{PREFIX}STAGE_UNLISTED': 'synthetic raw output',
                'UNRELATED_ENV': 'synthetic private path',
            })
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertEqual(result.stdout, b'')
            summary = json.loads((directory / f'{ARTIFACT}.json').read_bytes())
            self.assertEqual(summary, {
                'schema_version': 1,
                'event': 'workflow_dispatch',
                'run_id': int('9' * 20),
                'attempt': 2,
                'sha': 'b' * 64,
                'requested_model_smoke': True,
                'effective_model_smoke': False,
                'job_status_at_capture': 'success',
                'stages': outcomes,
            })
            self.assertIs(type(summary['run_id']), int)
            self.assertIs(type(summary['attempt']), int)
            self.assertIs(type(summary['requested_model_smoke']), bool)
            self.assertIs(type(summary['effective_model_smoke']), bool)

    def test_failed_checkout_preserves_known_outcomes_and_marks_missing_unknown(self):
        with tempfile.TemporaryDirectory() as directory:
            directory = Path(directory)
            result = self.run_writer(directory, {
                f'{PREFIX}JOB_STATUS': 'failure',
                f'{PREFIX}STAGE_CHECKOUT': 'failure',
                f'{PREFIX}STAGE_FLUTTER': 'skipped',
                f'{PREFIX}STAGE_JAVA': '',
                f'{PREFIX}EFFECTIVE_MODEL_SMOKE': 'true',
            })
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertEqual(json.loads((directory / f'{ARTIFACT}.json').read_bytes()), {
                'schema_version': 1,
                'event': 'push',
                'run_id': 123456,
                'attempt': 2,
                'sha': 'a' * 40,
                'requested_model_smoke': False,
                'effective_model_smoke': True,
                'job_status_at_capture': 'failure',
                'stages': dict.fromkeys(STEPS, 'unknown') | {
                    'checkout': 'failure', 'flutter': 'skipped',
                },
            })

    def test_rejects_invalid_identity_and_status_without_writing_or_echoing_input(self):
        invalid = (
            ('KOTOHA_GITHUB_EVENT_NAME', ''),
            ('KOTOHA_GITHUB_EVENT_NAME', 'schedule'),
            ('KOTOHA_GITHUB_RUN_ID', ''),
            ('KOTOHA_GITHUB_RUN_ID', '9' * 21),
            ('KOTOHA_GITHUB_RUN_ATTEMPT', '0'),
            ('KOTOHA_GITHUB_RUN_ATTEMPT', '2\n'),
            ('KOTOHA_GITHUB_SHA', 'A' * 40),
            ('KOTOHA_GITHUB_SHA', 'a' * 41),
            (f'{PREFIX}REQUESTED_MODEL_SMOKE', ''),
            (f'{PREFIX}REQUESTED_MODEL_SMOKE', 'True'),
            (f'{PREFIX}EFFECTIVE_MODEL_SMOKE', '1'),
            (f'{PREFIX}JOB_STATUS', ''),
            (f'{PREFIX}JOB_STATUS', 'skipped'),
            (f'{PREFIX}JOB_STATUS', 'SUCCESS'),
            (f'{PREFIX}STAGE_PROBE', 'failure: synthetic raw output'),
        )
        with tempfile.TemporaryDirectory() as directory:
            directory = Path(directory)
            for key, value in invalid:
                with self.subTest(key=key, value=value):
                    (directory / f'{ARTIFACT}.json').unlink(missing_ok=True)
                    result = self.run_writer(directory, {key: value})
                    self.assertEqual(result.returncode, 2, result.stderr)
                    self.assertEqual(result.stdout, b'')
                    self.assertEqual(result.stderr.splitlines(),
                                     [b'Unable to write sanitized CI stage summary'])
                    self.assertFalse((directory / f'{ARTIFACT}.json').exists())


class AndroidStageSummaryWorkflowTests(unittest.TestCase):
    def test_workflow_maps_each_outcome_and_preserves_gates(self):
        job = android_job()
        self.assertIn("ENGINE_RUN_MODEL_SMOKE: ${{ github.event_name == 'push' || inputs.run_model_smoke }}", job)
        self.assertIn('timeout-minutes: 25', job)
        parts = re.split(r'^      - name: ', job, flags=re.M)
        self.assertEqual(len(parts), 9, [p.splitlines()[0] if p else '<header>' for p in parts])
        header, probe_steps, retain, writer, uploader = parts[0], parts[1:6], parts[6], parts[7], parts[8]
        self.assertEqual([s.splitlines()[0] for s in probe_steps], list(STEPS.values()))
        expected_env = {
            'KOTOHA_GITHUB_EVENT_NAME': 'github.event_name',
            'KOTOHA_GITHUB_RUN_ID': 'github.run_id',
            'KOTOHA_GITHUB_RUN_ATTEMPT': 'github.run_attempt',
            'KOTOHA_GITHUB_SHA': 'github.sha',
            f'{PREFIX}JOB_STATUS': 'job.status',
            f'{PREFIX}REQUESTED_MODEL_SMOKE': 'inputs.run_model_smoke == true',
            f'{PREFIX}EFFECTIVE_MODEL_SMOKE': "github.event_name == 'push' || inputs.run_model_smoke",
        }
        for stage, block in zip(STEPS, probe_steps):
            with self.subTest(stage=stage):
                self.assertEqual(re.findall(r'(?m)^        id: (.+)$', block), [stage])
                self.assertEqual(len(re.findall(rf'(?m)^        id: {stage}$', job)), 1)
                expected_env[f'{PREFIX}STAGE_{stage.upper()}'] = f'steps.{stage}.outcome'
                self.assertNotRegex(block, r'(?m)^        continue-on-error:')
                self.assertEqual(re.findall(r'(?m)^        if: (.+)$', block), [])
        # The existing evidence upload keeps its gate and metadata-only paths.
        self.assertTrue(retain.startswith('Retain Android probe summaries and selected metadata\n'))
        self.assertEqual(re.findall(r'(?m)^        if: (.+)$', retain), ['always()'])
        self.assertNotRegex(retain, r'(?m)^        id: ')
        self.assertIn('          name: android-api35-x86_64-engine-probe\n', retain)

        env = re.search(r'(?m)^        env:\n((?:^ {10}.+\n)+)', writer)
        self.assertIsNotNone(env)
        self.assertCountEqual(env[1].splitlines(), [
          f'          {k}: ${{{{ {v} }}}}'
          for k, v in expected_env.items()
        ])
        self.assertIn('        id: stage-summary\n', writer)
        self.assertIn('        shell: bash\n', writer)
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
        self.assertIn('          retention-days: 7\n', uploader)

    def test_writer_omits_secrets_paths_and_probe_data(self):
        job = android_job()
        writer = job.split('        id: stage-summary\n', 1)[1].split('\n      - name: ', 1)[0]
        body = writer.split('\n        run: |\n', 1)[1]
        for needle in ('ENGINE_ACCEPT_TERMS', 'secrets.', 'github.token',
                       'GITHUB_WORKSPACE', 'build/engine-probe',
                       'tools/engine_probe', 'android_ci.sh',
                       'cat ', 'tail -c', 'link-inputs', '.map',
                       'Ninja', 'ninja', 'EMULATOR', 'adb '):
            self.assertNotIn(needle, body)
        self.assertIn('RUNNER_TEMP', body)
        self.assertIn('python3', body)


if __name__ == '__main__':
    unittest.main()
