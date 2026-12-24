"""Failure metadata tests ensure no raw tool output reaches logs or artifacts."""
import json
import os
import signal
from pathlib import Path
import subprocess
import time
import sys
import tempfile
import unittest


SCRIPT = Path(__file__).with_name('safe_command.py')


class SafeCommandTest(unittest.TestCase):
    def run_probe(self, root, code, budget=32768):
        output = root / 'failure.json'
        result = subprocess.run([
            sys.executable, str(SCRIPT), '--stage', 'configure', '--command-id', 'cmake',
            '--output', str(output), '--max-output-bytes', str(budget), '--',
            sys.executable, '-c', code,
        ], capture_output=True, check=False)
        return result, output

    def assert_logged_categories(self, result, categories):
        expected = f'Probe failure categories: {categories}\n'.encode()
        self.assertEqual(result.stderr.replace(b'\r\n', b'\n'), expected)

    def test_failure_keeps_only_fixed_categories_and_status(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            secret = 'private/C:/agent/token=do-not-retain'
            result, output = self.run_probe(
                root, f"import sys; print('CMake Error: Could not find package at {secret}'); sys.exit(2)")
            self.assertEqual(result.returncode, 2)
            self.assertEqual(result.stdout, b'')
            self.assert_logged_categories(result, 'cmake_error')
            report_bytes = output.read_bytes()
            report = json.loads(report_bytes)
            self.assertEqual(report['categories'], ['cmake_error'])
            self.assertEqual(report['stage'], 'configure')
            self.assertEqual(report['command_id'], 'cmake')
            self.assertEqual(report['exit_code'], 2)
            self.assertFalse(report['raw_output_retained'])
            self.assertNotIn(secret.encode(), report_bytes)
            self.assertNotIn(b'CMake Error', report_bytes)

    def test_clang_location_error_is_classified_across_chunks_without_text(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            diagnostic = b'/private/agent/source.c:31:4: error: secret diagnostic'
            marker_offset = diagnostic.index(b':31:4: error:')
            prefix_length = 16384 - 4 - marker_offset
            output_bytes = b"x" * prefix_length + diagnostic
            code = f'import sys; sys.stdout.buffer.write({output_bytes!r}); sys.exit(1)'
            result, output = self.run_probe(root, code)

            self.assertEqual(result.returncode, 1)
            self.assertEqual(result.stdout, b"")
            self.assert_logged_categories(result, 'compiler_error')
            report_bytes = output.read_bytes()
            report = json.loads(report_bytes)
            self.assertEqual(report['categories'], ['compiler_error'])
            self.assertFalse(report['scan_truncated'])
            self.assertFalse(report['raw_output_retained'])
            self.assertNotIn(b'/private/agent', report_bytes)
            self.assertNotIn(b'secret diagnostic', report_bytes)

    def test_generic_tool_error_without_source_coordinates_is_not_compiler_error(self):
        with tempfile.TemporaryDirectory() as directory:
            result, output = self.run_probe(
                Path(directory), "import sys; print('build tool error: invalid option'); sys.exit(1)")

            self.assertEqual(result.returncode, 1)
            self.assert_logged_categories(result, 'unclassified_output')
            report = json.loads(output.read_text(encoding='utf-8'))
            self.assertNotIn('compiler_error', report['categories'])
            self.assertEqual(report['categories'], ['unclassified_output'])

    def test_scan_budget_is_bounded_and_timeout_is_typed(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            result, output = self.run_probe(
                root, "import sys; sys.stdout.buffer.write(b'x' * 10000 + b' CMake Error'); sys.exit(124)",
                budget=64)
            self.assertEqual(result.returncode, 124)
            report = json.loads(output.read_text(encoding='utf-8'))
            self.assertEqual(report['bytes_scanned'], 64)
            self.assertGreater(report['bytes_seen'], report['bytes_scanned'])
            self.assertTrue(report['scan_truncated'])
            self.assertIn('timeout', report['categories'])
            self.assertIn('cmake_error', report['categories'])

    def test_missing_fixture_manifest_has_fixed_safe_category(self):
        with tempfile.TemporaryDirectory() as directory:
            result, output = self.run_probe(
                Path(directory),
                "import sys; print('Required pinned fixture manifest is missing.', file=sys.stderr); sys.exit(1)")

            self.assertEqual(result.returncode, 1)
            self.assertEqual(result.stdout, b'')
            self.assert_logged_categories(result, 'fixture_manifest_missing')
            report = json.loads(output.read_text(encoding='utf-8'))
            self.assertEqual(report['categories'], ['fixture_manifest_missing'])
            self.assertFalse(report['raw_output_retained'])

    def test_success_discards_output_and_writes_no_report(self):
        with tempfile.TemporaryDirectory() as directory:
            result, output = self.run_probe(Path(directory), "print('CMake Error: not a failure')")
            self.assertEqual(result.returncode, 0)
            self.assertEqual(result.stdout, b'')
            self.assertEqual(result.stderr, b'')
            self.assertFalse(output.exists())

    def test_unavailable_command_does_not_retain_os_error_text(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            output = root / 'failure.json'
            result = subprocess.run([
                sys.executable, str(SCRIPT), '--stage', 'build', '--command-id', 'compiler',
                '--output', str(output), '--max-output-bytes', '128', '--',
                str(root / 'missing-private-tool'),
            ], capture_output=True, check=False)
            self.assertEqual(result.returncode, 127)
            report = output.read_text(encoding='utf-8')
            self.assertIn('process_start_failure', report)
            self.assertNotIn('missing-private-tool', report)

    def test_stale_destination_fails_before_running_command(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            output = root / 'failure.json'
            output.write_text('stale', encoding='utf-8')
            result = subprocess.run([
                sys.executable, str(SCRIPT), '--stage', 'build', '--command-id', 'cmake',
                '--output', str(output), '--max-output-bytes', '64', '--',
                sys.executable, '-c', 'raise SystemExit(0)',
            ], capture_output=True, check=False)
            self.assertEqual(result.returncode, 2)
            self.assertEqual(output.read_text(encoding='utf-8'), 'stale')
            self.assertNotIn(str(output), result.stderr.decode())

    @unittest.skipIf(os.name == 'nt', 'POSIX process-group termination')
    def test_interrupt_terminates_the_owned_child_group(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            pid_path = root / 'child.pid'
            output = root / 'failure.json'
            code = (f"import os,time; open({str(pid_path)!r}, 'w').write(str(os.getpid())); "
                    "print('private diagnostic', flush=True); time.sleep(30)")
            process = subprocess.Popen([
                sys.executable, str(SCRIPT), '--stage', 'build', '--command-id', 'compiler',
                '--output', str(output), '--max-output-bytes', '128', '--',
                sys.executable, '-c', code,
            ], stdout=subprocess.PIPE, stderr=subprocess.PIPE)
            try:
                deadline = time.monotonic() + 3
                while not pid_path.exists() and time.monotonic() < deadline:
                    time.sleep(0.01)
                self.assertTrue(pid_path.exists())
                child_pid = int(pid_path.read_text(encoding='utf-8'))
                process.send_signal(signal.SIGTERM)
                stdout, stderr = process.communicate(timeout=5)
                self.assertEqual(process.returncode, 130)
                self.assertEqual(stdout, b'')
                self.assertEqual(stderr, b'')
                with self.assertRaises(ProcessLookupError):
                    os.kill(child_pid, 0)
            finally:
                if process.poll() is None:
                    process.kill()
                    process.wait()


if __name__ == '__main__':
    unittest.main()
