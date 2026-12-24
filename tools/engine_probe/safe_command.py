"""Run one probe command while retaining only allowlisted failure categories."""
import argparse
from collections import deque
import json
import os
from pathlib import Path
import re
import signal
import subprocess
import sys
import tempfile


_CHUNK_BYTES = 16384
_MARKERS = {
    'adb_transport': (b'adb: error', b'device offline', b'no devices/emulators',
                      b'device unauthorized', b'device not found'),
    'cmake_error': (b'cmake error', b'configuring incomplete', b'could not find package'),
    'compiler_error': (b'fatal error:', b'undefined reference', b'error c'),
    'download_error': (b'failed to download', b'could not resolve',
                       b'connection refused', b'connection timed out', b'http error'),
    'emulator_error': (b'emulator: error', b'failed to start emulator', b'panic:'),
    'fixture_error': (b'sha256 mismatch', b'digest mismatch',
                      b'explicit per-invocation acceptance', b'license file'),
    'fixture_manifest_missing': (b'required pinned fixture manifest is missing',),
    'linker_error': (b'ld.lld:', b'linker command failed', b'undefined symbol'),
    'permission_error': (b'permission denied', b'access is denied'),
    'probe_validation_error': (b'fail:', b'validation failed'),
    'storage_error': (b'no space left on device', b'not enough space', b'disk full'),
}
_MAX_MARKER = max(map(len, (marker for markers in _MARKERS.values() for marker in markers)))


def _identifier(value):
    if not re.fullmatch(r'[a-z0-9][a-z0-9_-]{0,63}', value):
        raise argparse.ArgumentTypeError('must be a short lowercase identifier')
    return value


class Scanner:
    """Scan only a bounded prefix and rolling tail; never output raw bytes."""
    def __init__(self, max_bytes):
        self.max_bytes = max_bytes
        self.prefix_budget = (max_bytes + 1) // 2
        self.tail_budget = max_bytes - self.prefix_budget
        self.bytes_seen = 0
        self.bytes_scanned = 0
        self.categories = set()
        self.scan_tail = b''
        self.tail_chunks = deque()
        self.tail_size = 0
        self.compiler_state = 0
        self.compiler_suffix = b''
        self.compiler_suffix_index = 0

    def _scan(self, sample):
        if not sample:
            return
        searchable = (self.scan_tail + sample).lower()
        for category, markers in _MARKERS.items():
            if any(marker in searchable for marker in markers):
                self.categories.add(category)
        self._scan_compiler_location(sample)
        self.scan_tail = searchable[-(_MAX_MARKER - 1):]
        self.bytes_scanned += len(sample)

    def _scan_compiler_location(self, sample):
        """Recognize Clang's line/column error form with constant state."""
        # The states consume :<line>:<column>: error: without buffering paths
        # or imposing a limit on the decimal positions.
        colon, space, zero, nine = ord(':'), ord(' '), ord('0'), ord('9')
        for byte in sample.lower():
            state = self.compiler_state
            digit = zero <= byte <= nine
            if state == 0:
                if byte == colon:
                    self.compiler_state = 1
            elif state == 1:
                if digit:
                    self.compiler_state = 2
                elif byte != colon:
                    self.compiler_state = 0
            elif state == 2:
                if not digit:
                    self.compiler_state = 3 if byte == colon else 0
            elif state == 3:
                if digit:
                    self.compiler_state = 4
                else:
                    self.compiler_state = 1 if byte == colon else 0
            elif state == 4:
                if not digit:
                    self.compiler_state = 5 if byte == colon else 0
            elif state == 5:
                if byte == space:
                    self.compiler_state = 6
                else:
                    self.compiler_state = 1 if byte == colon else 0
            elif state == 6:
                if byte == ord('e'):
                    self.compiler_suffix = b'rror:'
                    self.compiler_suffix_index = 0
                    self.compiler_state = 7
                elif byte == ord('f'):
                    self.compiler_suffix = b'atal error:'
                    self.compiler_suffix_index = 0
                    self.compiler_state = 7
                else:
                    self.compiler_state = 1 if byte == colon else 0
            elif byte == self.compiler_suffix[self.compiler_suffix_index]:
                self.compiler_suffix_index += 1
                if self.compiler_suffix_index == len(self.compiler_suffix):
                    self.categories.add('compiler_error')
                    self.compiler_state = 0
                    self.compiler_suffix = b''
                    self.compiler_suffix_index = 0
            else:
                self.compiler_state = 1 if byte == colon else 0
                self.compiler_suffix = b''
                self.compiler_suffix_index = 0

    def _retain_tail(self, chunk):
        if not self.tail_budget:
            return
        self.tail_chunks.append(chunk)
        self.tail_size += len(chunk)
        excess = self.tail_size - self.tail_budget
        while excess > 0:
            first = self.tail_chunks[0]
            if len(first) <= excess:
                self.tail_chunks.popleft()
                self.tail_size -= len(first)
                excess -= len(first)
            else:
                self.tail_chunks[0] = first[excess:]
                self.tail_size -= excess
                excess = 0

    def feed(self, chunk):
        self.bytes_seen += len(chunk)
        remaining = self.prefix_budget - self.bytes_scanned
        prefix = chunk[:max(0, remaining)]
        self._scan(prefix)
        self._retain_tail(chunk[len(prefix):])

    def result(self, exit_code):
        if self.bytes_seen > self.max_bytes:
            self.scan_tail = b''
            self.compiler_state = 0
            self.compiler_suffix = b''
            self.compiler_suffix_index = 0
        for chunk in self.tail_chunks:
            self._scan(chunk)
        self.tail_chunks.clear()
        self.tail_size = 0
        self.scan_tail = b''
        categories = set(self.categories)
        if exit_code == 124:
            categories.add('timeout')
        elif exit_code == 137 or exit_code == -9:
            categories.add('terminated')
        if not categories:
            categories.add('no_output' if not self.bytes_seen else 'unclassified_output')
        return {
            'exit_code': exit_code,
            'bytes_seen': self.bytes_seen,
            'bytes_scanned': self.bytes_scanned,
            'scan_truncated': self.bytes_seen > self.bytes_scanned,
            'categories': sorted(categories),
            'raw_output_retained': False,
        }

    def discard(self):
        self.tail_chunks.clear()
        self.tail_size = 0
        self.scan_tail = b''
        self.compiler_state = 0
        self.compiler_suffix = b''
        self.compiler_suffix_index = 0
        self.categories.clear()


