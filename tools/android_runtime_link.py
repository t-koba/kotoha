"""Bind private LLD link evidence to a packaged Android ELF."""
from collections import defaultdict
import hashlib
import json
from pathlib import Path
import re
import subprocess
import sys

from tools.engine_probe.android_linkage import parse_needed


def _sha256(path):
    with path.open('rb') as stream:
        return hashlib.file_digest(stream, 'sha256').hexdigest()


def _section_id(kind: str, name: str) -> str:
    return hashlib.sha256(
        b'kotoha-android-runtime-section-v1\0' + kind.encode('ascii') +
        b'\0' + name.encode('utf-8')
    ).hexdigest()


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


def _retained_sections(build: Path, ndk: Path, map_path: Path, max_bytes: int) -> dict:
    output = build / 'validated-kotoha-runtime-link'
    tool = Path(__file__).resolve().parents[1] / 'tools' / 'engine_probe' / 'linker_map.py'
    try:
        result = subprocess.run(
            [sys.executable, str(tool), str(map_path), '--max-bytes', str(max_bytes),
             '--output-dir', str(output), '--build-root', str(build), '--ndk-root', str(ndk),
             '--map-name', 'kotoha-runtime'],
            cwd=Path(__file__).resolve().parents[1], capture_output=True, timeout=180,
            check=False,
        )
    except (OSError, subprocess.TimeoutExpired):
        raise ValueError('cannot validate runtime linker map') from None
    if result.returncode:
        raise ValueError('cannot validate runtime linker map')

    try:
        record = json.loads((output / 'kotoha-runtime.map.contributions.json').read_bytes())
        map_record = json.loads((output / 'kotoha-runtime.map.sha256.json').read_bytes())
    except (OSError, ValueError):
        raise ValueError('runtime linker map evidence is unavailable') from None
    if (not isinstance(record, dict) or record.get('schema') != 4 or
            not isinstance(record.get('archives'), list) or not record['archives'] or
            not isinstance(map_record, dict) or record.get('link_map') != map_record or
            set(map_record) != {'size', 'sha256'} or
            type(map_record['size']) is not int or map_record['size'] <= 0 or
            not re.fullmatch(r'[0-9a-f]{64}', str(map_record['sha256']))):
        raise ValueError('runtime linker map evidence is invalid')

    archives, member_count, contribution_count = [], 0, 0
    for archive in record['archives']:
        if (not isinstance(archive, dict) or archive.get('root') not in ('build', 'ndk') or
                not isinstance(archive.get('path'), str) or
                not re.fullmatch(r'[0-9a-f]{64}', str(archive.get('sha256'))) or
                not isinstance(archive.get('contributions'), list)):
            raise ValueError('runtime linker contribution evidence is invalid')
        members = {}
        for row in archive['contributions']:
            if (not isinstance(row, dict) or not isinstance(row.get('member'), str) or
                    not isinstance(row.get('input_section'), str) or
                    not isinstance(row.get('output_section'), str) or
                    type(row.get('size_bytes')) is not int or row['size_bytes'] < 0):
                raise ValueError('runtime linker contribution evidence is invalid')
            member = members.setdefault(row['member'], {
                'contributions': 0, 'retained_bytes': 0,
                'input_sections': set(), 'output_sections': set(),
            })
            member['contributions'] += 1
            member['retained_bytes'] += row['size_bytes']
            member['input_sections'].add(row['input_section'])
            member['output_sections'].add(row['output_section'])
        digest = str(archive['sha256'])
        entries = []
        for name, member in sorted(members.items()):
            identity = hashlib.sha256(
                b'kotoha-android-runtime-member-v1\0' + bytes.fromhex(digest) +
                b'\0' + name.encode('utf-8')
            ).hexdigest()
            entries.append({
                'member_id': identity,
                'contributions': member['contributions'],
                'retained_bytes': member['retained_bytes'],
                'input_section_ids': sorted(_section_id('input', section)
                                            for section in member['input_sections']),
                'output_section_ids': sorted(_section_id('output', section)
                                             for section in member['output_sections']),
            })
        member_count += len(entries)
        contribution_count += len(archive['contributions'])
        archives.append({
            'origin': archive['root'], 'archive': Path(archive['path']).name,
            'archive_sha256': digest, 'members': entries,
        })
    archives.sort(key=lambda row: (row['origin'], row['archive'], row['archive_sha256']))
    return {
        'schema_version': 1,
        'scope': ('LLD input-section contributions from each retained archive member; direct objects are not itemized. '
                  'Section identities are domain-separated SHA-256 values, not raw section names.'),
        'map': {'size_bytes': map_record['size'], 'sha256': map_record['sha256']},
        'archive_count': len(archives), 'member_count': member_count,
        'contribution_count': contribution_count, 'archives': archives,
        'limitations': (
            'Member identities are name-level; duplicate names in one archive are combined. '
            'Raw section names, source paths, symbols and maps are omitted. This does not establish source/header '
            'origins, complete native dependency closure, license applicability or distribution rights.'
        ),
    }


def runtime_link(directory: Path, packaged: Path, map_max_bytes: int) -> dict:
    inputs = (directory / 'inputs').read_text(encoding='utf-8').splitlines()
    if len(inputs) != 6 or not all(Path(line).is_absolute() for line in inputs):
        raise ValueError('incomplete CMake runtime link record')
    cwd, ndk, linked, cc, cxx = (Path(line).resolve(strict=True) for line in inputs[:5])
    map_path = Path(inputs[5])
    if map_path.is_symlink() or not map_path.is_file():
        raise ValueError('runtime linker map is missing or not a regular file')
    if isinstance(map_max_bytes, bool) or not isinstance(map_max_bytes, int) or map_max_bytes <= 0:
        raise ValueError('invalid runtime linker map bound')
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
            'archives': _archives(directory, cwd, ndk, Path(__file__).resolve().parents[1]),
            'retained_sections': _retained_sections(cwd, ndk, map_path, map_max_bytes)}
