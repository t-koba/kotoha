"""Build a sanitized source/header inventory for the selected Android runtime inputs."""
import hashlib
import json
from pathlib import Path
import re
import shlex
import subprocess


def _digest(path):
    with path.open('rb') as stream:
        return hashlib.file_digest(stream, 'sha256').hexdigest()


def _identity(path, roots):
    try:
        path = path.resolve(strict=True)
    except OSError:
        raise ValueError('runtime source input is missing') from None
    if not path.is_file():
        raise ValueError('runtime source input is not a file')
    for name, root in roots:
        try:
            relative = path.relative_to(root)
        except ValueError:
            continue
        if not relative.parts:
            raise ValueError('invalid runtime source path')
        return {
            'origin': name, 'path': relative.as_posix(),
            'size_bytes': path.stat().st_size, 'sha256': _digest(path),
        }
    raise ValueError('runtime source input is outside pinned roots')


def _arguments(entry):
    arguments = entry.get('arguments')
    if arguments is not None:
        if type(arguments) is not list or any(type(value) is not str for value in arguments):
            raise ValueError('invalid runtime compile arguments')
        return arguments, json.dumps(arguments, separators=(',', ':')).encode()
    command = entry.get('command')
    if type(command) is not str:
        raise ValueError('runtime compile command is missing')
    try:
        return shlex.split(command), command.encode('utf-8')
    except ValueError:
        raise ValueError('invalid runtime compile command') from None


def _option(arguments, option):
    for index, value in enumerate(arguments):
        if value == option:
            return arguments[index + 1] if index + 1 < len(arguments) else None
        if value.startswith(option) and len(value) > len(option):
            return value[len(option):]
    return None


def _run_ninja(ninja, build, tool, targets):
    return subprocess.run(
        [str(ninja), '-C', str(build), '-t', tool, *targets],
        capture_output=True, text=True, encoding='utf-8', timeout=60, check=False,
    )


def _ninja_archive_objects(ninja, build, archive, max_bytes):
    target = archive.relative_to(build).as_posix()
    try:
        result = _run_ninja(ninja, build, 'query', [target])
        output_size = len(result.stdout.encode('utf-8'))
    except (OSError, UnicodeError, subprocess.TimeoutExpired):
        raise ValueError('cannot read runtime Ninja archive inputs') from None
    if result.returncode or output_size > max_bytes:
        raise ValueError('invalid runtime Ninja archive query')

    lines = result.stdout.splitlines()
    if (len(lines) < 3 or lines[0] != f'{target}:' or
            not lines[1].startswith('  input: ')):
        raise ValueError('invalid runtime Ninja archive query')
    if not re.fullmatch(r'(?:C|CXX)_STATIC_LIBRARY_LINKER__\S+', lines[1][len('  input: '):]):
        raise ValueError('unsupported runtime Ninja archive rule')

    objects, phase, has_outputs = [], 'inputs', False
    for line in lines[2:]:
        if line == '  outputs:':
            has_outputs = True
            break
        if line == '  validations:':
            phase = 'validations'
            continue
        if phase != 'inputs':
            continue
        if not line.startswith('    '):
            if line:
                raise ValueError('invalid runtime Ninja archive query')
            continue
        raw_path = line[4:]
        if raw_path.startswith(('|| ', '| ')):
            continue
        if not raw_path or raw_path != raw_path.strip():
            raise ValueError('invalid runtime Ninja archive object')
        path = Path(raw_path)
        if not path.is_absolute():
            path = build / path
        path = path.resolve(strict=False)
        if not path.is_relative_to(build) or path.suffix != '.o' or path in objects:
            raise ValueError('invalid or duplicate runtime Ninja archive object')
        objects.append(path)
    if not has_outputs or not objects:
        raise ValueError('runtime Ninja archive objects are missing')
    return objects


def _defined_symbols(symbol_tool, object_path, max_bytes):
    try:
        result = subprocess.run(
            [str(symbol_tool), '--defined-only', '--extern-only', '--just-symbol-name',
             str(object_path)], stdout=subprocess.PIPE, stderr=subprocess.DEVNULL,
            timeout=60, check=False,
        )
    except (OSError, subprocess.TimeoutExpired):
        raise ValueError('cannot read runtime Ninja object symbols') from None
    if result.returncode or len(result.stdout) > max_bytes:
        raise ValueError('invalid runtime Ninja object symbol output')
    try:
        lines = result.stdout.decode('utf-8').splitlines()
    except UnicodeError:
        raise ValueError('invalid runtime Ninja object symbol output') from None
    symbols = set()
    for line in lines:
        if not line:
            continue
        if line != line.strip() or any(character.isspace() for character in line):
            raise ValueError('invalid runtime Ninja object symbol output')
        symbols.add(line)
    return symbols


