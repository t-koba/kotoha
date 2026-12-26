"""Validate Android LLD maps and publish bounded archive/section metadata."""
import argparse
import hashlib
import json
import os
from pathlib import Path
import re
import shutil
import stat
import tempfile

from thin_archive_paths import normalize_member_path


_ARCHIVE_MEMBER = re.compile(r'(?P<archive>[^()\r\n]*\.a)\((?P<member>[^)\r\n]+)\)')
_MAP_ROW = re.compile(r'^\s*\S+\s+\S+\s+\S+\s+\S+(?P<separator>\s+)(?P<rest>.*)$')
_INPUT_SECTION = re.compile(r'\s*:\s*\(([^)\r\n]+)\)')
_MAP_HEX = re.compile(r'(?:0[xX])?[0-9a-fA-F]+\Z')
_MAP_ALIGN = re.compile(r'[0-9]+\Z')
_SECTION_NAME = re.compile(r'[A-Za-z0-9_.$+-]+\Z')
_MEMBER_NAME = re.compile(r'[A-Za-z0-9][A-Za-z0-9_.+-]*\.o\Z')
_CHUNK_BYTES = 1024 * 1024


def _archive_hashes(path, include_git_blob):
    before = path.stat(follow_symlinks=False)
    if not stat.S_ISREG(before.st_mode):
        raise RuntimeError(f'not a regular archive file: {path.name}')
    flags = os.O_RDONLY | getattr(os, 'O_NOFOLLOW', 0)
    fd = os.open(path, flags)
    try:
        stream = os.fdopen(fd, 'rb')
    except BaseException:
        os.close(fd)
        raise
    digest = hashlib.sha256()
    git_blob = hashlib.sha1(usedforsecurity=False) if include_git_blob else None
    if git_blob is not None:
        git_blob.update(f'blob {before.st_size}\0'.encode('ascii'))
    observed = 0
    with stream:
        opened = os.fstat(stream.fileno())
        if (opened.st_dev, opened.st_ino) != (before.st_dev, before.st_ino):
            raise RuntimeError(f'archive changed while opening: {path.name}')
        while True:
            chunk = stream.read(_CHUNK_BYTES)
            if not chunk:
                break
            observed += len(chunk)
            digest.update(chunk)
            if git_blob is not None:
                git_blob.update(chunk)
        after = os.fstat(stream.fileno())
    if (observed != before.st_size or after.st_size != before.st_size or
            (before.st_dev, before.st_ino, before.st_mtime_ns) !=
            (after.st_dev, after.st_ino, after.st_mtime_ns)):
        raise RuntimeError(f'archive changed while hashing: {path.name}')
    return observed, digest.hexdigest(), git_blob.hexdigest() if git_blob is not None else None


def _archive_location(raw_path, build_root, ndk_root):
    supplied = Path(raw_path)
    if '..' in supplied.parts:
        raise RuntimeError('linker map archive path contains parent traversal')
    path = supplied if supplied.is_absolute() else build_root / supplied
    try:
        resolved = path.resolve(strict=True)
    except (OSError, RuntimeError) as exc:
        raise RuntimeError('linker map archive is missing') from None
    for root_name, root in (('build', build_root), ('ndk', ndk_root)):
        try:
            relative = resolved.relative_to(root)
        except ValueError:
            continue
        if not relative.parts:
            break
        return root_name, relative.as_posix()
    raise RuntimeError('linker map archive escapes configured roots')


def _validate_member(member, root_name, archive_path, line_number):
    if root_name == 'ndk':
        if not _MEMBER_NAME.fullmatch(member):
            raise RuntimeError(f'malformed archive member on map line {line_number}')
        return member
    if root_name == 'build':
        try:
            return normalize_member_path(member, archive_path)
        except ValueError:
            raise RuntimeError(f'malformed archive member on map line {line_number}') from None
    raise RuntimeError(f'malformed archive member on map line {line_number}')


def _map_integer(value, base, description, line_number):
    if not isinstance(value, str) or not value or len(value) > 18:
        raise RuntimeError(f'malformed {description} on map line {line_number}')
    try:
        result = int(value, base)
    except ValueError as exc:
        raise RuntimeError(f'malformed {description} on map line {line_number}') from exc
    if result < 0 or result > ((1 << 64) - 1):
        raise RuntimeError(f'out-of-range {description} on map line {line_number}')
    return result


def _range_position(start, end, value, size):
    contribution_end = value + size
    if value < start and contribution_end > end:
        return 'crosses'
    if value < start:
        return 'before'
    if value > end or contribution_end > end:
        return 'after'
    return 'within'


