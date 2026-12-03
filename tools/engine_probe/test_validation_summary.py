"""Protect the Windows validation gate and its metadata-only testcase artifact."""
from io import StringIO
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys
import tempfile
from textwrap import dedent
import unittest
from unittest.mock import patch

from test_windows_stage_summary import windows_job
import validation_summary as summary


ROOT = Path(__file__).resolve().parents[2]
IDENTITY = {
    'KOTOHA_GITHUB_RUN_ID': '987654321',
    'KOTOHA_GITHUB_RUN_ATTEMPT': '2',
    'KOTOHA_GITHUB_SHA': 'a' * 40,
}
DISCOVER = ['discover', '-s', 'tools/engine_probe', '-p', 'test_*.py', '-v']
RUNNER = 'tools.engine_probe.validation_summary'
PASS = 'import unittest\nclass Case(unittest.TestCase):\n    def test_pass(self): pass\n'


def validation_step():
    return dedent(windows_job().split('        id: validation\n', 1)[1].split('\n      - name: ', 1)[0])


class ValidationSummaryTests(unittest.TestCase):
    def setUp(self):
        self.root = Path(self.enterContext(tempfile.TemporaryDirectory()))
        self.runner_temp = self.root / 'runner temp'
        self.runner_temp.mkdir()
        self.output = self.runner_temp / summary.FILENAME
        self.github_output = self.root / 'github-output'
        self.github_output.write_text('', encoding='ascii')
        self.tests = self.root / 'tools/engine_probe'
        self.tests.mkdir(parents=True)
        self.env = os.environ | IDENTITY | {
            'RUNNER_TEMP': str(self.runner_temp),
            'GITHUB_OUTPUT': str(self.github_output),
            'PYTHONPATH': str(ROOT),
            'PYTHONDONTWRITEBYTECODE': '1',
            'ENGINE_MODEL_DIR': 'synthetic-model-location',
        }

    def write_tests(self, source, name='test_cases.py'):
        (self.tests / name).write_text(dedent(source), encoding='utf-8')

    def cli(self, module=RUNNER):
        return self.command([sys.executable, '-m', module, *DISCOVER])

    def command(self, args):
        self.github_output.write_text('', encoding='ascii')
        return subprocess.run(args, cwd=self.root, env=self.env, capture_output=True, timeout=30)

    def run_writer(self):
        self.github_output.write_text('', encoding='ascii')
        stream = StringIO()
        with patch.dict(os.environ, self.env, clear=True):
            result = summary.ValidationRunner(stream=stream).run(
                unittest.TestSuite([WriterFixture('passing_case')]))
        return result, stream.getvalue()

    def assert_original_exit(self, succeeded):
        original, wrapped = self.cli('unittest'), self.cli()
        self.assertEqual(wrapped.returncode, original.returncode, wrapped.stderr)
        if succeeded is not None:
            self.assertEqual(original.returncode == 0, succeeded, original.stderr)
        self.assertEqual(wrapped.stdout, original.stdout)
        elapsed = rb'(Ran \d+ tests? in )\d+\.\d+s'
        self.assertEqual(re.sub(elapsed, rb'\1<TIME>', wrapped.stderr),
                         re.sub(elapsed, rb'\1<TIME>', original.stderr))
        self.assertEqual(self.github_output.read_text(encoding='ascii'),
                         'summary_written=true\n' if self.output.exists() else '')

    def test_only_validated_identity_and_method_outcomes_are_written(self):
        self.write_tests('raise RuntimeError("must not be discovered")', name='unselected.py')
        self.write_tests('''
            import os, sys, unittest
            class Case(unittest.TestCase):
                def id(self):
                    return 'fake.Path.looking_like_a_valid_id'
                def test_success(self):
                    print(os.environ['ENGINE_MODEL_DIR'])
                    print('synthetic-stderr', file=sys.stderr)
                def test_failure(self):
                    self.fail('synthetic-private-failure')
                def test_error(self):
                    raise RuntimeError('/synthetic/private/path')
                @unittest.skip('synthetic-private-reason')
                def test_skipped(self): pass
                @unittest.expectedFailure
                def test_expected(self): self.fail('synthetic-private-expected')
                @unittest.expectedFailure
                def test_unexpected(self): pass
                def test_subtest_failure(self):
                    with self.subTest(value='synthetic-private-subtest'):
                        self.fail('synthetic-private-subtest-failure')
                    with self.subTest(value='synthetic-private-skip-value'):
                        self.skipTest('synthetic-skip-after-failure')
                def test_subtest_only_skip(self):
                    with self.subTest(value='synthetic-private-passing-subtest'): pass
                    with self.subTest(value='synthetic-private-skipped-subtest'):
                        self.skipTest('synthetic-skip')
        ''')
        self.assert_original_exit(False)
        self.assertEqual(list(self.runner_temp.iterdir()), [self.output])
        self.assertEqual(json.loads(self.output.read_bytes()), {
            'schema_version': 1, 'run_id': 987654321, 'attempt': 2, 'sha': 'a' * 40,
            'cases': {f'test_cases.Case.test_{name}': outcome for name, outcome in {
                'success': 'success', 'failure': 'failure', 'error': 'failure',
                'skipped': 'skipped', 'expected': 'expected_failure',
                'unexpected': 'unexpected_success', 'subtest_failure': 'failure',
                'subtest_only_skip': 'unknown',
            }.items()},
        })

    def test_invalid_or_absent_identity_or_destination_does_not_change_success(self):
        for key, value in (
            ('KOTOHA_GITHUB_RUN_ID', None), ('KOTOHA_GITHUB_RUN_ID', '9' * 21),
            ('KOTOHA_GITHUB_RUN_ID', '01'), ('KOTOHA_GITHUB_RUN_ATTEMPT', '0'),
            ('KOTOHA_GITHUB_RUN_ATTEMPT', '2\n'), ('KOTOHA_GITHUB_SHA', 'A' * 40),
            ('KOTOHA_GITHUB_SHA', 'a' * 41), ('RUNNER_TEMP', None),
            ('RUNNER_TEMP', 'runner temp'), ('RUNNER_TEMP', str(self.root / 'nonexistent')),
        ):
            with self.subTest(key=key, value=value), patch.dict(self.env):
                if value is None:
                    del self.env[key]
                else:
                    self.env[key] = value
                result, _ = self.run_writer()
                self.assertTrue(result.wasSuccessful())
                self.assertEqual(list(self.runner_temp.iterdir()), [])
                self.assertEqual(self.github_output.read_text(encoding='ascii'), '')
        self.write_tests(PASS)
        self.env.update(KOTOHA_GITHUB_RUN_ID='9' * 20, KOTOHA_GITHUB_SHA='b' * 64)
        self.assert_original_exit(True)
        data = json.loads(self.output.read_bytes())
        self.assertEqual((data['run_id'], data['sha']), (int('9' * 20), 'b' * 64))

    def test_no_file_for_discovery_or_result_gaps_even_when_unittest_passes(self):
        for succeeded, source in (
            (None, ''),  # unittest's empty-discovery exit code depends on Python version.
            (False, 'raise ImportError("synthetic discovery failure")'),
            (True, PASS + '    def test_非ascii(self): pass\n'),
            (True, PASS + 'Case.test_alias = Case.test_pass\n'),
            (True, PASS + '\ndef load_tests(loader, tests, pattern):\n'
             '    return unittest.TestSuite([tests, loader.loadTestsFromTestCase(Case)])\n'),
            (True, PASS + '    def run(self, result):\n'
             '        result.startTest(self)\n        result.stopTest(self)\n'),
            (True, PASS + '    @classmethod\n    def setUpClass(cls):\n'
             '        raise unittest.SkipTest("synthetic class skip")\n'),
            (False, PASS + '    @classmethod\n    def tearDownClass(cls):\n'
             '        raise RuntimeError("synthetic fixture failure after all methods ran")\n'),
        ):
            with self.subTest(source=source):
                self.write_tests(source)
                self.output.write_text('stale', encoding='ascii')
                self.assert_original_exit(succeeded)
                self.assertEqual(list(self.runner_temp.iterdir()), [])

    def test_case_count_and_serialized_byte_bounds_reject_instead_of_truncating(self):
        for count, padding, written in (
            (summary.MAX_CASES, '', True),
            (summary.MAX_CASES + 1, '', False),
            (summary.MAX_CASES, 'x' * 140, False),
            (1, 'x' * summary.MAX_ID_CHARS, False),
        ):
            with self.subTest(count=count, padding=len(padding)):
                self.write_tests('import unittest\nclass Case(unittest.TestCase):\n' + ''.join(
                    f'    def test_{index}_{padding}(self): pass\n' for index in range(count)))
                self.assertEqual(self.cli().returncode, 0)
                if written:
                    raw = self.output.read_bytes()
                    self.assertLessEqual(len(raw), summary.MAX_BYTES)
                    self.assertEqual(len(json.loads(raw)['cases']), count)
                else:
                    self.assertEqual(list(self.runner_temp.iterdir()), [])

    def test_serialization_and_atomic_replace_failures_are_silent_and_non_gating(self):
        for target, error in (('json.dumps', ValueError), ('os.replace', OSError)):
            with (self.subTest(target=target),
                  patch(f'validation_summary.{target}', side_effect=error('synthetic private data')) as fail):
                result, log = self.run_writer()
                fail.assert_called_once()
                self.assertTrue(result.wasSuccessful())
                self.assertEqual(result.testsRun, 1)
                self.assertNotIn('synthetic private data', log)
                self.assertEqual(list(self.runner_temp.iterdir()), [])
                self.assertEqual(self.github_output.read_text(encoding='ascii'), '')

    def test_workflow_powershell_gate_runs_python_and_keeps_its_exit_status(self):
        pwsh = shutil.which('pwsh')
        if pwsh is None:
            if os.name == 'nt':
                self.fail('pwsh is required to test the validation gate on Windows')
            self.skipTest('pwsh is not installed; Windows validation gate runtime was not tested')
        script = self.root / 'validation.ps1'
        script.write_text("$ErrorActionPreference = 'stop'\n" +
                          dedent(validation_step().split('\nrun: |\n', 1)[1]), encoding='utf-8')
        github_env = self.root / 'github-env'
        self.env['GITHUB_ENV'] = str(github_env)
        self.env['PATH'] = os.pathsep.join((str(Path(sys.executable).parent), self.env['PATH']))
        for failed, summary_expected in ((False, True), (True, True), (True, False)):
            with self.subTest(failed=failed, summary_expected=summary_expected):
                if not summary_expected:
                    del self.env['KOTOHA_GITHUB_SHA']
                self.write_tests(PASS if not failed else PASS.replace(': pass', ': self.fail()'))
                result = self.command([pwsh, '-NoProfile', '-NonInteractive', '-File', str(script)])
                self.assertEqual(result.returncode, int(failed), result.stderr)
                self.assertEqual(self.output.exists(), summary_expected)
                self.assertEqual(self.github_output.read_text(encoding='ascii'),
                                 'summary_written=true\n' if summary_expected else '')
        self.assertEqual(github_env.read_text(encoding='utf-8').splitlines(),
                         [f'ENGINE_MODEL_DIR={self.runner_temp}/kotoha-engine-model'] * 3)