def _diagnostic_path(path):
    value = path.as_posix()
    if (not value or value.startswith('/') or len(value) > 512 or
            not re.fullmatch(r'[A-Za-z0-9_./+-]+', value) or
            any(part in ('', '.', '..') for part in value.split('/'))):
        return '<redacted>'
    return value


def _selected_project_objects(archives, build, ninja, symbol_tool, extraction_evidence, max_bytes):
    if (type(extraction_evidence) is not dict or
            set(extraction_evidence) != {'symbols', 'counts', 'complete_archives'} or
            type(extraction_evidence['symbols']) is not dict or
            type(extraction_evidence['counts']) is not dict or
            type(extraction_evidence['complete_archives']) is not set or
            any(type(path) is not str for path in extraction_evidence['complete_archives'])):
        raise ValueError('invalid runtime LLD extraction evidence')
    extraction_symbols = extraction_evidence['symbols']
    extraction_counts = extraction_evidence['counts']
    complete_archives = extraction_evidence['complete_archives']
    if any(type(key) is not tuple or len(key) != 2 or
           any(type(part) is not str for part in key) or
           type(value) is not set or any(type(symbol) is not str for symbol in value)
           for key, value in extraction_symbols.items()):
        raise ValueError('invalid runtime LLD extraction evidence')
    if any(type(key) is not tuple or len(key) != 2 or
           any(type(part) is not str for part in key) or
           type(value) is not int or value <= 0
           for key, value in extraction_counts.items()):
        raise ValueError('invalid runtime LLD extraction evidence')

    selected = {}
    object_symbols = {}
    for archive in archives:
        if not isinstance(archive, dict) or archive.get('root') not in ('build', 'ndk'):
            raise ValueError('invalid runtime archive evidence')
        if archive['root'] != 'build':
            continue
        name, members = archive.get('path'), archive.get('members')
        if type(name) is not str or type(members) is not list or not members:
            raise ValueError('invalid runtime project archive evidence')
        archive_relative = Path(name)
        if (archive_relative.is_absolute() or archive_relative.as_posix() != name or
                archive_relative.suffix != '.a' or
                any(part in ('', '.', '..') for part in archive_relative.parts)):
            raise ValueError('invalid runtime project archive path')
        archive_path = build / archive_relative
        try:
            archive_path = archive_path.resolve(strict=True)
        except OSError:
            raise ValueError('runtime project archive is missing') from None
        if not archive_path.is_relative_to(build) or not archive_path.is_file():
            raise ValueError('invalid runtime project archive path')

        inputs = _ninja_archive_objects(ninja, build, archive_path, max_bytes)
        by_path = {path.relative_to(build).as_posix(): path for path in inputs}
        by_basename = {}
        for path in inputs:
            by_basename.setdefault(path.name, []).append(path)
        for member in members:
            if type(member) is not str:
                raise ValueError('invalid runtime project object')
            reference = Path(member)
            if (reference.is_absolute() or reference.as_posix() != member or
                    reference.suffix != '.o' or
                    any(part in ('', '.', '..') for part in reference.parts)):
                raise ValueError('invalid runtime project object')
            paths = [by_path[reference.as_posix()]] if reference.as_posix() in by_path else None
            symbol_count = 0
            if paths is None:
                matches = by_basename.get(reference.name, [])
                if len(matches) == 1:
                    paths = matches
                elif len(matches) > 1:
                    # Regular archives keep only basenames; require LLD's extracted symbol to identify each object.
                    key = (archive_relative.as_posix(), reference.name)
                    symbols = extraction_symbols.get(key, set())
                    if type(symbols) is not set or any(type(symbol) is not str for symbol in symbols):
                        raise ValueError('invalid runtime LLD extraction symbols')
                    symbol_count = len(symbols)
                    extraction_count = extraction_counts.get(key, 0)
                    extraction_complete = archive_relative.as_posix() in complete_archives
                    owner_counts = []
                    if extraction_complete and extraction_count == len(matches):
                        # Complete LLD reports prove every same-basename Ninja input was extracted.
                        paths = sorted(matches)
                    elif extraction_complete and 0 < extraction_count < len(matches) and symbols:
                        owners = {symbol: [] for symbol in symbols}
                        for candidate in matches:
                            if candidate not in object_symbols:
                                object_symbols[candidate] = _defined_symbols(
                                    symbol_tool, candidate, max_bytes)
                            for symbol in symbols:
                                if symbol in object_symbols[candidate]:
                                    owners[symbol].append(candidate)
                        owner_counts = sorted(len(matches_for_symbol)
                                              for matches_for_symbol in owners.values())
                        if all(len(matches_for_symbol) == 1
                               for matches_for_symbol in owners.values()):
                            unique_owners = {matches_for_symbol[0]
                                             for matches_for_symbol in owners.values()}
                            if len(unique_owners) == extraction_count:
                                paths = sorted(unique_owners)

                if paths is None:
                    candidates = sorted(
                        _diagnostic_path(candidate.relative_to(build))
                        for candidate in matches
                    )
                    candidate_summary = ','.join(candidates[:4]) or 'none'
                    if len(candidates) > 4:
                        candidate_summary += ',...'
                    raise ValueError(
                        'selected runtime project object is missing or ambiguous in Ninja inputs '
                        f'(archive={_diagnostic_path(archive_relative)}; '
                        f'member={_diagnostic_path(reference)}; inputs={len(inputs)}; '
                        f'basename_matches={len(matches)}; extraction_symbols={symbol_count}; '
                        f'extracted_members={extraction_counts.get((archive_relative.as_posix(), reference.name), 0)}; '
                        f'extraction_complete={str(archive_relative.as_posix() in complete_archives).lower()}; '
                        f'symbol_owner_counts={",".join(map(str, owner_counts)) or "none"}; '
                        f'candidates={candidate_summary})'
                    )
            for path in paths:
                if path in selected:
                    raise ValueError('invalid or duplicate selected runtime project object')
                selected[path] = archive_relative.name
    if not selected:
        raise ValueError('runtime source evidence has no selected project archive objects')
    return selected


