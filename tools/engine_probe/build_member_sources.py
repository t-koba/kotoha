"""Bind selected Android build-archive members to Ninja objects and source reads."""
import hashlib
import json
import os
import re
from pathlib import Path
import tempfile

from linker_contribution_audit import (
    _MEMBER, _decode, _inventory, _map_identity, _query_inputs, _read, _require,
)


OUTPUT = 'android-build-member-sources.json'
SOURCE_HASH_SCOPE = (
    'primary compile-command source path; SHA-256 of file bytes at post-build capture time, '
    'not a compiler-time byte attestation'
)
DEPENDENCY_SCOPE = 'Ninja dependency records are not attributed per archive member'
_PATH_PART = re.compile(r'[A-Za-z0-9_.+-]+')
_STATIC_RULE = re.compile(r'(?:C|CXX)_STATIC_LIBRARY_LINKER__\S+')


def _relative(path):
    return all(part not in ('.', '..') and _PATH_PART.fullmatch(part)
               for part in path.split('/'))


def _member_name(raw):
    name = raw.decode('ascii', errors='replace')
    _require(_MEMBER.fullmatch(name), 'unsupported build archive member name')
    return name


def _members(data, selected):
    # CMake/NDK writes regular GNU ar. Thin archives have no member bytes to
    # bind; BSD inline names and other variants are not supported here.
    _require(data.startswith(b'!<arch>\n'), 'unsupported build archive signature')
    names, hashes, seen = {}, {}, set()
    offset = 8
    symbol_table = long_names = False
    view = memoryview(data)
    while offset < len(data):
        header = data[offset:offset + 60]
        _require(len(header) == 60 and header[58:] == b'`\n', 'malformed build archive header')
        name, size = header[:16].rstrip(b' '), header[48:58].rstrip(b' ')
        _require(size.isdigit(), 'malformed build archive member size')
        start = offset + 60
        end = start + int(size)
        offset = end + (end % 2)
        _require(offset <= len(data) and (end == offset or data[end:offset] == b'\n'),
                 'malformed build archive member extent')
        if name in (b'/', b'/SYM64/'):
            _require(not symbol_table, 'duplicate build archive symbol table')
            symbol_table = True
            continue
        if name == b'//':
            _require(not long_names, 'duplicate build archive name table')
            long_names = True
            table_start = start
            while start < end:
                if start + 1 == end and data[start:end] == b'\n':
                    break  # GNU ar may include padding in the table size.
                stop = data.find(b'/\n', start, end)
                _require(stop != -1, 'malformed build archive name table')
                names[start - table_start] = _member_name(data[start:stop])
                start = stop + 2
            continue
        if name.startswith(b'/'):
            index = name[1:]
            _require(index.isdigit() and int(index) in names, 'unsupported build archive name reference')
            name = names[int(index)]
        else:
            _require(name.endswith(b'/'), 'unsupported build archive member name')
            name = _member_name(name[:-1])
        _require(name not in seen, 'duplicate build archive member')
        seen.add(name)
        if name in selected:
            _require(end > start, 'empty selected build archive member')
            hashes[name] = hashlib.sha256(view[start:end]).hexdigest()
    _require(hashes.keys() == selected, 'selected build archive member is missing')
    return hashes


def _archive_objects(query, path, selected):
    rule, inputs = _query_inputs(query, path)
    _require(_STATIC_RULE.fullmatch(rule), 'unsupported build archive Ninja rule')
    objects = {}
    for entry in inputs:
        if entry.startswith(('|| ', '| ')):
            continue  # Not passed to the CMake archiver as objects.
        name = entry.rsplit('/', 1)[-1]
        _require(_relative(entry) and _MEMBER.fullmatch(name), 'unsupported build archive object path')
        if name in selected:
            _require(name not in objects, 'ambiguous build archive object')
            objects[name] = entry
    _require(objects.keys() == selected, 'selected build archive object is missing from Ninja inputs')
    return objects


def capture(build, object_sources, compiled, max_bytes, query):
    normalized = build / 'validated-linker-map'
    map_id = _map_identity(_decode(_read(normalized / 'llama-simple.map.sha256.json', max_bytes)),
                           max_bytes)
    inventory = _inventory(_decode(_read(normalized / 'llama-simple.map.archives.json', max_bytes)),
                           map_id, max_bytes)
    archives = []
    for (root, path), (identity, selected) in sorted(inventory.items()):
        if root != 'build':
            continue
        _require(_relative(path), 'unsupported build archive path')
        archive = build / path
        _require(archive.resolve(strict=True) == archive, 'noncanonical build archive path')
        data = _read(archive, max_bytes)
        _require(len(data) == identity['size'] and hashlib.sha256(data).hexdigest() == identity['sha256'],
                 'build archive identity mismatch')
        hashes = _members(data, selected)
        del data
        objects = _archive_objects(query(path), path, selected)
        members = []
        for name, object_path in sorted(objects.items()):
            obj = build / object_path
            _require(obj.resolve(strict=True) == obj, 'noncanonical build archive object path')
            source_key = object_sources.get(obj)
            _require(source_key in compiled, 'selected build object is missing a compiled source')
            source_root, source_path = source_key.split('/', 1)
            _require(source_root in ('source', 'generated', 'probe', 'ndk') and
                     _relative(source_path) and Path(source_path).suffix.lower() in
                     ('.c', '.cc', '.cpp', '.cxx', '.s'), 'unsupported compiled source path')
            object_hash = hashlib.sha256(_read(obj, max_bytes)).hexdigest()
            _require(object_hash == hashes[name], 'build archive member and object digest mismatch')
            members.append(dict(member=name, member_sha256=hashes[name],
                                object_path=object_path, object_sha256=object_hash,
                                source_root=source_root, source_path=source_path,
                                source_sha256=compiled[source_key]))
        archives.append({**identity, 'members': members})
    _require(archives, 'no selected build archives')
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
                _require(size <= max_bytes, 'build member metadata exceeds configured byte bound')
                stream.write(data)
            stream.write(b'\n')
        os.replace(temporary, build / OUTPUT)
    finally:
        if temporary is not None:
            temporary.unlink(missing_ok=True)