class WriterFixture(unittest.TestCase):
    def passing_case(self):
        pass


class ValidationSummaryWorkflowTests(unittest.TestCase):
    def test_workflow_uses_exact_discovery_and_a_separate_non_gating_upload(self):
        self.assertEqual(validation_step().rstrip(), dedent('''\
            shell: pwsh
            env:
              KOTOHA_GITHUB_RUN_ID: ${{ github.run_id }}
              KOTOHA_GITHUB_RUN_ATTEMPT: ${{ github.run_attempt }}
              KOTOHA_GITHUB_SHA: ${{ github.sha }}
            run: |
              "ENGINE_MODEL_DIR=$env:RUNNER_TEMP/kotoha-engine-model" >> $env:GITHUB_ENV
              python -m tools.engine_probe.validation_summary discover -s tools/engine_probe -p 'test_*.py' -v
              if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
        ''').rstrip())
        self.assertEqual(windows_job().rsplit('\n      - name: ', 1)[1].strip('\n'),
                         f'''Retain sanitized Windows validation testcase summary
        if: always() && steps.validation.outputs.summary_written == 'true'
        continue-on-error: true
        uses: actions/upload-artifact@ea165f8d65b6e75b540449e92b4886f43607fa02 # v4.6.2
        with:
          name: {summary.FILENAME.removesuffix('.json')}-${{{{ github.run_attempt }}}}
          path: ${{{{ runner.temp }}}}/{summary.FILENAME}
          if-no-files-found: warn
          retention-days: 7''')
