"""Audit normalized Android link evidence without reading the map or archives themselves."""
import argparse
import bisect
from collections import defaultdict
import hashlib
import json
import os
from pathlib import Path
import re
import stat

from thin_archive_paths import is_build_member_path as _is_build_member


_ADDRESS_SPACE = 1 << 64  # ELF64; a half-open range may end at this value.
_SCOPE = ('link-map input-section contributions for all selected build and NDK archives; '
          'build thin-archive members identified by unique relative object paths, '
          'NDK members by name only')
_SHA256 = re.compile(r'[0-9a-f]{64}')
_SHA1 = re.compile(r'[0-9a-f]{40}')
_ADDRESS = re.compile(r'0x(?:0|[1-9a-f][0-9a-f]{0,15})')
_SECTION = re.compile(r'[A-Za-z0-9_.$+-]+')
_MEMBER = re.compile(r'[A-Za-z0-9][A-Za-z0-9_.+-]*\.o')
_IDENTITY_FIELDS = {'root', 'path', 'size', 'sha256'}


class AuditError(ValueError):
    """A diagnostic safe to print: messages are fixed, never input text."""


def _require(condition, message):
    if not condition:
        raise AuditError(message)


def _fields(value, keys, message):
    _require(isinstance(value, dict) and value.keys() == keys, message)


def _integer(value, low, high=None):
    return type(value) is int and low <= value and (high is None or value <= high)


def _matches(pattern, value):
    return isinstance(value, str) and pattern.fullmatch(value) is not None


def _rows(value, message):
    _require(isinstance(value, list) and value, message)
    return value


def _read(path, max_bytes):
    # Refuse nonregular inputs and read only the checked file size plus one byte
    # to detect a grow between the size check and the read.
    try:
        _require(not path.is_symlink(), 'input is not a regular file')
        flags = os.O_RDONLY | getattr(os, 'O_NOFOLLOW', 0) | getattr(os, 'O_NONBLOCK', 0)
        with os.fdopen(os.open(path, flags), 'rb') as stream:
            before = os.fstat(stream.fileno())
            _require(stat.S_ISREG(before.st_mode), 'input is not a regular file')
            _require(before.st_size <= max_bytes, 'input exceeds configured byte bound')
            data = stream.read(before.st_size + 1)
            after = os.fstat(stream.fileno())
            _require(len(data) <= max_bytes, 'input exceeds configured byte bound')
            _require(len(data) == before.st_size and
                     (after.st_size, after.st_dev, after.st_ino, after.st_mtime_ns) ==
                     (before.st_size, before.st_dev, before.st_ino, before.st_mtime_ns),
                     'input changed during audit')
    except OSError:
        raise AuditError('cannot read normalized input') from None
    return data


def _unique_object(pairs):
    result = {}
    for name, value in pairs:
        _require(name not in result, 'duplicate JSON key')
        result[name] = value
    return result


def _reject_constant(_):
    raise AuditError('malformed JSON')


def _decode(data):
    try:
        return json.loads(data.decode('utf-8'), object_pairs_hook=_unique_object,
                          parse_constant=_reject_constant)
    except AuditError:
        raise
    except (ValueError, RecursionError):
        raise AuditError('malformed JSON') from None


def _map_identity(value, max_bytes):
    _fields(value, {'size', 'sha256'}, 'invalid link-map identity')
    _require(_integer(value['size'], 1), 'invalid link-map size')
    _require(value['size'] <= max_bytes, 'link-map size exceeds configured byte bound')
    _require(_matches(_SHA256, value['sha256']), 'invalid link-map digest')
    return value


def _relative_archive(path):
    return (isinstance(path, str) and path.endswith('.a') and path.isprintable() and
            path == path.strip() and '\\' not in path and not re.match(r'^[A-Za-z]:', path) and
            all(part not in ('', '.', '..') for part in path.split('/')))



def _require_members(root, members):
    if root == 'ndk':
        _require(all(_matches(_MEMBER, m) and '/' not in m for m in members),
                 'invalid member name')
    else:
        _require(all(_is_build_member(m) and '/' in m for m in members),
                 'invalid member name')


