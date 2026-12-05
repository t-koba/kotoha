"""Bounded pinned-NDK thin-archive and exact-object-join self-test.

Uses synthetic duplicate-basename C and C++ sources in a nested archive output
folder. The compiler witness, raw maps, archives, and object files remain in a
temporary build tree and are deleted; only a fixed-schema summary is retained.
"""
import argparse
import hashlib
import json
import math
import os
from pathlib import Path
import shutil
import sys
import tempfile
import time

sys.path.insert(0, str(Path(__file__).resolve().parent))
try:
    from capture_ndk_member_debug import _run
    import build_member_sources
    import linker_map
except ImportError as exc:
    raise SystemExit('FAIL: self-test imports unavailable') from exc

_EXPECTED_NDK_VERSION = '28.2.13676358'
_MAX_SUMMARY_BYTES = 1024
_COMPILER_WITNESS = 'thin-selftest-compilers.txt'
_COMPILER_TOOLS = (
    ('CMAKE_C_COMPILER', 'c', 'clang'),
    ('CMAKE_CXX_COMPILER', 'cxx', 'clang++'),
)
_FAILURE_REASONS = {
    'environment': 'configuration_unavailable',
    'toolchain': 'pinned_toolchain_unverified',
    'toolchain_cache': 'cmake_cache_unavailable',
    'toolchain_ar_entry': 'cmake_archiver_entry_unverified',
    'toolchain_ar_entry_missing': 'cmake_archiver_entry_missing',
    'toolchain_ar_entry_ambiguous': 'cmake_archiver_entry_ambiguous',
    'toolchain_c_entry': 'cmake_c_compiler_entry_unverified',
    'toolchain_c_entry_ambiguous': 'cmake_c_compiler_entry_ambiguous',
    'toolchain_cxx_entry': 'cmake_cxx_compiler_entry_unverified',
    'toolchain_cxx_entry_ambiguous': 'cmake_cxx_compiler_entry_ambiguous',
    'toolchain_ar_path': 'cmake_archiver_path_unverified',
    'toolchain_c_path': 'cmake_c_compiler_path_unverified',
    'toolchain_cxx_path': 'cmake_cxx_compiler_path_unverified',
    'toolchain_llvm_bin': 'ndk_llvm_directory_unverified',
    'toolchain_expected_ar': 'ndk_archiver_unverified',
    'toolchain_ar_selected': 'ndk_archiver_not_selected',
    'toolchain_compiler_witness': 'cmake_compiler_witness_unavailable',
    'toolchain_compiler_witness_format': 'cmake_compiler_witness_malformed',
    'toolchain_compiler_witness_path': 'cmake_compiler_witness_path_unverified',
    'toolchain_expected_compilers': 'ndk_compilers_unverified',
    'toolchain_compilers_selected': 'ndk_compilers_not_selected',
    'toolchain_c_cache_conflict': 'cmake_c_compiler_cache_conflicts_with_witness',
    'toolchain_cxx_cache_conflict': 'cmake_cxx_compiler_cache_conflicts_with_witness',
    'ndk_root': 'ndk_root_unverified',
    'ndk_metadata': 'ndk_metadata_unavailable',
    'ndk_version': 'ndk_revision_unverified',
    'ndk_llvm_bin': 'ndk_llvm_directory_unverified',
    'ndk_tools': 'ndk_tool_files_unverified',
    'ndk_llvm_ar_symlink_unverified': 'ndk_tool_symlink_unverified',
    'ndk_llvm_ar_not_file': 'ndk_tool_not_regular_file',
    'ndk_clang_symlink_unverified': 'ndk_tool_symlink_unverified',
    'ndk_clang_not_file': 'ndk_tool_not_regular_file',
    'ndk_cmake_toolchain': 'ndk_cmake_toolchain_unverified',
    'configure': 'synthetic_configure_failed',
    'build': 'thin_archive_build_failed',
    'linker_map': 'member_path_normalization_unverified',
    'object_source_join': 'exact_object_source_join_unverified',
    'summary': 'summary_write_failed',
}


def _fail(message):
    raise SystemExit('FAIL: ' + message)


