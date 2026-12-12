"""Bind selected Android build-archive members to Ninja objects and source reads."""
import hashlib
import io
import json
import os
import re
from pathlib import Path
import tempfile

from linker_contribution_audit import (
    AuditError, _MEMBER, _decode, _inventory, _map_identity, _query_inputs, _read,
)
from thin_archive_paths import is_build_member_path as _is_build_member, normalize_member_path


OUTPUT = 'android-build-member-sources.json'
VALIDATED_MAP_DIRECTORY = 'validated-linker-map'
SOURCE_HASH_SCOPE = (
    'primary compile-command source path; SHA-256 of file bytes at post-build capture time, '
    'not a compiler-time byte attestation'
)
UNITY_PROJECTION_SCOPE = (
    'CMake Unity direct source includes only: generated-build-relative wrapper and pinned-source-relative '
    'includes, SHA-256 of bytes at post-build capture time; not compiler-time attestation, header closure, '
    'per-file section survival, function retention, runtime use, or notice applicability'
)
DEPENDENCY_SCOPE = 'Ninja dependency records are not attributed per archive member'
MEMBER_HASH_SCOPE = (
    'thin archives store external object paths, not member bytes; hashes are from the matched build object '
    'at capture time, not link-time attestation'
)
_PATH_PART = re.compile(r'[A-Za-z0-9_.+-]+')
_FAILURE_CODES = {
    'archive_parse': frozenset({'unsupported_archive_format', 'malformed_archive', 'duplicate_member'}),
    'archive_selection': frozenset({'member_empty', 'member_missing'}),
    'archive_read': frozenset({'input_unavailable'}),
    'archive_identity': frozenset({'identity_mismatch'}),
    'ninja_query': frozenset({'query_invalid', 'unsupported_rule', 'invalid_object_path',
                              'ambiguous_object_match', 'object_missing'}),
    'source_join': frozenset({'object_unavailable', 'source_binding_missing',
                              'unsupported_source_path', 'member_object_digest_mismatch'}),
    'unity_projection': frozenset({'unsupported_wrapper', 'include_syntax_invalid',
                                   'include_outside_source', 'include_path_invalid',
                                   'include_suffix_unsupported', 'duplicate_include',
                                   'input_unavailable', 'wrapper_digest_mismatch'}),
    'input_validation': frozenset({'invalid_or_unavailable'}),
    'report_write': frozenset({'metadata_too_large', 'write_failure'}),
}


class CaptureFailure(AuditError):
    # Safe typed reason for a failed member/source evidence check.
    def __init__(self, stage, reason, message):
        if stage not in _FAILURE_CODES or reason not in _FAILURE_CODES[stage]:
            raise ValueError('unknown member-capture failure code')
        self.stage = stage
        self.reason = reason
        super().__init__(message)


def _capture_require(condition, stage, reason, message):
    if not condition:
        raise CaptureFailure(stage, reason, message)


_STATIC_RULE = re.compile(r'(?:C|CXX)_STATIC_LIBRARY_LINKER__\S+')


def _relative(path):
    return all(part not in ('.', '..') and _PATH_PART.fullmatch(part)
               for part in path.split('/'))


def _thin_member_name(raw, archive_path):
    try:
        name = raw.decode('ascii')
        return normalize_member_path(name, archive_path)
    except (UnicodeDecodeError, ValueError):
        raise CaptureFailure('archive_parse', 'unsupported_archive_format',
                             'unsupported build archive member name') from None