def _section_range_diagnostic(output_section, input_section, vma_position, lma_position):
    def label(value):
        safe = ''.join(
            char if char.isascii() and (char.isalnum() or char in '._$+-') else '?'
            for char in value[:32])
        return safe, len(value)

    output_name, output_length = label(output_section)
    input_name, input_length = label(input_section)
    return (f'output={output_name!r}[{output_length}], input={input_name!r}[{input_length}], '
            f'vma={vma_position}, lma={lma_position}')


def _input_section_diagnostic(tail):
    candidate = re.match(r'\s*:\s*\(([^)\r\n]*)\)', tail)
    if candidate is not None:
        name = candidate.group(1)
        safe_name = ''.join(
            char if char.isascii() and (char.isalnum() or char in '._$+-') else '?'
            for char in name[:64])
        trailing = tail[candidate.end():]
        return (f'candidate={safe_name!r}, name_length={len(name)}, '
                f'trailing_nonspace={bool(trailing.strip())}, trailing_length={len(trailing)}')
    shape = ''.join(
        ':' if char == ':' else
        '(' if char == '(' else
        ')' if char == ')' else
        ' ' if char.isspace() else
        char if char in '._$+-' else
        'A' if char.isascii() and char.isalpha() else
        '0' if char.isascii() and char.isdigit() else '?'
        for char in tail[:32])
    return f'shape={shape!r}, suffix_length={len(tail)}'