def _require_dir(path, label):
    try:
        resolved = path.resolve(strict=True)
    except (OSError, RuntimeError):
        _fail(label + ' is unavailable')
    if resolved != path or not resolved.is_dir() or resolved.is_symlink():
        _fail(label + ' is not a canonical directory')
    return resolved


def _ndk_tool_is_regular_file(tool, ndk):
    try:
        resolved = tool.resolve(strict=True)
        resolved.relative_to(ndk)
    except (OSError, RuntimeError, ValueError):
        return False
    return resolved.is_file()


def _check_ndk(ndk, mark_stage):
    mark_stage('ndk_root')
    ndk = _require_dir(ndk, 'NDK root')
    mark_stage('ndk_metadata')
    props = ndk / 'source.properties'
    try:
        if props.is_symlink() or not props.is_file() or props.stat().st_size > 4096:
            _fail('NDK source.properties is unavailable')
        content = props.read_text(encoding='utf-8', errors='strict')
    except (OSError, UnicodeError):
        _fail('NDK source.properties is unavailable')
    mark_stage('ndk_version')
    if 'Pkg.Revision = ' + _EXPECTED_NDK_VERSION not in content:
        _fail('unreviewed native toolchain')
    mark_stage('ndk_llvm_bin')
    llvm = _require_dir(ndk / 'toolchains' / 'llvm' / 'prebuilt' / 'linux-x86_64' / 'bin',
                        'NDK LLVM bin')
    mark_stage('ndk_tools')
    for name in ('llvm-ar', 'clang'):
        tool = llvm / name
        label = name.replace('-', '_')
        if not _ndk_tool_is_regular_file(tool, ndk):
            if tool.is_symlink():
                mark_stage('ndk_' + label + '_symlink_unverified')
            else:
                mark_stage('ndk_' + label + '_not_file')
            _fail('NDK tool is unavailable')
    mark_stage('ndk_cmake_toolchain')
    toolchain = ndk / 'build' / 'cmake' / 'android.toolchain.cmake'
    try:
        resolved_toolchain = toolchain.resolve(strict=True)
    except (OSError, RuntimeError):
        _fail('NDK toolchain is unavailable')
    if resolved_toolchain != toolchain or not toolchain.is_file():
        _fail('NDK toolchain is unavailable')
    return ndk, toolchain


def _read_selection_file(path, max_bytes):
    try:
        if not path.is_symlink() and path.is_file():
            size = path.stat().st_size
            if size <= max_bytes:
                with path.open('rb') as stream:
                    data = stream.read(size + 1)
                if len(data) == size:
                    return data
    except OSError:
        pass
    _fail('synthetic CMake selection file is unavailable')


def _resolve_tool(path):
    try:
        path = Path(path)
        if path.is_absolute():
            resolved = path.resolve(strict=True)
            if resolved.is_file():
                return resolved
    except (OSError, RuntimeError, ValueError):
        pass
    _fail('pinned NDK tool path is unavailable')


def _cache_tool(lines, key, label, mark_stage, *, required=False):
    stage = 'toolchain_' + label
    mark_stage(stage + '_entry')
    entries = []
    for line in lines:
        header, equals, value = line.lstrip(' \t').partition('=')
        name, _, cache_type = header.partition(':')
        if name in (key, f'"{key}"'):
            entries.append((equals and cache_type, value))
    if not entries:
        if required:
            mark_stage(stage + '_entry_missing')
            _fail('pinned NDK toolchain selection is incomplete')
        return None
    if len(entries) != 1:
        mark_stage(stage + '_entry_ambiguous')
        _fail('pinned NDK toolchain selection is ambiguous')
    valid, value = entries[0]
    if not valid:
        _fail('synthetic CMake cache entry is malformed')
    mark_stage(stage + '_path')
    return value, _resolve_tool(value)