def _members(data, selected, archive_path, build_root, max_bytes):
    # Probe build archives are thin-only: regular GNU ar embeds duplicate
    # basenames ambiguously, while thin archives preserve distinct same-basename
    # object paths. NDK vendor archives stay excluded (never parsed here).
    # Thin members carry no bytes; references are normalized to the build root
    # before any object file is read.
    _capture_require(data.startswith(b'!<thin>\n'), 'archive_parse', 'unsupported_archive_format',
                     'unsupported build archive signature (thin only)')
    for entry in selected:
        _capture_require(isinstance(entry, str) and '/' in entry and _is_build_member(entry),
                         'archive_parse', 'unsupported_archive_format',
                         'unsupported build archive member name')
    names, hashes, seen = {}, {}, set()
    try:
        archive_relative = archive_path.relative_to(build_root).as_posix()
    except ValueError:
        raise CaptureFailure('archive_read', 'input_unavailable',
                             'unsupported build archive path') from None
    offset = 8
    symbol_table = long_names = False
    while offset < len(data):
        header = data[offset:offset + 60]
        _capture_require(len(header) == 60 and header[58:] == b'`\n',
                         'archive_parse', 'malformed_archive', 'malformed build archive header')
        name_field, size_field = header[:16].rstrip(b' '), header[48:58].rstrip(b' ')
        _capture_require(size_field.isdigit(), 'archive_parse', 'malformed_archive',
                         'malformed build archive member size')
        size = int(size_field)
        if name_field in (b'/', b'/SYM64/'):
            _capture_require(not symbol_table, 'archive_parse', 'malformed_archive',
                             'duplicate build archive symbol table')
            symbol_table = True
            start = offset + 60
            end = start + size
            offset = end + (end % 2)
            _capture_require(offset <= len(data) and (end == offset or data[end:offset] == b'\n'),
                             'archive_parse', 'malformed_archive',
                             'malformed build archive member extent')
            continue
        if name_field == b'//':
            _capture_require(not long_names, 'archive_parse', 'malformed_archive',
                             'duplicate build archive name table')
            long_names = True
            start = offset + 60
            end = start + size
            _capture_require(end <= len(data), 'archive_parse', 'malformed_archive',
                             'malformed build archive member extent')
            table_start = start
            cursor = start
            while cursor < end:
                if cursor + 1 == end and data[cursor:end] == b'\n':
                    break
                stop = data.find(b'/\n', cursor, end)
                _capture_require(stop != -1, 'archive_parse', 'malformed_archive',
                                 'malformed build archive name table')
                names[cursor - table_start] = _thin_member_name(data[cursor:stop], archive_relative)
                cursor = stop + 2
            offset = end + (end % 2)
            _capture_require(offset <= len(data) and (end == offset or data[end:offset] == b'\n'),
                             'archive_parse', 'malformed_archive',
                             'malformed build archive member extent')
            continue
        # Thin object reference: `/offset` into the `//` table, no embedded bytes.
        _capture_require(name_field.startswith(b'/'), 'archive_parse', 'unsupported_archive_format',
                         'unsupported build archive member name')
        index_raw = name_field[1:]
        _capture_require(index_raw.isdigit() and int(index_raw) in names,
                         'archive_parse', 'unsupported_archive_format',
                         'unsupported build archive name reference')
        member_path = names[int(index_raw)]
        _capture_require(offset + 60 <= len(data), 'archive_parse', 'malformed_archive',
                         'malformed build archive header')
        offset = offset + 60
        if member_path in seen and member_path in selected:
            _capture_require(False, 'archive_parse', 'duplicate_member',
                             'duplicate selected build archive member')
        seen.add(member_path)
        if member_path in selected:
            _capture_require(size > 0, 'archive_selection', 'member_empty',
                             'empty selected build archive member')
            candidate = build_root / member_path
            try:
                candidate.relative_to(build_root)
            except ValueError:
                raise CaptureFailure('archive_parse', 'malformed_archive',
                                     'malformed build archive member extent') from None
            _capture_require(not candidate.is_symlink(), 'archive_read', 'input_unavailable',
                             'build archive member is unavailable')
            try:
                resolved_candidate = candidate.resolve(strict=True)
            except (OSError, RuntimeError):
                raise CaptureFailure('archive_read', 'input_unavailable',
                                     'build archive member is unavailable') from None
            _capture_require(resolved_candidate == candidate, 'archive_read', 'input_unavailable',
                             'noncanonical build archive member path')
            try:
                member_bytes = _read(candidate, max_bytes)
            except (AuditError, OSError, ValueError):
                raise CaptureFailure('archive_read', 'input_unavailable',
                                     'build archive member is unavailable') from None
            _capture_require(len(member_bytes) == size and len(member_bytes) > 0,
                             'archive_parse', 'malformed_archive',
                             'malformed build archive member extent')
            hashes[member_path] = hashlib.sha256(member_bytes).hexdigest()
    _capture_require(hashes.keys() == selected, 'archive_selection', 'member_missing',
                     'selected build archive member is missing')
    return hashes


