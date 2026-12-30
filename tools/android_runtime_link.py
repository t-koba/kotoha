"""Record packaged Android ELF imports and bind the Kotoha runtime link."""
from collections import Counter, defaultdict
import hashlib
import json
import os
from pathlib import Path
import re
import selectors
import subprocess
import sys
import tempfile
import time

from tools.engine_probe.android_linkage import parse_needed
from tools.android_runtime_source_provenance import source_provenance


def _sha256(path):
    with path.open('rb') as stream:
        return hashlib.file_digest(stream, 'sha256').hexdigest()


def _git_blob_sha1(path):
    # Gitiles uses this object id for cross-reference; archive integrity stays SHA-256.
    digest = hashlib.sha1(usedforsecurity=False)
    size = path.stat().st_size
    digest.update(f'blob {size}\0'.encode('ascii'))
    with path.open('rb') as stream:
        for chunk in iter(lambda: stream.read(1024 * 1024), b''):
            digest.update(chunk)
    return digest.hexdigest()


# Bound archive indexes in memory; selected object bytes are streamed to a temporary file.
MAX_ARCHIVE_INDEX_BYTES = 4 * 1024 * 1024
MAX_ARCHIVE_MEMBER_BYTES = 128 * 1024 * 1024
_NDK_MEMBER_NAME = re.compile(r'[\w.+-]+\.o\Z', re.ASCII)


def _bounded_archiver_output(command: list[str], limit: int, sink=None):
    process = subprocess.Popen(
        command, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL,
    )
    assert process.stdout is not None
    total = 0
    captured = bytearray() if sink is None else None
    deadline = time.monotonic() + 30
    try:
        with selectors.DefaultSelector() as selector:
            selector.register(process.stdout, selectors.EVENT_READ)
            while True:
                remaining = deadline - time.monotonic()
                if remaining <= 0 or not selector.select(remaining):
                    raise subprocess.TimeoutExpired(command, 30)
                chunk = os.read(
                    process.stdout.fileno(), min(64 * 1024, limit + 1 - total),
                )
                if not chunk:
                    break
                total += len(chunk)
                if total > limit:
                    raise ValueError('LLVM archive output exceeds its bound')
                if sink is None:
                    captured.extend(chunk)
                else:
                    sink.write(chunk)
        if process.wait(timeout=max(0.001, deadline - time.monotonic())) != 0:
            raise ValueError('LLVM archive tool failed')
    except BaseException:
        if process.poll() is None:
            process.kill()
        process.wait()
        raise
    finally:
        process.stdout.close()
    return bytes(captured) if captured is not None else total


def _selected_member_bytes(archive_tool: Path, archive: Path, names: list[str]) -> list[dict]:
    selected = sorted(set(names))
    if not selected:
        return []
    if any(not _NDK_MEMBER_NAME.fullmatch(name) for name in selected):
        raise ValueError('invalid NDK archive member name')
    try:
        listing = _bounded_archiver_output(
            [str(archive_tool), 't', str(archive)], MAX_ARCHIVE_INDEX_BYTES,
        )
    except (OSError, subprocess.TimeoutExpired, ValueError):
        raise ValueError('cannot inspect NDK archive members') from None
    counts = Counter(listing.splitlines())
    records = []
    for name in selected:
        occurrences = counts[name.encode('ascii')]
        if occurrences == 0:
            raise ValueError('selected NDK archive member is missing')
        if occurrences > 1:
            records.append({
                'member': name, 'status': 'duplicate_name',
                'archive_occurrences': occurrences,
            })
            continue
        try:
            with tempfile.TemporaryFile(mode='w+b') as output:
                size = _bounded_archiver_output(
                    [str(archive_tool), 'p', str(archive), name],
                    MAX_ARCHIVE_MEMBER_BYTES, output,
                )
                if size <= 0:
                    raise ValueError('selected NDK archive member has invalid size')
                output.seek(0)
                digest = hashlib.file_digest(output, 'sha256').hexdigest()
        except (OSError, subprocess.TimeoutExpired, ValueError):
            raise ValueError('cannot read selected NDK archive member') from None
        records.append({
            'member': name, 'status': 'hashed', 'size_bytes': size, 'sha256': digest,
        })
    return records

def _section_id(kind: str, name: str) -> str:
    return hashlib.sha256(
        b'kotoha-android-runtime-section-v1\0' + kind.encode('ascii') +
        b'\0' + name.encode('utf-8')
    ).hexdigest()


def inspect_elf(path: Path) -> dict:
    try:
        result = subprocess.run(
            ['readelf', '-Wdn', str(path)], capture_output=True, timeout=30,
        )
    except (OSError, subprocess.TimeoutExpired):
        raise ValueError('cannot inspect packaged ELF') from None
    if result.returncode:
        raise ValueError('cannot inspect packaged ELF')
    ids = re.findall(rb'Build ID: ([0-9a-f]+)\b', result.stdout)
    if len(ids) > 1:
        raise ValueError('ambiguous packaged ELF build ID')
    try:
        needed = parse_needed(result.stdout.decode('utf-8'), allow_empty=True)
    except (UnicodeError, ValueError):
        raise ValueError('cannot inspect packaged ELF dependencies') from None
    return {
        'build_id': ids[0].decode('ascii') if ids else None,
        'dt_needed': needed,
    }


def _rows(path, header):
    with path.open(encoding='utf-8') as stream:
        if stream.readline().rstrip('\n') != header:
            raise ValueError('unexpected LLD report format')
        for line in stream:
            yield line.rstrip('\n').split('\t')


