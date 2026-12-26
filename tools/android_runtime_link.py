"""Associate private LLD extraction records with a packaged Android ELF."""
from collections import defaultdict
import hashlib
from pathlib import Path
import re
import subprocess

from tools.engine_probe.android_linkage import parse_needed


def _sha256(path):
    with path.open('rb') as stream:
        return hashlib.file_digest(stream, 'sha256').hexdigest()


def _elf(path):
    result = subprocess.run(['readelf', '-Wdn', path], capture_output=True)
    if result.returncode:
        raise ValueError('cannot inspect runtime ELF')
    ids = re.findall(rb'Build ID: ([0-9a-f]+)\b', result.stdout)
    if len(ids) != 1:
        raise ValueError('missing or ambiguous runtime build ID')
    return {'build_id': ids[0].decode(), 'needed': parse_needed(result.stdout.decode())}


def _rows(path, header):
    with path.open(encoding='utf-8') as stream:
        if stream.readline().rstrip('\n') != header:
            raise ValueError('unexpected LLD report format')
        for line in stream:
            yield line.rstrip('\n').split('\t')


def _archives(directory, cwd, ndk, project):
    members = defaultdict(list)
    for _, extracted, _ in _rows(directory / 'extractions', 'reference\textracted\tsymbol'):
        match = re.fullmatch(r'(.+\.a)\(([\w.+-]+\.o)\)', extracted, re.ASCII)
        if not match:
            raise ValueError('invalid LLD archive extraction')
        members[match[1]].append(match[2])

    records = []
    for total, count, raw in _rows(directory / 'archives', 'members\textracted\tarchive'):
        # LLD reports all extractions on the first occurrence of an archive.
        if not (count.isdecimal() and total.isdecimal()):
            raise ValueError('invalid LLD archive count')
        if count == '0':
            continue
        path = (cwd / raw).resolve(strict=True)
        names = sorted(members.pop(raw, []))
        if (not path.is_file() or not re.fullmatch(r'[\w.+-]+\.a', path.name, re.ASCII)
                or not len(names) <= int(count) <= int(total) or int(count) <= 0):
            raise ValueError('invalid LLD archive statistics')
        if path.is_relative_to(ndk):
            origin = 'ndk'
        elif path.is_relative_to(project):
            origin = 'project_build'
        else:
            raise ValueError('archive outside runtime build and NDK')
        records.append({'origin': origin, 'archive': path.name, 'sha256': _sha256(path),
                        'members': int(total), 'extracted': int(count), 'named_extractions': names})
    if members or not records:
        raise ValueError('unmatched or missing archive statistics')
    return records


def runtime_link(directory: Path, packaged: Path) -> dict:
    inputs = (directory / 'inputs').read_text(encoding='utf-8').splitlines()
    if len(inputs) != 5 or not all(Path(line).is_absolute() for line in inputs):
        raise ValueError('incomplete CMake runtime link record')
    cwd, ndk, linked, cc, cxx = (Path(line).resolve(strict=True) for line in inputs)
    if not all(tool.is_relative_to(ndk) and tool.is_file() for tool in (cc, cxx)):
        raise ValueError('compiler outside Android NDK or not a file')
    # clang++ normally resolves to the same driver as clang.
    drivers = {path: _sha256(path) for path in {cc, cxx}}
    elf = _elf(packaged)
    if elf != _elf(linked):
        raise ValueError('packaged runtime does not match recorded link')
    revision, = re.findall(r'(?m)^Pkg\.Revision[ \t]*=[ \t]*([0-9.]+)[ \t]*$',
                           (ndk / 'source.properties').read_text(encoding='utf-8'))
    return {**elf, 'ndk_revision': revision,
            'configured_clang_sha256': {'c': drivers[cc], 'cxx': drivers[cxx]},
            'archives': _archives(directory, cwd, ndk, Path(__file__).resolve().parents[1])}