def _check_selected_toolchain(build, ndk, max_bytes, mark_stage=None):
    if mark_stage is None:
        mark_stage = lambda _name: None
    mark_stage('toolchain_cache')
    _require_dir(build, 'synthetic build directory')
    try:
        cache = _read_selection_file(build / 'CMakeCache.txt', max_bytes)
        lines = cache.decode('utf-8').replace('\r\n', '\n').split('\n')
    except UnicodeError:
        _fail('synthetic CMake cache is unavailable')
    _, ar = _cache_tool(lines, 'CMAKE_AR', 'ar', mark_stage, required=True)
    mark_stage('toolchain_llvm_bin')
    llvm_bin = _require_dir(ndk / 'toolchains' / 'llvm' / 'prebuilt' / 'linux-x86_64' / 'bin',
                            'NDK LLVM bin')
    mark_stage('toolchain_expected_ar')
    expected_ar = _resolve_tool(llvm_bin / 'llvm-ar')
    if not expected_ar.is_relative_to(llvm_bin):
        _fail('pinned NDK archiver is unavailable')
    mark_stage('toolchain_ar_selected')
    if ar != expected_ar:
        _fail('pinned NDK archiver was not selected')

    mark_stage('toolchain_compiler_witness')
    witness = _read_selection_file(build / _COMPILER_WITNESS, max_bytes)
    mark_stage('toolchain_compiler_witness_format')
    try:
        records = witness.decode('utf-8').split('\n')
    except UnicodeError:
        _fail('synthetic CMake compiler witness is malformed')
    if len(records) != len(_COMPILER_TOOLS) + 1 or records[-1]:
        _fail('synthetic CMake compiler witness is malformed')
    values = []
    for record, (key, _, _) in zip(records[:-1], _COMPILER_TOOLS):
        name, _, value = record.partition('=')
        if name != key or not value or '\0' in value or '\r' in value:
            _fail('synthetic CMake compiler witness is malformed')
        values.append(value)

    for value, (key, label, tool) in zip(values, _COMPILER_TOOLS):
        # Linux NDK driver names have no executable suffix. Their spellings
        # distinguish C and C++ even when both symlinks resolve to one binary.
        mark_stage('toolchain_compilers_selected')
        if value != str(llvm_bin / tool):
            _fail('pinned NDK compiler was not selected')
        mark_stage('toolchain_compiler_witness_path')
        selected = _resolve_tool(value)
        mark_stage('toolchain_expected_compilers')
        if not selected.is_relative_to(llvm_bin):
            _fail('pinned NDK compiler is unavailable')
        cached = _cache_tool(lines, key, label, mark_stage)
        if cached is not None and cached != (value, selected):
            mark_stage('toolchain_' + label + '_cache_conflict')
            _fail('CMake compiler cache conflicts with the selection witness')


def _summary(stage, *, passed=False, member_count=None):
    return {
        'schema_version': 1,
        'ndk_version': _EXPECTED_NDK_VERSION,
        'result': 'passed' if passed else 'failed',
        'stage': 'complete' if passed else stage,
        'reason': 'verified' if passed else _FAILURE_REASONS.get(stage, 'self_test_failed'),
        'thin_supported': True if passed else None,
        'duplicate_basename_preserved': True if passed else None,
        'archive_count': 2 if passed else None,
        'member_count': member_count if passed else None,
        'map_style': ('archive-qualified-paths-normalized-to-build-relative'
                      if passed else None),
        'ninja_source_join': ('exact_path_and_object_hash_at_capture'
                              if passed else None),
        'raw_input_retained': False,
        'raw_output_retained': False,
    }


def _write_summary(output, record):
    payload = (json.dumps(record, sort_keys=True, separators=(',', ':')) + '\n').encode('ascii')
    if len(payload) > _MAX_SUMMARY_BYTES:
        raise ValueError('summary exceeds its byte bound')
    tmp = None
    try:
        with tempfile.NamedTemporaryFile('wb', dir=str(output.parent),
                                         prefix='.thin-selftest-', delete=False) as stream:
            tmp = Path(stream.name)
            stream.write(payload)
            stream.flush()
            os.fsync(stream.fileno())
        os.replace(tmp, output)
        tmp = None
    finally:
        if tmp is not None:
            tmp.unlink(missing_ok=True)


def _record_failure(output, stage, written):
    if output is None or written:
        return
    try:
        _write_summary(output, _summary(stage))
    except Exception:
        pass