def _query_inputs(data, expected_target):
    try:
        target, rule, *entries = data.decode('utf-8').split('\n')
    except ValueError:
        raise AuditError('malformed link-inputs') from None
    _require(target == expected_target + ':' and re.fullmatch(r'  input: \S+', rule),
             'malformed link-inputs')
    inputs = []
    phase = 0
    for entry in entries[:-1]:
        if entry == '  validations:' and phase == 0:
            phase = 1
        elif entry == '  outputs:' and phase < 2:
            phase = 2
        else:
            path = entry[4:]
            _require(entry.startswith('    ') and path and path == path.strip() and
                     path.isprintable(), 'malformed link-inputs')
            if phase == 0:
                inputs.append(path)
    _require(entries and entries[-1] == '' and phase == 2, 'malformed link-inputs')
    return rule.removeprefix('  input: '), inputs


def _link_inputs(data):
    _, inputs = _query_inputs(data, 'bin/llama-simple')
    paths = (entry.removeprefix('| ') for entry in inputs if not entry.startswith('|| '))
    return {path for path in paths if _relative_archive(path)}


def _archive_identity(value, extra_fields):
    _require(isinstance(value, dict) and value.get('root') in ('build', 'ndk'),
             'invalid archive root')
    fields = _IDENTITY_FIELDS
    if value['root'] == 'ndk':
        fields = fields | {'git_blob_sha1'}
        _require(_matches(_SHA1, value.get('git_blob_sha1')), 'invalid NDK archive digest')
    _fields(value, fields | extra_fields, 'invalid archive fields')
    _require(_relative_archive(value['path']) and _integer(value['size'], 0) and
             _matches(_SHA256, value['sha256']), 'invalid archive identity')
    return (value['root'], value['path']), {key: value[key] for key in fields}


def _inventory(manifest, map_id, max_bytes):
    _fields(manifest, {'schema', 'link_map', 'archives'}, 'invalid archive inventory fields')
    _require(_integer(manifest['schema'], 2, 2), 'invalid archive inventory schema')
    _require(_map_identity(manifest['link_map'], max_bytes) == map_id, 'link-map identity mismatch')
    records = {}
    for archive in _rows(manifest['archives'], 'invalid archive inventory'):
        key, identity = _archive_identity(archive, {'members'})
        _require(key not in records, 'duplicate archive in inventory')
        members = _rows(archive['members'], 'invalid member inventory')
        _require_members(key[0], members)
        member_set = set(members)
        _require(len(members) == len(member_set), 'duplicate archive member')
        records[key] = identity, member_set
    return records


def _sections(table, map_size):
    sections = {}
    previous = None
    for section in _rows(table, 'invalid output section table'):
        _fields(section, {'line', 'name', 'vma_start', 'vma_end', 'lma_start', 'lma_end'},
                'invalid output section fields')
        line = section['line']
        _require(_integer(line, 1 if previous is None else previous + 1, map_size) and
                 _matches(_SECTION, section['name']), 'invalid output section identity')
        widths = []
        for axis in ('vma', 'lma'):
            start, end = section[f'{axis}_start'], section[f'{axis}_end']
            _require(_integer(start, 0, _ADDRESS_SPACE - 1) and _integer(end, start, _ADDRESS_SPACE),
                     'invalid output section bounds')
            widths.append(end - start)
        _require(widths[0] == widths[1] < _ADDRESS_SPACE, 'invalid output section size')
        if previous is not None:
            sections[previous] = sections[previous][0], line
        sections[line] = section, map_size + 1
        previous = line
    return sections


def _check_rows(rows, sections, lines, map_size, root='ndk'):
    members = defaultdict(lambda: dict(contributions=0, nonzero_contributions=0,
                                       output_sections=set()))
    previous = 0
    ordered = sorted(sections)
    for row in rows:
        _fields(row, {'line', 'section_line', 'member', 'output_section', 'input_section',
                      'vma', 'lma', 'size_bytes', 'align_bytes'}, 'invalid contribution fields')
        line, section_line = row['line'], row['section_line']
        _require(_integer(line, previous + 1, map_size) and line not in lines and line not in sections,
                 'invalid or duplicate contribution line')
        _require(_integer(section_line, 1, line - 1) and section_line in sections,
                 'invalid contribution section reference')
        section, next_section = sections[section_line]
        # The table retains every header, so the claimed header must be the
        # greatest section line below the contribution.
        predecessor = ordered[bisect.bisect_left(ordered, line) - 1]
        _require(section_line == predecessor and line < next_section and
                 row['output_section'] == section['name'],
                 'contribution does not match enclosing output section')
        if root == 'ndk':
            _require(_matches(_SECTION, row['input_section']) and _matches(_MEMBER, row['member'])
                     and '/' not in row['member'],
                     'invalid contribution section or member name')
        else:
            _require(_matches(_SECTION, row['input_section']) and _is_build_member(row['member'])
                     and '/' in row['member'],
                     'invalid contribution section or member name')
        size = row['size_bytes']
        _require(_integer(size, 0, _ADDRESS_SPACE - 1) and
                 _integer(row['align_bytes'], 0, _ADDRESS_SPACE - 1), 'invalid contribution size or alignment')
        for axis in ('vma', 'lma'):
            _require(_matches(_ADDRESS, row[axis]), 'invalid contribution address')
            start = int(row[axis], 16)
            _require(section[f'{axis}_start'] <= start and start + size <= section[f'{axis}_end'],
                     'contribution outside output section range')
        previous = line
        lines.add(line)
        member = members[row['member']]
        member['contributions'] += 1
        if size:
            member['nonzero_contributions'] += 1
            member['output_sections'].add(section['name'])
    return members


