"""Bind selected Android build-archive members to Ninja objects and source reads."""
import hashlib
import json
import os
import re
from pathlib import Path
import tempfile

from linker_contribution_audit import (
    AuditError, _MEMBER, _decode, _inventory, _map_identity, _query_inputs, _read,
)


OUTPUT = 'android-build-member-sources.json'
SOURCE_HASH_SCOPE = (
    'primary compile-command source path; SHA-256 of file bytes at post-build capture time, '
    'not a compiler-time byte attestation'
)
DEPENDENCY_SCOPE = 'Ninja dependency records are not attributed per archive member'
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


def _member_name(raw):
    name = raw.decode('ascii', errors='replace')
    _capture_require(_MEMBER.fullmatch(name), 'archive_parse', 'unsupported_archive_format',
                     'unsupported build archive member name')
    return name


def _members(data, selected):
    # CMake/NDK writes regular GNU ar. Thin archives have no member bytes to
    # bind; BSD inline names and other variants are not supported here.
    _capture_require(data.startswith(b'!<arch>\n'), 'archive_parse', 'unsupported_archive_format',
                     'unsupported build archive signature')
    names, hashes, seen = {}, {}, set()
    offset = 8
    symbol_table = long_names = False
    view = memoryview(data)
    while offset < len(data):
        header = data[offset:offset + 60]
        _capture_require(len(header) == 60 and header[58:] == b'`\n',
                         'archive_parse', 'malformed_archive', 'malformed build archive header')
        name, size = header[:16].rstrip(b' '), header[48:58].rstrip(b' ')
        _capture_require(size.isdigit(), 'archive_parse', 'malformed_archive',
                         'malformed build archive member size')
        start = offset + 60
        end = start + int(size)
        offset = end + (end % 2)
        _capture_require(offset <= len(data) and (end == offset or data[end:offset] == b'\n'),
                         'archive_parse', 'malformed_archive', 'malformed build archive member extent')
        if name in (b'/', b'/SYM64/'):
            _capture_require(not symbol_table, 'archive_parse', 'malformed_archive',
                             'duplicate build archive symbol table')
            symbol_table = True
            continue
        if name == b'//':
            _capture_require(not long_names, 'archive_parse', 'malformed_archive',
                             'duplicate build archive name table')
            long_names = True
            table_start = start
            while start < end:
                if start + 1 == end and data[start:end] == b'\n':
                    break  # GNU ar may include padding in the table size.
                stop = data.find(b'/\n', start, end)
                _capture_require(stop != -1, 'archive_parse', 'malformed_archive',
                                 'malformed build archive name table')
                names[start - table_start] = _member_name(data[start:stop])
                start = stop + 2
            continue
        if name.startswith(b'/'):
            index = name[1:]
            _capture_require(index.isdigit() and int(index) in names,
                             'archive_parse', 'unsupported_archive_format',
                             'unsupported build archive name reference')
            name = names[int(index)]
        else:
            _capture_require(name.endswith(b'/'), 'archive_parse', 'unsupported_archive_format',
                             'unsupported build archive member name')
            name = _member_name(name[:-1])
        # The linker map identifies selected members by basename; duplicates
        # outside that set cannot affect this report, while selected duplicates
        # remain ambiguous and fail closed.
        if name in seen and name in selected:
            _capture_require(False, 'archive_parse', 'duplicate_member',
                             'duplicate selected build archive member')
        seen.add(name)
        if name in selected:
            _capture_require(end > start, 'archive_selection', 'member_empty',
                             'empty selected build archive member')
            hashes[name] = hashlib.sha256(view[start:end]).hexdigest()
    _capture_require(hashes.keys() == selected, 'archive_selection', 'member_missing',
                     'selected build archive member is missing')
    return hashes


def _archive_objects(query, path, selected):
    try:
        rule, inputs = _query_inputs(query, path)
    except (AuditError, OSError, ValueError, TypeError):
        raise CaptureFailure('ninja_query', 'query_invalid', 'invalid build archive Ninja query') from None
    _capture_require(_STATIC_RULE.fullmatch(rule), 'ninja_query', 'unsupported_rule',
                     'unsupported build archive Ninja rule')
    objects = {}
    for entry in inputs:
        if entry.startswith(('|| ', '| ')):
            continue  # Not passed to the CMake archiver as objects.
        name = entry.rsplit('/', 1)[-1]
        _capture_require(_relative(entry) and _MEMBER.fullmatch(name),
                         'ninja_query', 'invalid_object_path', 'unsupported build archive object path')
        if name in selected:
            _capture_require(name not in objects, 'ninja_query', 'ambiguous_object_match',
                             'ambiguous build archive object')
            objects[name] = entry
    _capture_require(objects.keys() == selected, 'ninja_query', 'object_missing',
                     'selected build archive object is missing from Ninja inputs')
    return objects


def capture(build, object_sources, compiled, max_bytes, query):
    normalized = build / 'validated-linker-map'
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
        hashes = _members(data, selected)
        del data
        try:
            query_output = query(path)
        except (OSError, ValueError, RuntimeError):
            raise CaptureFailure('ninja_query', 'query_invalid',
                                 'build archive Ninja query is unavailable') from None
        objects = _archive_objects(query_output, path, selected)
        members = []
        for name, object_path in sorted(objects.items()):
            obj = build / object_path
            try:
                resolved_object = obj.resolve(strict=True)
            except (OSError, RuntimeError):
                raise CaptureFailure('source_join', 'object_unavailable',
                                     'selected build object is unavailable') from None
            _capture_require(resolved_object == obj, 'source_join', 'object_unavailable',
                             'noncanonical build archive object path')
            source_key = object_sources.get(obj)
            _capture_require(isinstance(source_key, str) and source_key in compiled,
                             'source_join', 'source_binding_missing',
                             'selected build object is missing a compiled source')
            source_root, source_path = source_key.split('/', 1)
            _capture_require(source_root in ('source', 'generated', 'probe', 'ndk') and
                             _relative(source_path) and Path(source_path).suffix.lower() in
                             ('.c', '.cc', '.cpp', '.cxx', '.s'),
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
            members.append(dict(member=name, member_sha256=hashes[name],
                                object_path=object_path, object_sha256=object_hash,
                                source_root=source_root, source_path=source_path,
                                source_sha256=compiled[source_key]))
        archives.append({**identity, 'members': members})
    _capture_require(archives, 'input_validation', 'invalid_or_unavailable',
                     'no selected build archives')
    return {
        'schema': 1,
        'source_hash_scope': SOURCE_HASH_SCOPE,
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