def _archives(directory, cwd, ndk, project, archive_tool):
    members = defaultdict(list)
    symbols = defaultdict(lambda: defaultdict(set))
    for reference, extracted, symbol in _rows(
            directory / 'extractions', 'reference\textracted\tsymbol'):
        match = re.fullmatch(r'(.+\.a)\(([\w.+-]+\.o)\)', extracted, re.ASCII)
        if not reference or not match:
            raise ValueError('invalid LLD archive extraction')
        members[match[1]].append(match[2])
        if symbol:
            symbols[match[1]][match[2]].add(symbol)

    records, project_extractions = [], {
        'symbols': {}, 'counts': {}, 'complete_archives': set(),
    }
    for total, count, raw in _rows(directory / 'archives', 'members\textracted\tarchive'):
        # LLD reports all extractions on the first occurrence of an archive.
        if not (count.isdecimal() and total.isdecimal()):
            raise ValueError('invalid LLD archive count')
        if count == '0':
            continue
        path = (cwd / raw).resolve(strict=True)
        names = sorted(members.pop(raw, []))
        selected_symbols = symbols.pop(raw, {})
        if (not path.is_file() or not re.fullmatch(r'[\w.+-]+\.a', path.name, re.ASCII)
                or not len(names) <= int(count) <= int(total) or int(count) <= 0):
            raise ValueError('invalid LLD archive statistics')
        if path.is_relative_to(ndk):
            origin = 'ndk'
        elif path.is_relative_to(project):
            origin = 'project_build'
            try:
                archive_relative = path.relative_to(cwd).as_posix()
            except ValueError:
                raise ValueError('project archive outside runtime build') from None
            for name in sorted(set(names)):
                key = (archive_relative, name)
                project_extractions['symbols'][key] = set(selected_symbols.get(name, set()))
                project_extractions['counts'][key] = names.count(name)
            if len(names) == int(count):
                project_extractions['complete_archives'].add(archive_relative)
        else:
            raise ValueError('archive outside runtime build and NDK')
        archive_record = {
            'origin': origin, 'archive': path.name, 'sha256': _sha256(path),
            'members': int(total), 'extracted': int(count), 'named_extractions': names,
        }
        if origin == 'ndk':
            archive_record.update({
                'ndk_path': path.relative_to(ndk).as_posix(),
                'git_blob_sha1': _git_blob_sha1(path),
                'selected_member_bytes': _selected_member_bytes(archive_tool, path, names),
            })
        records.append(archive_record)
    if members or symbols or not records:
        raise ValueError('unmatched or missing archive statistics')
    return records, project_extractions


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


def runtime_link(directory: Path, packaged_elf: dict, map_max_bytes: int) -> dict:
    inputs = (directory / 'inputs').read_text(encoding='utf-8').splitlines()
    if len(inputs) != 8 or not all(Path(line).is_absolute() for line in inputs):
        raise ValueError('incomplete CMake runtime link record')
    cwd, ndk, linked, cc, cxx = (Path(line).resolve(strict=True) for line in inputs[:5])
    map_path = Path(inputs[5])
    llama_source = Path(inputs[6]).resolve(strict=True)
    ninja = Path(inputs[7]).resolve(strict=True)
    if not ninja.is_file():
        raise ValueError('runtime Ninja tool is missing')
    if not llama_source.is_relative_to(cwd):
        raise ValueError('pinned llama.cpp source is outside the runtime build')
    if map_path.is_symlink() or not map_path.is_file():
        raise ValueError('runtime linker map is missing or not a regular file')
    if isinstance(map_max_bytes, bool) or not isinstance(map_max_bytes, int) or map_max_bytes <= 0:
        raise ValueError('invalid runtime linker map bound')
    if not all(tool.is_relative_to(ndk) and tool.is_file() for tool in (cc, cxx)):
        raise ValueError('compiler outside Android NDK or not a file')
    # clang++ normally resolves to the same driver as clang.
    drivers = {path: _sha256(path) for path in {cc, cxx}}
    if (not isinstance(packaged_elf, dict) or
            not re.fullmatch(r'[0-9a-f]+', str(packaged_elf.get('build_id')))):
        raise ValueError('missing or ambiguous runtime build ID')
    if packaged_elf != inspect_elf(linked):
        raise ValueError('packaged runtime does not match recorded link')
    archive_tool = (cc.parent / 'llvm-ar').resolve(strict=True)
    if not archive_tool.is_file() or not archive_tool.is_relative_to(ndk):
        raise ValueError('LLVM archive tool outside Android NDK or not a file')
    symbol_tool = (cc.parent / 'llvm-nm').resolve(strict=True)
    if not symbol_tool.is_file() or not symbol_tool.is_relative_to(ndk):
        raise ValueError('LLVM symbol tool outside Android NDK or not a file')
    revision, = re.findall(r'(?m)^Pkg\.Revision[ \t]*=[ \t]*([0-9.]+)[ \t]*$',
                           (ndk / 'source.properties').read_text(encoding='utf-8'))
    retained = _retained_sections(cwd, ndk, map_path, map_max_bytes)
    root = Path(__file__).resolve().parents[1]
    archive_records, extraction_evidence = _archives(directory, cwd, ndk, root, archive_tool)
    return {'ndk_revision': revision,
            'configured_clang_sha256': {'c': drivers[cc], 'cxx': drivers[cxx]},
            'configured_llvm_ar_sha256': _sha256(archive_tool),
            'configured_llvm_nm_sha256': _sha256(symbol_tool),
            'archives': archive_records,
            'retained_sections': retained,
            'source_provenance': source_provenance(
                cwd, directory, ndk, llama_source, root, ninja, symbol_tool,
                extraction_evidence, map_max_bytes)}