def _ninja_dependencies(ninja, build, objects, max_bytes):
    targets = sorted(object_path.relative_to(build).as_posix() for object_path in objects)
    if not targets or len(targets) != len(set(targets)):
        raise ValueError('invalid runtime Ninja object set')
    try:
        result = _run_ninja(ninja, build, 'deps', targets)
        output_size = len(result.stdout.encode('utf-8'))
    except (OSError, UnicodeError, subprocess.TimeoutExpired):
        raise ValueError('cannot read runtime Ninja dependency records') from None
    if result.returncode or output_size > max_bytes:
        raise ValueError('invalid runtime Ninja dependency records')

    dependencies, current = {}, None
    for line in result.stdout.splitlines():
        if not line:
            continue
        if not line[0].isspace():
            target, separator, status = line.partition(': #deps ')
            if (not separator or not status.endswith('(VALID)') or
                    target not in targets or target in dependencies):
                raise ValueError('invalid runtime Ninja dependency records')
            current = target
            dependencies[current] = []
            continue
        if current is None:
            raise ValueError('invalid runtime Ninja dependency records')
        raw_path = line.strip()
        if not raw_path:
            raise ValueError('invalid runtime Ninja dependency records')
        path = Path(raw_path)
        if not path.is_absolute():
            path = build / path
        dependencies[current].append(path)
    if set(dependencies) != set(targets):
        raise ValueError('runtime Ninja dependency record is missing')
    return dependencies