def write_report(output, report):
    output = Path(output)
    if output.exists() or output.is_symlink():
        raise OSError('diagnostic destination already exists')
    if not output.parent.is_dir():
        raise OSError('diagnostic directory is unavailable')
    payload = (json.dumps(report, sort_keys=True, indent=2) + '\n').encode('utf-8')
    if len(payload) > 4096:
        raise OSError('normalized diagnostic exceeds its fixed byte bound')
    temporary = None
    try:
        with tempfile.NamedTemporaryFile('wb', dir=output.parent,
                                         prefix='.probe-diagnostic-', delete=False) as stream:
            temporary = Path(stream.name)
            stream.write(payload)
            stream.flush()
            os.fsync(stream.fileno())
        os.replace(temporary, output)
    finally:
        if temporary is not None:
            temporary.unlink(missing_ok=True)


def positive_int(value):
    number = int(value)
    if number <= 0:
        raise argparse.ArgumentTypeError('must be positive')
    return number


def _terminate(process):
    if process.poll() is not None:
        return
    try:
        if os.name == 'nt':
            process.send_signal(signal.CTRL_BREAK_EVENT)
        else:
            os.killpg(process.pid, signal.SIGTERM)
    except (OSError, ValueError):
        process.terminate()
    try:
        process.wait(timeout=3)
    except subprocess.TimeoutExpired:
        try:
            if os.name == 'nt':
                process.kill()
            else:
                os.killpg(process.pid, signal.SIGKILL)
        except OSError:
            process.kill()
        process.wait()


def run(command, max_output_bytes, *, observer=None):
    """Stream pipe chunks to the scanner and an optional bounded-state observer."""
    scanner = Scanner(max_output_bytes)
    options = {'creationflags': subprocess.CREATE_NEW_PROCESS_GROUP} if os.name == 'nt' else {
        'start_new_session': True}
    try:
        process = subprocess.Popen(command, stdin=subprocess.DEVNULL,
                                   stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                                   bufsize=0, **options)
    except OSError:
        return 127, scanner, True
    try:
        with process.stdout:
            while chunk := process.stdout.read(_CHUNK_BYTES):
                scanner.feed(chunk)
                if observer is not None:
                    observer(chunk)
        status = process.wait()
    except BaseException:
        _terminate(process)
        raise
    if status < 0:
        status = 128 - status
    return status, scanner, False


def write_failure_report(output, stage, command_id, status, scanner, *, category=None):
    result = scanner.result(status)
    if category is not None:
        result['categories'] = [category]
    report = {'schema_version': 1, 'stage': stage, 'command_id': command_id, **result}
    try:
        write_report(output, report)
    except OSError:
        # Do not expose a path or tool output if evidence storage fails.
        pass
    return report


def install_interrupt_handler():
    def interrupt(*_):
        raise KeyboardInterrupt
    signal.signal(signal.SIGTERM, interrupt)


def main():
    install_interrupt_handler()
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--stage', required=True, type=_identifier)
    parser.add_argument('--command-id', required=True, type=_identifier)
    parser.add_argument('--output', required=True, type=Path)
    parser.add_argument('--max-output-bytes', required=True, type=positive_int)
    parser.add_argument('command', nargs=argparse.REMAINDER)
    args = parser.parse_args()
    command = args.command[1:] if args.command[:1] == ['--'] else args.command
    if not command:
        parser.error('a command after -- is required')
    if args.output.exists() or args.output.is_symlink():
        parser.error('diagnostic destination must not exist')
    if not args.output.parent.is_dir():
        parser.error('diagnostic directory is unavailable')
    status, scanner, start_failed = run(command, args.max_output_bytes)
    if status == 0:
        scanner.discard()
    else:
        report = write_failure_report(
            args.output, args.stage, args.command_id, status, scanner,
            category='process_start_failure' if start_failed else None)
        print('Probe failure categories: ' + ', '.join(report['categories']),
              file=sys.stderr)
    return status


if __name__ == '__main__':
    try:
        raise SystemExit(main())
    except KeyboardInterrupt:
        raise SystemExit(130)