def _archive_objects(query, path, selected, build):
    # Thin-only: selected paths are canonical build-relative object paths.
    # Match exact Ninja inputs so duplicate basenames in distinct directories
    # stay distinct.
    # Reject absolute/drive/backslash/out-of-root/ambiguous/duplicate/symlink.
    try:
        rule, inputs = _query_inputs(query, path)
    except (AuditError, OSError, ValueError, TypeError):
        raise CaptureFailure('ninja_query', 'query_invalid', 'invalid build archive Ninja query') from None
    _capture_require(_STATIC_RULE.fullmatch(rule), 'ninja_query', 'unsupported_rule',
                     'unsupported build archive Ninja rule')
    for entry in selected:
        _capture_require(isinstance(entry, str) and '/' in entry and _is_build_member(entry),
                         'ninja_query', 'invalid_object_path',
                         'unsupported build archive object path')
    abs_to_entry = {}
    for entry in inputs:
        if entry.startswith(('|| ', '| ')):
            continue  # Not passed to the CMake archiver as objects.
        basename = entry.rsplit('/', 1)[-1]
        _capture_require(_relative(entry) and _MEMBER.fullmatch(basename),
                         'ninja_query', 'invalid_object_path', 'unsupported build archive object path')
        abs_obj = build / entry
        try:
            abs_obj.relative_to(build)
        except ValueError:
            raise CaptureFailure('ninja_query', 'invalid_object_path',
                                 'unsupported build archive object path') from None
        _capture_require(abs_obj not in abs_to_entry, 'ninja_query', 'ambiguous_object_match',
                         'ambiguous build archive object')
        abs_to_entry[abs_obj] = entry
    objects = {}
    for thin_path in selected:
        candidate_abs = build / thin_path
        try:
            candidate_abs.relative_to(build)
        except ValueError:
            raise CaptureFailure('ninja_query', 'invalid_object_path',
                                 'unsupported build archive object path') from None
        _capture_require(candidate_abs in abs_to_entry, 'ninja_query', 'object_missing',
                         'selected build archive object is missing from Ninja inputs')
        _capture_require(thin_path not in objects, 'ninja_query', 'ambiguous_object_match',
                         'ambiguous build archive object')
        objects[thin_path] = abs_to_entry[candidate_abs]
    _capture_require(set(objects.keys()) == set(selected), 'ninja_query', 'object_missing',
                     'selected build archive object is missing from Ninja inputs')
    return objects


# Recognize CMake's C/C++ Unity namespace but parse only its plain generated
# wrapper format (marker and literal absolute source includes, no injected code).
_UNITY_PATH = re.compile(r'(?:.*/)?CMakeFiles/[^/]+\.dir/Unity/unity_[^/]+_(?:c\.c|cxx\.cxx)')
_UNITY_NOLINT = b'/* NOLINTNEXTLINE(bugprone-suspicious-include,misc-include-cleaner) */\n'
_UNITY_INCLUDE = re.compile(rb'[ \t]*#[ \t]*include[ \t]+"([^"\\?\x00-\x1f\x7f]+)"[ \t]*')
_C_SOURCES = ('.c', '.cc', '.cpp', '.cxx')


def _unity_location(build, path):
    return path.is_relative_to(build) and 'Unity' in path.relative_to(build).parts[:-1]