def _write_sources(src):
    for directory in ('a', 'b'):
        (src / directory).mkdir(parents=True)
    files = {
        'a/same.c': 'int c_a(void) { return 1; }\n',
        'b/same.c': 'int c_b(void) { return 2; }\n',
        'a/same.cpp': 'int cpp_a(void) { return 3; }\n',
        'b/same.cpp': 'int cpp_b(void) { return 4; }\n',
        'main.cpp': (
            'extern "C" int c_a(void); extern "C" int c_b(void);\n'
            'int cpp_a(void); int cpp_b(void);\n'
            'int main() { return c_a() + c_b() + cpp_a() + cpp_b() - 10; }\n'
        ),
    }
    for name, content in files.items():
        (src / name).write_text(content, encoding='ascii', newline='\n')
    compiler_records = ''.join(f'{key}=${{{key}}}\\n' for key, _, _ in _COMPILER_TOOLS)
    (src / 'CMakeLists.txt').write_text(
        'cmake_minimum_required(VERSION 3.24)\n'
        'project(thin_selftest LANGUAGES C CXX)\n'
        # The legacy Android toolchain can set these as ordinary variables, not cache entries.
        f'file(WRITE "${{CMAKE_BINARY_DIR}}/{_COMPILER_WITNESS}" "{compiler_records}")\n'
        'set(CMAKE_ARCHIVE_OUTPUT_DIRECTORY "${CMAKE_BINARY_DIR}/archives")\n'
        'set(CMAKE_C_ARCHIVE_CREATE "<CMAKE_AR> qcT <TARGET> <LINK_FLAGS> <OBJECTS>")\n'
        'set(CMAKE_C_ARCHIVE_APPEND "<CMAKE_AR> qT <TARGET> <LINK_FLAGS> <OBJECTS>")\n'
        'set(CMAKE_CXX_ARCHIVE_CREATE "<CMAKE_AR> qcT <TARGET> <LINK_FLAGS> <OBJECTS>")\n'
        'set(CMAKE_CXX_ARCHIVE_APPEND "<CMAKE_AR> qT <TARGET> <LINK_FLAGS> <OBJECTS>")\n'
        'add_library(thin_c_lib STATIC a/same.c b/same.c)\n'
        'add_library(thin_cpp_lib STATIC a/same.cpp b/same.cpp)\n'
        'add_executable(thinmain main.cpp)\n'
        'target_link_libraries(thinmain PRIVATE thin_c_lib thin_cpp_lib)\n'
        'target_link_options(thinmain PRIVATE "-Wl,-Map,${CMAKE_BINARY_DIR}/thinmain.map")\n',
        encoding='ascii', newline='\n')


def _source_key(object_path):
    for suffix in ('a/same.c.o', 'b/same.c.o', 'a/same.cpp.o', 'b/same.cpp.o'):
        if object_path.endswith(suffix):
            return 'probe/' + suffix[:-2]
    return None


