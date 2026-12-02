"""Check strict, bounded capture using only synthetic subprocess output."""
import json
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest

from capture_configure_revision import RevisionObserver


SCRIPT = Path(__file__).with_name('capture_configure_revision.py')
REVISION = json.loads(SCRIPT.with_name('fixtures.json').read_text(encoding='utf-8'))['files'][0]['revision']
LABEL = b'-- ggml commit:'
LINE = LABEL + b' ' + REVISION.encode('ascii')
PRIVATE = b'/private/agent/secret-configure-output'


class ConfigureRevisionTest(unittest.TestCase):
    def run_capture(self, *command, budget=512):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        root = Path(temp.name)
        output, failure = root / 'revision.json', root / 'failure.json'
        result = subprocess.run([
            sys.executable, str(SCRIPT), '--output', str(output), '--failure-output', str(failure),
            '--max-output-bytes', str(budget), '--', *command,
        ], capture_output=True, check=False, timeout=10)
        self.assertEqual(result.stdout, b'')
        self.assertEqual(result.stderr, b'')
        return result.returncode, output, failure

    def assert_failure(self, result, status, category, size):
        code, output, failure = result
        self.assertEqual(code, status)
        self.assertEqual(list(output.parent.iterdir()), [failure])
        self.assertEqual(json.loads(failure.read_bytes()), {
            'schema_version': 1, 'stage': 'configure', 'command_id': 'cmake_configure',
            'exit_code': status, 'categories': [category], 'raw_output_retained': False,
            'bytes_seen': size, 'bytes_scanned': size, 'scan_truncated': False,
        })

    def test_observes_match_even_outside_failure_scan_budget(self):
        # Exercise the upstream two-space format and Windows CRLF. The status line
        # is outside both the scanner's prefix and its rolling tail.
        line = LABEL + b'  ' + REVISION.encode('ascii') + b'\r\n'
        status, output, _ = self.run_capture(
            sys.executable, '-c', f'import sys; sys.stderr.buffer.write({PRIVATE!r} * 1024 '
            f'+ b"\\r\\n" + {line!r} + {PRIVATE!r} * 1024)', budget=32)
        self.assertEqual(status, 0)
        self.assertEqual(list(output.parent.iterdir()), [output])
        self.assertEqual(json.loads(output.read_bytes()), {'ggml_configure_revision': REVISION})

    def test_status_line_can_split_at_every_byte_including_crlf(self):
        status_line = LINE + b'\r\n'
        for index in range(1, len(status_line)):
            with self.subTest(index=index):
                observer = RevisionObserver()
                observer.feed(PRIVATE + b'\n' + status_line[:index])
                observer.feed(status_line[index:] + PRIVATE)
                self.assertEqual(observer.result(), (REVISION, None))

    def test_long_line_cannot_hide_suffix_or_promote_embedded_status(self):
        padding = b'x' * 16384
        observer = RevisionObserver()
        observer.feed(padding)
        observer.feed(LINE + b'\n' + LINE)
        observer.feed(padding)
        observer.feed(b'\n')
        self.assertEqual(observer.result(), (None, 'ggml_configure_revision_malformed'))

    def test_rejects_missing_mismatched_duplicate_and_malformed_status(self):
        other = b'0' * 40 if REVISION != '0' * 40 else b'1' * 40
        for category, data in (
            ('missing', PRIVATE + b' ' + LINE + b'\n'),
            ('mismatch', LABEL + b' ' + other + b'\n' + PRIVATE),
            ('duplicate', LINE + b'\n' + LINE),
            ('duplicate', LINE + b'\n' + LABEL + b' ' + PRIVATE),
            ('malformed', LABEL + b' ' + b'A' * 40),
            ('malformed', LINE[:-1]),
            ('malformed', LINE + b' ' + PRIVATE),
        ):
            with self.subTest(category=category, data=data):
                result = self.run_capture(
                    sys.executable, '-c', f'import sys; sys.stdout.buffer.write({data!r})')
                self.assert_failure(result, 1, 'ggml_configure_revision_' + category, len(data))

    def test_command_failure_takes_precedence_over_status_observation(self):
        data = LINE + b'\nCMake Error: ' + PRIVATE
        result = self.run_capture(sys.executable, '-c',
                                  f'import sys; sys.stderr.buffer.write({data!r}); sys.exit(9)')
        self.assert_failure(result, 9, 'cmake_error', len(data))

    def test_command_start_failure_uses_safe_command_report(self):
        with tempfile.TemporaryDirectory() as directory:
            result = self.run_capture(str(Path(directory) / 'private-unavailable-cmake'))
        self.assert_failure(result, 127, 'process_start_failure', 0)