def _source_projection(build, source, source_root, source_path, source_hash, aliases, read):
    wrapper = build / source_path
    stage = 'unity_projection'
    if source_root != 'generated' or not _unity_location(build, wrapper):
        _capture_require(not any(_unity_location(build, path) for path in aliases),
                         stage, 'unsupported_wrapper', 'noncanonical CMake Unity wrapper path')
        return {'kind': 'non_unity'}
    _capture_require(not aliases and _UNITY_PATH.fullmatch(source_path),
                     stage, 'unsupported_wrapper', 'unsupported CMake Unity wrapper path')
    data = read(wrapper)
    _capture_require(hashlib.sha256(data).hexdigest() == source_hash, stage, 'wrapper_digest_mismatch',
                     'CMake Unity wrapper changed since primary source capture')
    lines = io.BytesIO(data)
    _capture_require(lines.readline().rstrip(b'\n') == b'/* generated by CMake */',
                     stage, 'unsupported_wrapper', 'unsupported CMake Unity wrapper format')
    prefix = os.fsencode(source) + b'/'
    includes = {}
    for line in lines:
        if not line.strip(b' \t\n'):
            continue
        if line == _UNITY_NOLINT:
            line = lines.readline()
        match = _UNITY_INCLUDE.fullmatch(line.rstrip(b'\n'))
        _capture_require(match is not None, stage, 'include_syntax_invalid',
                         'unsupported CMake Unity include syntax')
        _capture_require(match[1].startswith(prefix), stage, 'include_outside_source',
                         'CMake Unity include is outside the pinned source root')
        path = os.fsdecode(match[1][len(prefix):])
        _capture_require(_relative(path), stage, 'include_path_invalid',
                         'unsafe CMake Unity source include path')
        _capture_require(Path(path).suffix.lower() in _C_SOURCES, stage, 'include_suffix_unsupported',
                         'CMake Unity include is not a supported source file')
        _capture_require(path not in includes, stage, 'duplicate_include',
                         'duplicate CMake Unity source include')
        includes[path] = hashlib.sha256(read(source / path)).hexdigest()
    _capture_require(includes, stage, 'unsupported_wrapper', 'CMake Unity wrapper has no source includes')
    return {
        'kind': 'cmake_unity_direct_includes',
        'wrapper': {'root': 'generated', 'path': source_path, 'sha256': source_hash},
        'included_source_root': 'source',
        'includes': [{'path': path, 'sha256': digest} for path, digest in includes.items()],
    }


def capture(build, source, object_sources, compiled, max_bytes, query):
    # Share the existing byte bound across the additional wrapper and source
    # reads. The primary source hashes and the report writer keep their bounds.
    remaining = max_bytes

    def read_projection(path):
        nonlocal remaining
        try:
            if path.resolve(strict=True) != path:
                raise ValueError('noncanonical projection input')
            data = _read(path, remaining)
        except (AuditError, OSError, ValueError, RuntimeError):
            raise CaptureFailure('unity_projection', 'input_unavailable',
                                 'CMake Unity input is noncanonical, unavailable or outside bounds') from None
        remaining -= len(data)
        return data

    normalized = build / VALIDATED_MAP_DIRECTORY
    try:
        map_id = _map_identity(
            _decode(_read(normalized / 'llama-simple.map.sha256.json', max_bytes)), max_bytes)
        inventory = _inventory(
            _decode(_read(normalized / 'llama-simple.map.archives.json', max_bytes)), map_id, max_bytes)
    except (AuditError, OSError, ValueError, KeyError, IndexError, TypeError):
        raise CaptureFailure('input_validation', 'invalid_or_unavailable',
                             'invalid or unavailable linker evidence') from None

    archives = []
    for (root, path), (identity, selected) in sorted(inventory.items()):
        if root != 'build':
            continue
        _capture_require(_relative(path), 'archive_read', 'input_unavailable',
                         'unsupported build archive path')
        archive = build / path
        try:
            resolved_archive = archive.resolve(strict=True)
        except (OSError, RuntimeError):
            raise CaptureFailure('archive_read', 'input_unavailable',
                                 'build archive is unavailable') from None
        _capture_require(resolved_archive == archive, 'archive_read', 'input_unavailable',
                         'noncanonical build archive path')
        try:
            data = _read(archive, max_bytes)
        except (AuditError, OSError, ValueError):
            raise CaptureFailure('archive_read', 'input_unavailable',
                                 'build archive is unavailable or outside bounds') from None
        _capture_require(len(data) == identity['size'] and
                         hashlib.sha256(data).hexdigest() == identity['sha256'],
                         'archive_identity', 'identity_mismatch', 'build archive identity mismatch')
        hashes = _members(data, selected, archive, build, max_bytes)
        del data
        try:
            query_output = query(path)
        except (OSError, ValueError, RuntimeError):
            raise CaptureFailure('ninja_query', 'query_invalid',
                                 'build archive Ninja query is unavailable') from None
        objects = _archive_objects(query_output, path, selected, build)
        members = []
        for name, object_path in sorted(objects.items()):
            obj = build / object_path
            candidate = build / name
            # Resolve once to reject symlinks and prove the build-relative
            # member path is the exact Ninja object path.
            _capture_require(not candidate.is_symlink(), 'source_join', 'object_unavailable',
                             'selected build object is unavailable')
            try:
                resolved_candidate = candidate.resolve(strict=True)
            except (OSError, RuntimeError):
                raise CaptureFailure('source_join', 'object_unavailable',
                                     'selected build object is unavailable') from None
            _capture_require(resolved_candidate == candidate, 'source_join', 'object_unavailable',
                             'noncanonical build archive object path')
            try:
                candidate.relative_to(build)
            except ValueError:
                raise CaptureFailure('source_join', 'object_unavailable',
                                     'selected build object is unavailable') from None
            _capture_require(candidate == obj, 'source_join', 'object_unavailable',
                             'selected build object is unavailable')
            source_key, aliases = object_sources.get(obj, (None, ()))
            _capture_require(isinstance(source_key, str) and source_key in compiled,
                             'source_join', 'source_binding_missing',
                             'selected build object is missing a compiled source')
            source_root, source_path = source_key.split('/', 1)
            _capture_require(source_root in ('source', 'generated', 'probe', 'ndk') and
                             _relative(source_path) and Path(source_path).suffix.lower() in
                             (*_C_SOURCES, '.s'),
                             'source_join', 'unsupported_source_path',
                             'unsupported compiled source path')
            try:
                object_hash = hashlib.sha256(_read(obj, max_bytes)).hexdigest()
            except (AuditError, OSError, ValueError):
                raise CaptureFailure('source_join', 'object_unavailable',
                                     'selected build object is unavailable or outside bounds') from None
            _capture_require(object_hash == hashes[name], 'source_join',
                             'member_object_digest_mismatch',
                             'build archive member and object digest mismatch')
            source_hash = compiled[source_key]
            projection = _source_projection(build, source, source_root, source_path, source_hash,
                                            aliases, read_projection)
            members.append(dict(member=name, member_sha256=hashes[name],
                                object_path=object_path, object_sha256=object_hash,
                                source_root=source_root, source_path=source_path,
                                source_sha256=source_hash, source_projection=projection))
        archives.append({**identity, 'members': members})
    _capture_require(archives, 'input_validation', 'invalid_or_unavailable',
                     'no selected build archives')
    return {
        'schema': 3,
        'source_hash_scope': SOURCE_HASH_SCOPE,
        'unity_projection_scope': UNITY_PROJECTION_SCOPE,
        'member_hash_scope': MEMBER_HASH_SCOPE,
        'dependency_scope': DEPENDENCY_SCOPE,
        'link_map': map_id,
        'archives': archives,
    }