def _validate_capture(build, src, manifest, args, deadline):
    build_archives = [archive for archive in manifest['archives'] if archive.get('root') == 'build']
    if len(build_archives) != 2:
        _fail('synthetic build archive inventory is incomplete')
    query_outputs = {}
    object_sources = {}
    compiled = {}
    for archive in build_archives:
        path = archive['path']
        members = archive['members']
        if len(members) != 2 or len(set(members)) != 2:
            _fail('duplicate object paths were not preserved')
        if len({member.rsplit('/', 1)[-1] for member in members}) != 1:
            _fail('synthetic duplicate basenames were not preserved')
        output, _ = _run(['ninja', '-C', str(build), '-t', 'query', path], deadline,
                         args.max_bytes, 'thin self-test Ninja query',
                         capture_stderr=True, max_diagnostic_bytes=8192)
        query_outputs[path] = output
        objects = build_member_sources._archive_objects(output, path, set(members), build)
        for object_path in objects.values():
            source_key = _source_key(object_path)
            if source_key is None:
                _fail('synthetic Ninja object path is unexpected')
            source = src / source_key.removeprefix('probe/')
            if not source.is_file() or source.is_symlink():
                _fail('synthetic source is unavailable')
            object_sources[build / object_path] = source_key, ()
            compiled[source_key] = hashlib.sha256(source.read_bytes()).hexdigest()
    report = build_member_sources.capture(
        build, src, object_sources, compiled, args.max_bytes,
        lambda path: query_outputs[path])
    if len(report.get('archives', [])) != 2:
        _fail('synthetic source join is incomplete')
    for archive in report['archives']:
        members = archive.get('members')
        if (len(members) != 2 or
                any(row.get('member_sha256') != row.get('object_sha256') for row in members) or
                {row.get('member') for row in members} != {row.get('object_path') for row in members}):
            _fail('thin member and exact Ninja object join failed')
    return sum(len(archive['members']) for archive in report['archives'])


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--ndk', required=True, type=Path)
    parser.add_argument('--temp-root', required=True, type=Path)
    parser.add_argument('--output', required=True, type=Path)
    parser.add_argument('--max-bytes', required=True, type=int)
    parser.add_argument('--timeout-seconds', required=True, type=float)
    stage = 'environment'
    output = None
    summary_written = False
    work = None
    try:
        args = parser.parse_args()
        if type(args.max_bytes) is not int or args.max_bytes <= 0:
            _fail('invalid byte bound')
        if not math.isfinite(args.timeout_seconds) or args.timeout_seconds <= 0:
            _fail('invalid timeout')
        stage = 'environment'
        output_candidate = args.output
        _require_dir(output_candidate.parent, 'output directory')
        if output_candidate.exists() or output_candidate.is_symlink():
            _fail('output already exists')
        # Establish the validated fixed-schema destination before toolchain
        # checks so their failure stage can be retained without raw output.
        output = output_candidate
        stage = 'toolchain'

        def mark_stage(name):
            nonlocal stage
            stage = name
        ndk, toolchain = _check_ndk(args.ndk, mark_stage)
        stage = 'environment'
        temp_root = _require_dir(args.temp_root, 'temp root')
        deadline = time.monotonic() + args.timeout_seconds
        work = Path(tempfile.mkdtemp(dir=str(temp_root), prefix='thin-selftest-'))
        try:
            work = _require_dir(work, 'work directory')
            work.relative_to(temp_root)
            src, build = work / 'src', work / 'build'
            src.mkdir()
            _write_sources(src)
            stage = 'configure'
            _run(['cmake', '-S', str(src), '-B', str(build), '-G', 'Ninja',
                  '-DCMAKE_TOOLCHAIN_FILE=' + str(toolchain),
                  '-DANDROID_ABI=x86_64', '-DANDROID_PLATFORM=android-35',
                  '-DANDROID_STL=c++_shared', '-DCMAKE_BUILD_TYPE=Release'],
                 deadline, args.max_bytes, 'thin self-test configure',
                 capture_stderr=True, max_diagnostic_bytes=8192)
            stage = 'toolchain'
            _check_selected_toolchain(build, ndk, args.max_bytes, mark_stage)
            stage = 'build'
            _run(['cmake', '--build', str(build)], deadline, args.max_bytes,
                 'thin self-test build', capture_stderr=True, max_diagnostic_bytes=8192)
            stage = 'linker_map'
            maps = list(build.glob('thinmain.map'))
            if len(maps) != 1 or maps[0].is_symlink() or not maps[0].is_file():
                _fail('thin linker map is unavailable')
            if maps[0].stat().st_size == 0 or maps[0].stat().st_size > args.max_bytes:
                _fail('thin linker map exceeds its byte bound')
            validated = build / build_member_sources.VALIDATED_MAP_DIRECTORY
            linker_map.record(maps[0], args.max_bytes, validated, build, ndk)
            try:
                manifest = json.loads((validated / 'llama-simple.map.archives.json').read_text(
                    encoding='utf-8'))
            except (OSError, ValueError, UnicodeError):
                _fail('thin archive inventory is unavailable')
            if not isinstance(manifest, dict) or manifest.get('schema') != 2:
                _fail('thin archive inventory schema is unsupported')
            stage = 'object_source_join'
            member_count = _validate_capture(build, src, manifest, args, deadline)
            stage = 'summary'
            _write_summary(output, _summary('complete', passed=True, member_count=member_count))
            summary_written = True
            print('thin self-test passed: duplicate basenames mapped to exact Ninja objects')
        finally:
            if work is not None:
                shutil.rmtree(work, ignore_errors=True)
    except SystemExit as exc:
        if exc.code != 0:
            _record_failure(output, stage, summary_written)
            raise SystemExit('FAIL: thin self-test stopped at ' + stage) from None
        raise
    except Exception:
        _record_failure(output, stage, summary_written)
        _fail('thin self-test stopped at ' + stage)


if __name__ == '__main__':
    main()
