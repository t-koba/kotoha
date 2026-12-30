"""Emit bounded ELF metadata from llvm-readelf output without storing raw text."""
import argparse
import hashlib
import json
import os
from pathlib import Path, PurePosixPath
import re
import stat
import sys
import tempfile


_NEEDED = re.compile(r'^\s*0x[0-9a-fA-F]+\s+\(NEEDED\)\s+Shared library: \[([^\]\r\n]+)\]\s*$')
_INTERPRETER = re.compile(r'\[Requesting program interpreter: ([^\]\r\n]+)\]')
_SONAME = re.compile(r'[A-Za-z0-9_.+-]+\.so(?:\.[0-9]+)*')


def parse_readelf(raw, max_bytes):
    if not isinstance(raw, bytes) or not raw or len(raw) > max_bytes:
        raise ValueError('readelf evidence is empty or exceeds its byte bound')
    try:
        text = raw.decode('utf-8', errors='strict')
    except UnicodeError as error:
        raise ValueError('readelf evidence is not UTF-8') from error
    if any(ord(char) < 32 and char not in '\t\r\n' for char in text):
        raise ValueError('readelf evidence contains control characters')
    if text.count('ELF Header:') != 1 or text.count('Program Headers:') != 1:
        raise ValueError('readelf ELF/program headers are missing or ambiguous')
    classes = re.findall(r'(?m)^\s*Class:\s*([^\s]+)\s*$', text)
    machines = re.findall(r'(?m)^\s*Machine:\s*(.*?)\s*$', text)
    if len(classes) != 1 or len(machines) != 1:
        raise ValueError('readelf class or machine is missing or ambiguous')
    if classes[0] not in ('ELF32', 'ELF64'):
        raise ValueError('readelf class is invalid')
    machine = machines[0]
    if not machine or len(machine) > 128 or not machine.isascii() or not machine.isprintable():
        raise ValueError('readelf machine field is invalid')
    interpreter_rows = [line for line in text.splitlines()
                        if 'Requesting program interpreter:' in line]
    interpreters = _INTERPRETER.findall(text)
    if len(interpreter_rows) != 1 or len(interpreters) != 1:
        raise ValueError('readelf interpreter is missing or ambiguous')
    interpreter = interpreters[0]
    path = PurePosixPath(interpreter)
    if (not interpreter.isascii() or not path.is_absolute() or '..' in path.parts
            or str(path) != interpreter or len(interpreter) > 512):
        raise ValueError('readelf interpreter path is invalid')
    return {
        'class': classes[0],
        'machine': machine,
        'interpreter': interpreter,
        'needed': parse_needed(text),
    }


def parse_needed(text, *, allow_empty=False):
    if text.count('Dynamic section at offset') != 1:
        raise ValueError('readelf dynamic section is missing or ambiguous')
    needed_lines = [line for line in text.splitlines()
                    if re.search(r'\(\s*NEEDED\b', line)]
    needed = []
    for line in needed_lines:
        match = _NEEDED.fullmatch(line)
        if not match or not _SONAME.fullmatch(match.group(1)):
            raise ValueError('readelf needed-library record is malformed')
        name = match.group(1)
        if len(name) > 255 or name in needed:
            raise ValueError('readelf needed-library identity is duplicate or too long')
        needed.append(name)
    if not needed and not allow_empty:
        raise ValueError('readelf has no needed-library evidence')
    return needed


def _write_report(output, report, max_bytes):
    payload = (json.dumps(report, sort_keys=True, indent=2) + '\n').encode('utf-8')
    if len(payload) > max_bytes:
        raise ValueError('normalized ELF evidence exceeds its byte bound')
    output = Path(output)
    if output.exists() or output.is_symlink():
        raise ValueError('normalized ELF evidence destination already exists')
    if not output.parent.is_dir():
        raise ValueError('normalized ELF evidence directory is unavailable')
    temporary = None
    try:
        with tempfile.NamedTemporaryFile('wb', dir=output.parent,
                                         prefix='.android-linkage-', delete=False) as stream:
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


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--executable', required=True, type=Path)
    parser.add_argument('--output', required=True, type=Path)
    parser.add_argument('--max-input-bytes', required=True, type=positive_int)
    parser.add_argument('--max-evidence-bytes', required=True, type=positive_int)
    args = parser.parse_args()
    raw = sys.stdin.buffer.read(args.max_input_bytes + 1)
    elf = parse_readelf(raw, args.max_input_bytes)
    info = args.executable.lstat()
    if not stat.S_ISREG(info.st_mode) or info.st_size <= 0:
        raise ValueError('executable identity is not a nonempty regular file')
    with args.executable.open('rb') as executable:
        digest = hashlib.file_digest(executable, 'sha256').hexdigest()
    _write_report(args.output, {
        'schema_version': 1,
        'source': 'llvm-readelf -h -l -d',
        'executable': {'size_bytes': info.st_size, 'sha256': digest},
        'elf': elf,
    }, args.max_evidence_bytes)


if __name__ == '__main__':
    try:
        main()
    except (OSError, ValueError, UnicodeError) as error:
        raise SystemExit('FAIL: ' + str(error)) from error