def _parse_contributions(stream, build_root, ndk_root, max_bytes):
    digest = hashlib.sha256()
    observed = 0
    contributions_by_archive = {}
    sections = []
    current_output_section = None
    for line_number, raw_line in enumerate(stream, 1):
        observed += len(raw_line)
        if observed > max_bytes:
            raise RuntimeError(f'linker map exceeds configured byte bound ({observed} > {max_bytes})')
        digest.update(raw_line)
        line = raw_line.decode('utf-8')
        row = _MAP_ROW.match(line)
        fields = line.split(None, 4) if row else []
        has_archive = '.a(' in line

        # LLD emits unindented output-section names, including non-dot ELF
        # identifiers; input and symbol rows are indented. Exclude its exact
        # textual column heading, but reject other malformed unindented rows
        # rather than letting later archive rows inherit stale section context.
        # Ignore CRLF when measuring indentation.
        header_rest = fields[-1].strip() if row and fields else ''
        header_parts = header_rest.split()
        tail_indent = len(row.group('separator').rstrip('\r\n')) if row else None
        lld_column_heading = (
            len(fields) == 5 and fields[:4] == ['VMA', 'LMA', 'Size', 'Align'] and
            header_parts == ['Out', 'In', 'Symbol']
        )
        section_like_header = (
            not has_archive and tail_indent is not None and tail_indent <= 1 and
            header_parts and ':(' not in header_rest and not lld_column_heading and
            ('=' not in header_rest or header_parts[0].startswith('.'))
        )
        header_candidate = section_like_header
        if header_candidate:
            if not row or len(fields) != 5:
                raise RuntimeError(f'unrecognized output section header on map line {line_number}')
            vma_value, lma_value, size_value, align_value, rest = fields
            output_section = rest.strip()
            if (len(header_parts) != 1 or output_section != header_parts[0] or
                    not _SECTION_NAME.fullmatch(output_section) or
                    not _MAP_HEX.fullmatch(vma_value) or
                    not _MAP_HEX.fullmatch(lma_value) or
                    not _MAP_HEX.fullmatch(size_value) or
                    not _MAP_ALIGN.fullmatch(align_value)):
                raise RuntimeError(f'malformed output section header on map line {line_number}')
            vma_start = _map_integer(vma_value, 16, 'output section VMA', line_number)
            lma_start = _map_integer(lma_value, 16, 'output section LMA', line_number)
            section_size = _map_integer(size_value, 16, 'output section size', line_number)
            _map_integer(align_value, 10, 'output section alignment', line_number)
            vma_end = vma_start + section_size
            lma_end = lma_start + section_size
            if vma_end > (1 << 64) or lma_end > (1 << 64):
                raise RuntimeError(f'output section range overflows on map line {line_number}')
            current_output_section = {
                'line': line_number,
                'name': output_section,
                'vma_start': vma_start,
                'vma_end': vma_end,
                'lma_start': lma_start,
                'lma_end': lma_end,
            }
            # Retain every parsed header so the audit can detect a row that
            # skips an intervening header; unused sections stay in the table.
            sections.append(current_output_section)

        if not has_archive:
            continue
        if not row or len(fields) != 5:
            raise RuntimeError(f'unrecognized archive row on map line {line_number}')
        if line.count('.a(') != 1:
            raise RuntimeError(f'ambiguous archive contribution on map line {line_number}')
        vma_value, lma_value, size_value, align_value, archive_text = fields
        archive_text = archive_text.strip()
        output_section = None
        columns = archive_text.split(None, 1)
        if (len(columns) == 2 and columns[0].startswith('.') and
                '.a(' in columns[1]):
            # Some LLD row forms repeat the output-section name before the
            # input archive. It must agree with the enclosing header below.
            if not _SECTION_NAME.fullmatch(columns[0]):
                raise RuntimeError(f'malformed explicit output section on map line {line_number}')
            output_section = columns[0]
            archive_text = columns[1]
        match = _ARCHIVE_MEMBER.match(archive_text)
        if match is None:
            raise RuntimeError(f'unrecognized archive row on map line {line_number}')
        raw_member = match.group('member')
        # Resolve the archive first so member rules stay scoped: NDK vendor
        # archives remain name-only, while build thin archives carry unique
        # relative object paths. Keep NDK excluded from thin handling.
        key = _archive_location(match.group('archive').strip(), build_root, ndk_root)
        member = _validate_member(raw_member, key[0], key[1], line_number)
        if not (_MAP_HEX.fullmatch(vma_value) and _MAP_HEX.fullmatch(lma_value) and
                _MAP_HEX.fullmatch(size_value) and _MAP_ALIGN.fullmatch(align_value)):
            raise RuntimeError(f'malformed archive contribution address/size/alignment on map line {line_number}')
        vma_number = _map_integer(vma_value, 16, 'VMA', line_number)
        lma_number = _map_integer(lma_value, 16, 'LMA', line_number)
        size_number = _map_integer(size_value, 16, 'contribution size', line_number)
        align_number = _map_integer(align_value, 10, 'alignment', line_number)
        tail = archive_text[match.end():]
        if not tail:
            raise RuntimeError(f'missing archive input section on map line {line_number}')
        section_match = _INPUT_SECTION.fullmatch(tail)
        if section_match is None or not _SECTION_NAME.fullmatch(section_match.group(1)):
            detail = _input_section_diagnostic(tail)
            raise RuntimeError(
                f'malformed archive input section on map line {line_number} ({detail})')
        input_section = section_match.group(1)
        section = current_output_section
        if section is None:
            raise RuntimeError(f'missing enclosing output section on map line {line_number}')
        if output_section is not None and output_section != section['name']:
            raise RuntimeError(f'explicit output section disagrees with enclosing section on map line {line_number}')
        vma_position = _range_position(
            section['vma_start'], section['vma_end'], vma_number, size_number)
        lma_position = _range_position(
            section['lma_start'], section['lma_end'], lma_number, size_number)
        if vma_position != 'within' or lma_position != 'within':
            detail = _section_range_diagnostic(
                section['name'], input_section, vma_position, lma_position)
            raise RuntimeError(
                f'archive contribution is outside enclosing output section range '
                f'on map line {line_number} ({detail})')
        contributions_by_archive.setdefault(key, []).append({
            'line': line_number,
            'section_line': section['line'],
            'member': member,
            'output_section': section['name'],
            'input_section': input_section,
            'vma': hex(vma_number),
            'lma': hex(lma_number),
            'size_bytes': size_number,
            'align_bytes': align_number,
        })
    if observed == 0:
        raise RuntimeError('linker map is empty')
    if not contributions_by_archive:
        raise RuntimeError('linker map contains no archive-member rows')
    return observed, digest.hexdigest(), contributions_by_archive, sections


def _archive_records(contributions_by_archive, sections, build_root, ndk_root, map_record):
    inventory = []
    mapped_archives = []
    for (root_name, relative), contributions in sorted(contributions_by_archive.items()):
        archive_path = (build_root if root_name == 'build' else ndk_root) / relative
        size, digest, git_blob_sha1 = _archive_hashes(archive_path.resolve(strict=True), root_name == 'ndk')
        identity = {'root': root_name, 'path': relative, 'size': size, 'sha256': digest}
        if git_blob_sha1 is not None:
            identity['git_blob_sha1'] = git_blob_sha1
        # Every archive row must map before it can appear in either artifact.
        members = sorted({contribution['member'] for contribution in contributions})
        inventory.append({**identity, 'members': members})
        mapped_archives.append({
            **identity,
            'counts': {'members': len(members), 'contributions': len(contributions)},
            'contributions': contributions,
        })
    return (
        {'schema': 2, 'link_map': map_record, 'archives': inventory},
        {
            'schema': 4,
            'scope': 'link-map input-section contributions for all selected build and NDK archives; '
                     'build thin-archive members identified by unique relative object paths, '
                     'NDK members by name only',
            'link_map': map_record,
            'output_sections': sections,
            'archives': mapped_archives,
        },
    )