def write_report(build, report, max_bytes):
    temporary = None
    try:
        with tempfile.NamedTemporaryFile('wb', dir=build, delete=False) as stream:
            temporary = Path(stream.name)
            size = 1  # Trailing newline.
            for chunk in json.JSONEncoder(sort_keys=True, separators=(',', ':')).iterencode(report):
                data = chunk.encode('ascii')
                size += len(data)
                _capture_require(size <= max_bytes, 'report_write', 'metadata_too_large',
                                 'build member metadata exceeds configured byte bound')
                stream.write(data)
            stream.write(bytes((10,)))
        os.replace(temporary, build / OUTPUT)
    except CaptureFailure:
        raise
    except OSError:
        raise CaptureFailure('report_write', 'write_failure',
                             'unable to write bounded build-member report') from None
    finally:
        if temporary is not None:
            temporary.unlink(missing_ok=True)


def write_failure_report(output, stage, reason):
    if stage not in _FAILURE_CODES or reason not in _FAILURE_CODES[stage]:
        raise ValueError('unknown member-capture failure code')
    report = {
        'schema_version': 1,
        'command_id': 'ninja_reads',
        'stage': stage,
        'reason': reason,
        'exit_code': 1,
        'raw_input_retained': False,
        'raw_output_retained': False,
    }
    payload = json.dumps(report, sort_keys=True, separators=(',', ':')).encode('ascii') + bytes((10,))
    if len(payload) > 1024 or output.exists() or output.is_symlink() or not output.parent.is_dir():
        raise OSError('bounded failure report cannot be written')
    temporary = None
    try:
        with tempfile.NamedTemporaryFile('wb', dir=output.parent, delete=False) as stream:
            temporary = Path(stream.name)
            stream.write(payload)
        os.replace(temporary, output)
    finally:
        if temporary is not None:
            temporary.unlink(missing_ok=True)