def audit(build, max_bytes):
    """Return a name-level summary and the exact normalized contribution file identity."""
    _require(_integer(max_bytes, 1), 'byte bound must be a positive integer')
    build = Path(build)
    prefix = build / 'validated-linker-map'
    map_id = _map_identity(_decode(_read(prefix / 'llama-simple.map.sha256.json', max_bytes)), max_bytes)
    inventory = _inventory(_decode(_read(prefix / 'llama-simple.map.archives.json', max_bytes)),
                           map_id, max_bytes)
    link_inputs = _link_inputs(_read(build / 'link-inputs.txt', max_bytes))
    data = _read(prefix / 'llama-simple.map.contributions.json', max_bytes)
    contribution_id = {'size': len(data), 'sha256': hashlib.sha256(data).hexdigest()}
    record = _decode(data)
    del data
    _fields(record, {'schema', 'scope', 'link_map', 'archives', 'output_sections'},
            'invalid contribution manifest fields')
    _require(_integer(record['schema'], 4, 4) and record['scope'] == _SCOPE,
             'invalid contribution schema or scope')
    _require(_map_identity(record['link_map'], max_bytes) == map_id, 'link-map identity mismatch')
    sections = _sections(record['output_sections'], map_id['size'])
    counts = dict(archives=0, build_archives=0, ndk_archives=0, members=0, contributions=0,
                  output_sections=len(sections))
    member_summary = []
    lines = set()
    for archive in _rows(record['archives'], 'invalid contribution archive inventory'):
        key, identity = _archive_identity(archive, {'counts', 'contributions'})
        expected = inventory.pop(key, None)
        _require(expected is not None and identity == expected[0], 'archive inventory or identity mismatch')
        root, path = key
        _require(root != 'build' or path in link_inputs, 'build archive missing from link-inputs')
        rows = _rows(archive['contributions'], 'invalid contribution rows')
        members = _check_rows(rows, sections, lines, map_id['size'], root)
        _require(members.keys() == expected[1], 'archive member coverage mismatch')
        declared = archive['counts']
        _fields(declared, {'members', 'contributions'}, 'invalid archive count fields')
        for name, count in (('members', len(members)), ('contributions', len(rows))):
            _require(_integer(declared[name], count, count), 'archive count mismatch')
            counts[name] += count
        counts['archives'] += 1
        counts[f'{root}_archives'] += 1
        member_summary.extend(
            dict(root=root, path=path, archive_size=identity['size'],
                 archive_sha256=identity['sha256'], member=name,
                 contributions=stats['contributions'],
                 nonzero_contributions=stats['nonzero_contributions'],
                 output_sections=sorted(stats['output_sections']))
            for name, stats in members.items()
        )
    _require(not inventory, 'archive inventory or identity mismatch')
    member_summary.sort(key=lambda member: (member['root'], member['path'], member['member']))
    return {'schema': 2, 'contributions': contribution_id, 'counts': counts, 'members': member_summary}


class _Parser(argparse.ArgumentParser):
    def error(self, message):
        raise SystemExit('Android linker contribution audit failed: invalid arguments')


def main():
    parser = _Parser(description=__doc__)
    parser.add_argument('build', type=Path)
    parser.add_argument('--max-bytes', required=True, type=int)
    args = parser.parse_args()
    try:
        summary = audit(args.build, args.max_bytes)
    except AuditError as exc:
        raise SystemExit(f'Android linker contribution audit failed: {exc}') from None
    print(json.dumps(summary, sort_keys=True, separators=(',', ':')))


if __name__ == '__main__':
    main()
