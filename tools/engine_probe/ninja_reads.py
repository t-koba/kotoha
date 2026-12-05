"""Actual Ninja dependency records matched to configured Clang commands.

POSIX/Android only. No MSVC tlog assumptions; no claim that header reads survive
linking. Unknown dependencies or unrepresented built objects fail closed.
"""
import argparse
import hashlib
import math
from pathlib import Path
import re
import shlex
import time

import build_member_sources
from capture_ndk_member_debug import _run
from compiler_reads import manifest
from linker_contribution_audit import AuditError, _decode, _read, _require


OUTPUTS = ('android-selected-sha256.txt', 'android-compiled-sha256.txt', 'android-compiler-summary.txt')


def absolute(raw, base):
    path = Path(raw)
    if '..' in path.parts:
        raise ValueError('parent traversal in compiler record')
    return path if path.is_absolute() else base / path


def capture(build, source, ndk, probe, *, max_bytes):
    roots = {name: path.resolve(strict=True) for name, path in
             (('source', source), ('generated', build), ('ndk', ndk), ('probe', probe))}
    if (len(set(roots.values())) != len(roots)
            or not all(p.is_dir() and p.parent != p for p in roots.values())):
        raise ValueError('roots must be distinct directories')
    scopes = sorted(roots.items(), key=lambda item: len(str(item[1])), reverse=True)
    build = roots['generated']
    selected = {}

    def select(path):
        path = path.resolve(strict=True)
        if not path.is_file():
            raise ValueError('compiler dependency is not a file')
        for label, root in scopes:
            if path.is_relative_to(root):
                key = label + '/' + path.relative_to(root).as_posix()
                value = hashlib.sha256(_read(path, max_bytes)).hexdigest()
                if key in selected and selected[key] != value:
                    raise ValueError('compiler identity collision')
                selected[key] = value
                return key
        raise ValueError('compiler dependency outside configured roots')

    commands = {}
    database = _decode(_read(build / 'compile_commands.json', max_bytes))
    if not isinstance(database, list) or not database:
        raise ValueError('missing configured compile commands')
    for row in database:
        directory = Path(row['directory'])
        if not directory.is_absolute() or '..' in directory.parts:
            raise ValueError('noncanonical compiler directory')
        if 'arguments' in row and 'command' not in row:
            args = row['arguments']
        elif 'command' in row and 'arguments' not in row and isinstance(row['command'], str):
            args = shlex.split(row['command'])
        else:
            raise ValueError('unknown compile command format')
        if (not isinstance(args, list) or not all(isinstance(arg, str) for arg in args)
                or args.count('-o') != 1 or args.count('-c') != 1
                or args[-1] in ('-o', '-c')):
            raise ValueError('unknown compile command format')
        output = absolute(args[args.index('-o') + 1], directory).resolve()
        source_file = absolute(row['file'], directory)
        source_arg = absolute(args[args.index('-c') + 1], directory)
        source_path = source_file.resolve(strict=True)
        if (source_arg.resolve(strict=True) != source_path
                or not output.is_relative_to(build) or output in commands
                or ('output' in row and absolute(row['output'], directory).resolve() != output)):
            raise ValueError('escaping/colliding compiler object or source mismatch')
        # Preserve noncanonical spellings for the selected-member Unity check,
        # without changing the canonical primary source binding or manifests.
        commands[output] = source_path, tuple(path for path in (source_file, source_arg) if path != source_path)

    log = _read(build / '.ninja_log', max_bytes).decode('utf-8').splitlines()
    # Ninja v7 keeps the same five tab-separated fields as v5. Accept only
    # these reviewed versions; unknown log formats remain fail-closed.
    if not log or log[0] not in ('# ninja log v5', '# ninja log v7'):
        raise ValueError('missing/unknown Ninja build log')
    built = set()
    for line in log[1:]:
        fields = line.split('\t')
        if (len(fields) != 5 or not all(value.isdigit() for value in fields[:3])
                or not re.fullmatch('[0-9a-f]+', fields[4])):
            raise ValueError('malformed Ninja build log')
        output = absolute(fields[3], build).resolve()
        if not output.is_relative_to(build):
            raise ValueError('escaping Ninja build output')
        if output in commands:
            if output in built:
                raise ValueError('repeated compiled object in clean-build log')
            built.add(output)
        elif output.suffix in ('.o', '.obj'):
            raise ValueError('unrepresented compiled object in build log')

    objects, compiled = {}, {}
    active = None
    expected = 0
    dependencies = []

    def record_name(path):
        return (path.relative_to(build).as_posix()
                if path.is_relative_to(build) else path.name)

    def finish():
        if active is None:
            return
        name = record_name(active)
        if active not in commands:
            # Ninja may keep depfile records for linker outputs as well as
            # compiler outputs. The probe records the link target separately;
            # keep rejecting any unrepresented object file, and below require
            # a dependency record for every compiled object in the build log.
            if active.suffix in ('.o', '.obj'):
                raise ValueError(f'unrepresented Ninja dependency object {name}')
            return
        if not expected:
            raise ValueError(f'empty Ninja dependency record for {name}')
        if len(dependencies) != expected:
            raise ValueError(f'Ninja dependency count mismatch for {name}: '
                             f'expected {expected}, parsed {len(dependencies)}')
        if not active.is_file() or active in objects:
            raise ValueError('missing or duplicate built object')
        # Ninja records a dependency multiset, while the selected-input manifest
        # represents the canonical set of files. Validate every spelling above;
        # duplicate or symlink-aliased paths to one real file add no new input.
        keys = {select(absolute(raw, build)) for raw in dependencies}
        source_path, aliases = commands[active]
        source_key = select(source_path)
        if source_key not in keys:
            raise ValueError('compiled source absent from actual dependency record')
        objects[active] = source_key, aliases
        compiled[source_key] = selected[source_key]

    for line in _read(build / 'ninja-deps.txt', max_bytes).decode('utf-8').splitlines():
        if not line:
            continue
        if line.startswith('    '):
            if active is None:
                raise ValueError('dependency before Ninja object')
            dependencies.append(line[4:])
        else:
            finish()
            match = re.fullmatch(r'(.+): #deps ([0-9]+), deps mtime [0-9]+ \(VALID\)', line)
            if not match:
                raise ValueError('unknown/stale Ninja dependency record')
            active = absolute(match[1], build).resolve()
            expected = int(match[2])
            dependencies = []
    finish()
    if not objects or objects.keys() != built:
        raise ValueError('missing actual Ninja dependencies for built compiler objects')
    outputs = dict(zip(OUTPUTS, (manifest(selected), manifest(compiled),
                f'Actual built objects represented: {len(objects)}\n'
                f'Unique compiled source keys: {len(compiled)}\n'
                f'Unique selected inputs: {len(selected)}\n'
                'Selected compiler reads only; not surviving binary members or legal approval.\n')))

    return outputs, objects, compiled