def _write_contributions(path, record, max_bytes):
    size = 1  # Trailing newline.
    with path.open('wb') as stream:
        for chunk in json.JSONEncoder(sort_keys=True, indent=2).iterencode(record):
            data = chunk.encode('ascii')  # JSONEncoder escapes non-ASCII text by default.
            size += len(data)
            if size > max_bytes:
                raise RuntimeError('archive contribution metadata exceeds configured linker-map byte bound')
            stream.write(data)
        stream.write(b'\n')


def record(path, max_bytes, output_dir, build_root, ndk_root, map_name='llama-simple'):
    path = Path(path)
    output_dir = Path(output_dir)
    build_root = Path(build_root).resolve(strict=True)
    ndk_root = Path(ndk_root).resolve(strict=True)
    if (not build_root.is_dir() or not ndk_root.is_dir() or build_root == ndk_root or
            build_root in ndk_root.parents or ndk_root in build_root.parents):
        raise ValueError('build and NDK roots must be distinct, non-overlapping existing directories')
    if isinstance(max_bytes, bool) or not isinstance(max_bytes, int) or max_bytes <= 0:
        raise ValueError('map byte bound must be a positive integer')
    if not isinstance(map_name, str) or not re.fullmatch(r'[A-Za-z0-9][A-Za-z0-9_.+-]{0,63}', map_name):
        raise ValueError('map name is invalid')
    if path.is_symlink() or not path.is_file():
        raise RuntimeError('linker map is missing or not a regular file')
    map_parent = path.parent.resolve(strict=True)
    try:
        map_parent.relative_to(build_root)
    except ValueError as exc:
        raise ValueError('linker map must be inside the configured build root') from exc
    if map_parent != output_dir.parent.resolve(strict=True):
        raise ValueError('validated map directory must be beside the unvalidated map')
    if output_dir.exists() or output_dir.is_symlink():
        raise RuntimeError('validated map directory already exists')
    size = path.stat().st_size
    if size == 0:
        raise RuntimeError('linker map is empty')
    if size > max_bytes:
        raise RuntimeError(f'linker map exceeds configured byte bound ({size} > {max_bytes})')

    # Keep raw output and partially prepared evidence outside the workflow's
    # validated-map upload path. Publish the map, digest, inventory and contributions
    # together with one same-filesystem directory rename after every check.
    staging = Path(tempfile.mkdtemp(prefix='.linker-map-', dir=path.parent))
    try:
        staged_map = staging / f'{map_name}.map'
        os.replace(path, staged_map)
        before = staged_map.stat(follow_symlinks=False)
        if not stat.S_ISREG(before.st_mode):
            raise RuntimeError('linker map is not a regular file')

        with staged_map.open('rb') as stream:
            opened = os.fstat(stream.fileno())
            observed, map_sha256, contributions_by_archive, sections = _parse_contributions(
                stream, build_root, ndk_root, max_bytes)
            after = os.fstat(stream.fileno())
        if (observed != size or after.st_size != size or
                (before.st_dev, before.st_ino, before.st_mtime_ns) !=
                (opened.st_dev, opened.st_ino, opened.st_mtime_ns) or
                (opened.st_dev, opened.st_ino, opened.st_mtime_ns) !=
                (after.st_dev, after.st_ino, after.st_mtime_ns)):
            raise RuntimeError('linker map changed while being recorded')

        map_record = {'size': observed, 'sha256': map_sha256}
        archive_record, contribution_record = _archive_records(
            contributions_by_archive, sections, build_root, ndk_root, map_record)
        _write_contributions(staging / f'{map_name}.map.contributions.json', contribution_record, max_bytes)
        (staging / f'{map_name}.map.sha256.json').write_text(
            json.dumps(map_record, sort_keys=True) + '\n', encoding='utf-8')
        (staging / f'{map_name}.map.archives.json').write_text(
            json.dumps(archive_record, sort_keys=True, indent=2) + '\n', encoding='utf-8')
        os.rename(staging, output_dir)
        staging = None
        return map_record
    finally:
        if staging is not None:
            shutil.rmtree(staging)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('path', type=Path)
    parser.add_argument('--max-bytes', required=True, type=int)
    parser.add_argument('--output-dir', required=True, type=Path)
    parser.add_argument('--build-root', required=True, type=Path)
    parser.add_argument('--ndk-root', required=True, type=Path)
    parser.add_argument('--map-name', default='llama-simple')
    args = parser.parse_args()
    record(args.path, args.max_bytes, args.output_dir, args.build_root, args.ndk_root, args.map_name)


if __name__ == '__main__':
    main()
