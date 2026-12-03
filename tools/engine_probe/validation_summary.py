"""Run unittest unchanged and retain only complete, bounded testcase metadata."""
import inspect
import json
import os
from pathlib import Path
import re
import sys
import tempfile
from types import FunctionType
import unittest


FILENAME = 'windows-x64-engine-probe-validation-summary.json'
MAX_CASES = 512
MAX_BYTES = 64 * 1024
MAX_ID_CHARS = 256
IDENTIFIER = r'[A-Za-z_][A-Za-z_0-9]*'


def case_id(test):
    # Do not use test.id(), repr(), or a result label: these can contain data.
    cls = type(test)
    module, name, method = cls.__module__, cls.__name__, test._testMethodName
    parts = [*module.split('.'), name, method]
    if (not all(re.fullmatch(IDENTIFIER, part) for part in parts)
            or cls.__qualname__ != name or vars(sys.modules[module]).get(name) is not cls):
        raise ValueError
    function = inspect.getattr_static(cls, method)
    if type(function) is not FunctionType or function.__name__ != method:
        raise ValueError
    label = '.'.join(parts)
    if len(label) > MAX_ID_CHARS:
        raise ValueError
    return label


def discovered_cases(suite):
    cases, labels = {}, set()

    def visit(test):
        if type(test) is unittest.TestSuite:
            for child in test:
                visit(child)
        elif isinstance(test, unittest.TestCase) and len(cases) < MAX_CASES:
            label = case_id(test)
            if label in labels:
                raise ValueError
            labels.add(label)
            # Keep the object alive when unittest clears its suite as it runs.
            cases[id(test)] = (test, label)
        else:
            raise ValueError

    visit(suite)
    if not cases:
        raise ValueError
    return cases


class ValidationResult(unittest.TextTestResult):
    def __init__(self, *args, **kwargs):
        super().__init__(*args, **kwargs)
        self.started, self.stopped, self.succeeded = [], [], []

    @staticmethod
    def remember(records, test):
        if len(records) < MAX_CASES:
            records.append(id(test))

    def startTest(self, test):
        super().startTest(test)
        self.remember(self.started, test)

    def stopTest(self, test):
        super().stopTest(test)
        self.remember(self.stopped, test)

    def addSuccess(self, test):
        super().addSuccess(test)
        self.remember(self.succeeded, test)


def case_outcomes(cases, result):
    if (len(cases) != result.testsRun or any(
            len(records) != len(cases) or set(records) != cases.keys()
            for records in (result.started, result.stopped))):
        raise ValueError
    statuses = {key: set() for key in cases}
    for key in result.succeeded:
        if statuses[key]:
            raise ValueError
        statuses[key].add('success')
    groups = (
        ('failure', (test for test, _ in result.failures)),
        ('failure', (test for test, _ in result.errors)),
        ('skipped', (test for test, _ in result.skipped)),
        ('expected_failure', (test for test, _ in result.expectedFailures)),
        ('unexpected_success', iter(result.unexpectedSuccesses)),
    )
    for outcome, tests in groups:
        for test in tests:
            key = id(test)
            if key in statuses:
                statuses[key].add(outcome)
                continue
            # unittest subtests expose their parent case. Keep only that stable
            # method identity, never the subtest's repr or parameters.
            parent = getattr(test, 'test_case', None)
            parent_key = id(parent)
            if (outcome not in ('failure', 'skipped') or parent_key not in statuses
                    or cases[parent_key][0] is not parent):
                raise ValueError
            # A subtest failure fails its method. A subtest skip, without a
            # method verdict, says nothing about the other subtests.
            statuses[parent_key].add('failure' if outcome == 'failure' else 'unknown')

    outcomes = {}
    for key, found in statuses.items():
        if len(found) == 1:
            outcome, = found
        elif found and found <= {'failure', 'skipped', 'unknown'}:
            # Failures and skips can both occur (e.g. in a test and its cleanup).
            outcome = next(value for value in ('failure', 'skipped', 'unknown') if value in found)
        else:
            raise ValueError
        outcomes[cases[key][1]] = outcome
    return outcomes


def run_identity():
    run_id = os.environ.get('KOTOHA_GITHUB_RUN_ID', '')
    attempt = os.environ.get('KOTOHA_GITHUB_RUN_ATTEMPT', '')
    sha = os.environ.get('KOTOHA_GITHUB_SHA', '')
    if (not all(re.fullmatch(r'[1-9][0-9]{0,19}', value) for value in (run_id, attempt))
            or not re.fullmatch(r'(?:[0-9a-f]{40}|[0-9a-f]{64})', sha)):
        raise ValueError
    return {'run_id': int(run_id), 'attempt': int(attempt), 'sha': sha}


def mark_summary_written():
    destination = os.environ.get('GITHUB_OUTPUT')
    if destination is None:
        return  # Local runs have no Actions output channel.
    path = Path(destination)
    if not path.is_absolute():
        raise ValueError
    with path.open('a', encoding='ascii', newline='') as stream:
        stream.write('summary_written=true\n')


def write_summary(output, identity, outcomes):
    data = json.dumps({'schema_version': 1, **identity, 'cases': outcomes},
                      sort_keys=True, separators=(',', ':')).encode('ascii') + b'\n'
    if len(data) > MAX_BYTES:
        raise ValueError
    temporary = None
    try:
        with tempfile.NamedTemporaryFile(dir=output.parent, delete=False) as stream:
            temporary = Path(stream.name)
            if stream.write(data) != len(data):
                raise OSError
        os.replace(temporary, output)
        temporary = None
    finally:
        if temporary is not None:
            temporary.unlink(missing_ok=True)


class ValidationRunner(unittest.TextTestRunner):
    resultclass = ValidationResult

    def run(self, test):
        try:
            directory = Path(os.environ['RUNNER_TEMP'])
            if not directory.is_absolute():
                raise ValueError
            output = directory / FILENAME
            output.unlink(missing_ok=True)
            identity = run_identity()
            cases = discovered_cases(test)
        except Exception:
            cases = None  # Diagnostic only; unittest still runs the original suite.

        result = super().run(test)
        if cases is not None:
            try:
                write_summary(output, identity, case_outcomes(cases, result))
                mark_summary_written()
            except Exception:
                pass  # Never disclose reporting input/errors or change the suite's exit status.
        return result


if __name__ == '__main__':
    # Use unittest's CLI, including its version-specific exit code for empty suites.
    unittest.main(module=None, testRunner=ValidationRunner)