def source_provenance(build, evidence, ndk, llama_source, source_root, ninja, symbol_tool,
                      extraction_evidence, max_bytes):
    build = build.resolve(strict=True)
    evidence = evidence.resolve(strict=True)
    ndk = ndk.resolve(strict=True)
    llama_source = llama_source.resolve(strict=True)
    source_root = source_root.resolve(strict=True)
    ninja = ninja.resolve(strict=True)
    symbol_tool = symbol_tool.resolve(strict=True)
    if not ninja.is_file():
        raise ValueError('runtime Ninja tool is not a file')
    if not symbol_tool.is_file() or not symbol_tool.is_relative_to(ndk):
        raise ValueError('runtime LLVM symbol tool is outside the pinned NDK')
    manifest = evidence / 'direct-sources'
    database_path = build / 'compile_commands.json'
    archive_path = build / 'validated-kotoha-runtime-link/kotoha-runtime.map.archives.json'
    for path in (manifest, database_path, archive_path):
        if path.is_symlink() or not path.is_file() or path.stat().st_size > max_bytes:
            raise ValueError('runtime source evidence is missing or too large')

    direct = set()
    try:
        for raw in manifest.read_text(encoding='utf-8').splitlines():
            path = Path(raw)
            if not path.is_absolute():
                raise ValueError
            path = path.resolve(strict=True)
            if not path.is_relative_to(source_root) or path in direct:
                raise ValueError
            direct.add(path)
    except (OSError, UnicodeError, ValueError):
        raise ValueError('invalid runtime direct-source manifest') from None
    if not direct:
        raise ValueError('runtime direct-source manifest is empty')

    try:
        database = json.loads(database_path.read_bytes())
        archives = json.loads(archive_path.read_bytes())
        if type(database) is not list or not isinstance(archives, dict) or archives.get('schema') != 2:
            raise ValueError
    except (OSError, ValueError):
        raise ValueError('invalid runtime compilation evidence') from None

    selected = _selected_project_objects(
        archives.get('archives', []), build, ninja, symbol_tool, extraction_evidence, max_bytes)

    roots = [('llama.cpp', llama_source), ('generated', build), ('ndk', ndk), ('kotoha', source_root)]
    by_source, by_object = {}, {}
    for row in database:
        if not isinstance(row, dict) or type(row.get('directory')) is not str or type(row.get('file')) is not str:
            raise ValueError('invalid runtime compile database entry')
        directory = Path(row['directory']).resolve(strict=True)
        source = Path(row['file'])
        if not source.is_absolute():
            source = directory / source
        try:
            source = source.resolve(strict=True)
        except OSError:
            raise ValueError('runtime compile source is missing') from None

        arguments, command_bytes = _arguments(row)
        raw_output = row.get('output')
        if type(raw_output) is not str:
            raw_output = _option(arguments, '-o')
        if type(raw_output) is not str:
            if source in direct:
                raise ValueError('direct runtime source has no object output')
            continue
        object_path = Path(raw_output)
        if not object_path.is_absolute():
            object_path = directory / object_path
        object_path = object_path.resolve(strict=False)
        if source not in direct and object_path not in selected:
            continue
        try:
            object_path = object_path.resolve(strict=True)
        except OSError:
            raise ValueError('runtime compile object is missing') from None
        if not object_path.is_relative_to(build) or not object_path.is_file():
            raise ValueError('runtime compile object is outside the configured build')
        item = {
            'source': source, 'object': object_path,
            'command_sha256': hashlib.sha256(command_bytes).hexdigest(),
        }
        if source in direct:
            by_source.setdefault(source, []).append(item)
        if object_path in selected:
            by_object.setdefault(object_path, []).append(item)

    units = [('direct', rows[0]) for source, rows in by_source.items() if len(rows) == 1]
    if len(units) != len(direct):
        raise ValueError('direct runtime compile command is missing or ambiguous')
    for object_path, archive in selected.items():
        rows = by_object.get(object_path, [])
        if len(rows) != 1:
            raise ValueError('selected project object compile command is missing or ambiguous')
        units.append((archive, rows[0]))

    dependency_records = _ninja_dependencies(ninja, build,
                                               [item['object'] for _, item in units], max_bytes)
    inputs, compile_units = {}, []
    for archive, item in units:
        source = _identity(item['source'], roots)
        inputs[(source['origin'], source['path'])] = source
        target = item['object'].relative_to(build).as_posix()
        for path in dependency_records[target]:
            record = _identity(path, roots)
            inputs[(record['origin'], record['path'])] = record
        compile_units.append({
            'archive': archive, 'object': item['object'].relative_to(build).as_posix(),
            'object_size_bytes': item['object'].stat().st_size,
            'object_sha256': _digest(item['object']),
            'source': {'origin': source['origin'], 'path': source['path']},
            'compile_command_sha256': item['command_sha256'],
        })

    try:
        fixture = json.loads((source_root / 'tools/engine_probe/fixtures.json').read_bytes())
        pin = fixture['files'][0]
        revision, archive_sha256 = pin['revision'], pin['sha256']
        if (type(revision) is not str or not re.fullmatch(r'[0-9a-f]{40}', revision) or
                type(archive_sha256) is not str or not re.fullmatch(r'[0-9a-f]{64}', archive_sha256)):
            raise ValueError
    except (OSError, KeyError, IndexError, TypeError, ValueError):
        raise ValueError('invalid pinned llama.cpp source identity') from None

    compile_units.sort(key=lambda row: (row['archive'], row['object']))
    return {
        'schema_version': 1,
        'llama.cpp': {'revision': revision, 'archive_sha256': archive_sha256},
        'ninja_sha256': _digest(ninja),
        'compile_units': compile_units,
        'source_and_header_inputs': sorted(inputs.values(), key=lambda row: (row['origin'], row['path'])),
        'limitations': (
            'This records direct Kotoha sources and every project archive object selected by the validated LLD map, '
            'with source/header hashes from Ninja dependency records and compile_commands.json entry hashes. '
            'NDK prebuilt members are separately '
            'bound by package revision, archive hashes and selected-member hashes. This is provenance evidence, '
            'not a license grant, notice decision or release authorization.'
        ),
    }
