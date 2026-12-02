"""Retain only the ggml revision emitted by a successful CMake configure."""
import argparse
import json
from pathlib import Path
import re

import safe_command


MANIFEST = Path(__file__).with_name('fixtures.json')
_LABEL = b'-- ggml commit:'
# Upstream currently pads this field with two spaces; also accept one space.
_VALUE = re.compile(rb' {1,2}([0-9a-f]{40})')
_LINE_LIMIT = len(_LABEL) + 2 + 40 + 1  # Include a possible CR before LF.
_MISSING = 'ggml_configure_revision_missing'
_DUPLICATE = 'ggml_configure_revision_duplicate'


class RevisionObserver:
    """Check anchored status lines without buffering unbounded configure text."""

    def __init__(self):
        self._line = bytearray()
        self._category = _MISSING
        self._revision = None

    def feed(self, chunk):
        start = 0
        while start < len(chunk) and self._category != _DUPLICATE:
            newline = chunk.find(b'\n', start)
            end = len(chunk) if newline == -1 else newline
            # Keep one overflow byte so a longer line can't match by truncation.
            self._line.extend(chunk[start:min(end, start + _LINE_LIMIT + 1 - len(self._line))])
            if newline == -1:
                break
            self._finish_line(terminated=True)
            start = newline + 1

    def _finish_line(self, *, terminated):
        if self._line.startswith(_LABEL):
            if self._category != _MISSING:
                self._revision = None
                self._category = _DUPLICATE
            else:
                if terminated and self._line.endswith(b'\r'):
                    self._line.pop()
                match = _VALUE.fullmatch(self._line, len(_LABEL))
                if match:
                    self._revision = match[1].decode('ascii')
                    self._category = None
                else:
                    self._category = 'ggml_configure_revision_malformed'
        self._line.clear()

    def result(self):
        self._finish_line(terminated=False)
        return self._revision, self._category


def expected_revision():
    manifest = json.loads(MANIFEST.read_text(encoding='utf-8'))
    revision = manifest['files'][0]['revision']
    if not isinstance(revision, str) or not re.fullmatch(r'[0-9a-f]{40}', revision):
        raise ValueError('invalid fixture revision')
    return revision


def record_revision(output, revision):
    try:
        expected = expected_revision()
    except (OSError, ValueError, TypeError, KeyError, IndexError):
        return 'fixture_error'
    if revision != expected:
        return 'ggml_configure_revision_mismatch'
    try:
        safe_command.write_report(output, {'ggml_configure_revision': revision})
    except OSError:
        return 'report_write_failure'
    return None


def main():
    safe_command.install_interrupt_handler()
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--output', required=True, type=Path)
    parser.add_argument('--failure-output', required=True, type=Path)
    parser.add_argument('--max-output-bytes', required=True, type=safe_command.positive_int)
    parser.add_argument('command', nargs=argparse.REMAINDER)
    args = parser.parse_args()
    command = args.command[1:] if args.command[:1] == ['--'] else args.command
    if not command:
        parser.error('a command after -- is required')
    try:
        if args.output.resolve() == args.failure_output.resolve():
            parser.error('report destinations must be distinct')
        for path in (args.output, args.failure_output):
            if path.exists() or path.is_symlink() or not path.parent.is_dir():
                parser.error('report destination must be new and its directory available')
    except (OSError, RuntimeError):
        parser.error('report destination is unavailable')

    observer = RevisionObserver()
    status, scanner, start_failed = safe_command.run(
        command, args.max_output_bytes, observer=observer.feed)
    category = 'process_start_failure' if start_failed else None
    if status == 0:
        revision, category = observer.result()
        if category is None:
            category = record_revision(args.output, revision)
        if category is None:
            scanner.discard()
            return 0
        status = 1
    safe_command.write_failure_report(args.failure_output, 'configure', 'cmake_configure',
                                      status, scanner, category=category)
    return status


if __name__ == '__main__':
    try:
        raise SystemExit(main())
    except KeyboardInterrupt:
        raise SystemExit(130)