class _Parser(argparse.ArgumentParser):
    def error(self, message):
        raise SystemExit('Android compiler-read capture failed: invalid arguments')


def _write_failure(path, stage, reason):
    try:
        build_member_sources.write_failure_report(path, stage, reason)
    except (AuditError, OSError, TypeError, ValueError):
        # The outer safe-command wrapper retains only its bounded status summary.
        pass


def main():
    parser = _Parser(description=__doc__)
    for name in ('build', 'source', 'ndk', 'probe'):
        parser.add_argument('--' + name, required=True, type=Path)
    parser.add_argument('--max-bytes', required=True, type=int)
    parser.add_argument('--query-timeout-seconds', required=True, type=float)
    parser.add_argument('--failure-output', required=True, type=Path)
    args = parser.parse_args()
    try:
        build = args.build.resolve(strict=True)
        if (args.failure_output.name != 'failure-ninja_reads-detail.json' or
                args.failure_output.parent.resolve(strict=True) != build or
                args.failure_output.exists() or args.failure_output.is_symlink()):
            raise build_member_sources.CaptureFailure(
                'input_validation', 'invalid_or_unavailable', 'invalid diagnostic destination')
        for name in (*OUTPUTS, build_member_sources.OUTPUT):
            (build / name).unlink(missing_ok=True)
        if not (args.max_bytes > 0 and math.isfinite(args.query_timeout_seconds) and
                args.query_timeout_seconds > 0):
            raise build_member_sources.CaptureFailure(
                'input_validation', 'invalid_or_unavailable', 'invalid build evidence bounds')
        source = args.source.resolve(strict=True)
        outputs, objects, compiled = capture(build, source, args.ndk, args.probe,
                                             max_bytes=args.max_bytes)
        for name, text in outputs.items():
            (build / name).write_text(text, encoding='utf-8', newline='\n')
        deadline = time.monotonic() + args.query_timeout_seconds

        def query(path):
            # Prefix the target so no archive path can be parsed as a tool option.
            return _run(['ninja', '-C', str(build), '-t', 'query', './' + path], deadline,
                        args.max_bytes, 'Ninja build archive query')

        report = build_member_sources.capture(build, source, objects, compiled, args.max_bytes, query)
        build_member_sources.write_report(build, report, args.max_bytes)
    except build_member_sources.CaptureFailure as error:
        _write_failure(args.failure_output, error.stage, error.reason)
        raise SystemExit('Android build evidence capture failed') from None
    except (AuditError, OSError, ValueError, KeyError, IndexError, TypeError, RuntimeError):
        _write_failure(args.failure_output, 'input_validation', 'invalid_or_unavailable')
        raise SystemExit('Android build evidence capture failed') from None


if __name__ == '__main__':
    main()
