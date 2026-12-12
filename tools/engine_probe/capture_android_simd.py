"""Witness the pinned ggml_v_expf branch with the Android ops.cpp compile flags."""
import argparse
import hashlib
import json
import math
import os
from pathlib import Path
import re
import shlex
import tempfile
import time

from capture_ndk_member_debug import _run
from linker_contribution_audit import _decode, _read
from safe_command import positive_int, write_report
from vec_simd import CaptureError, MACRO_NAMES, VEC_SHA256, conditions, fail, selected_branch

_CPU = Path('ggml/src/ggml-cpu')
_OPS_SHA256 = '071c64257e4b625abd22e7c4670290d8477e220c8e684871b8d9c16abf867a73'
_LLVM = Path('toolchains/llvm/prebuilt/linux-x86_64')
_TRIPLE = re.compile(r'--target=x86_64(?:-none|-unknown)?-linux-android([1-9][0-9]{0,2})')
_VERSION = r'[0-9]{1,9}\.[0-9]{1,9}\.[0-9]{1,9}'
_CLANG_MACROS = ('__clang_major__', '__clang_minor__', '__clang_patchlevel__')
_GUARDS = ('__clang__', '__cplusplus', '__ANDROID__', '__x86_64__',
           '__ANDROID_MIN_SDK_VERSION__', *_CLANG_MACROS)
_FAILURE_CODES = {
    'invalid witness configuration': 'invalid_configuration',
    'NDK toolchain directory or package revision mismatch': 'ndk_toolchain_mismatch',
    'unexpected pinned source directory': 'pinned_source_path_mismatch',
    'vec.h or ops.cpp does not match its pinned digest': 'pinned_source_hash_mismatch',
    'invalid compile database': 'compile_database_invalid',
    'invalid compile database row': 'compile_database_invalid',
    'invalid compile working directory': 'compile_working_directory_invalid',
    'empty compile input path': 'compile_input_path_missing',
    'unsupported compile input path form': 'compile_input_path_unsupported',
    'compile input path outside allowed roots': 'compile_input_path_outside_roots',
    'unsupported shell syntax in compile input': 'compile_command_unsupported',
    'invalid compile command representation': 'compile_command_invalid',
    'invalid compile arguments': 'compile_command_invalid',
    'incomplete or inconsistent CMake Ninja compile input': 'compile_input_mismatch',
    'ambiguous or inconsistent compile output': 'compile_input_mismatch',
    'ops.cpp compile input missing or ambiguous': 'compile_input_ambiguous',
    'compile source or ggml-cpu object mismatch': 'compile_input_mismatch',
    'compile command does not select the configured NDK Clang CXX driver': 'ndk_compiler_mismatch',
    'invalid NDK Clang executable': 'ndk_compiler_mismatch',
    'invalid or reserved compile macro argument': 'compile_macro_unsupported',
    'compile target is not the expected Android x86_64 API': 'android_target_mismatch',
    'invalid or ambiguous NDK sysroot': 'ndk_sysroot_mismatch',
    'unsupported compile flag': 'compile_flag_unsupported',
    'unsupported driver-forwarding compile flag': 'compile_flag_driver_forwarding_unsupported',
    'unsupported warning compile flag': 'compile_flag_warning_unsupported',
    'unsupported machine compile flag': 'compile_flag_machine_unsupported',
    'unsupported frontend compile flag': 'compile_flag_frontend_unsupported',
    'unsupported optimization compile flag': 'compile_flag_optimization_unsupported',
    'unsupported debug compile flag': 'compile_flag_debug_unsupported',
    'unsupported language-standard compile flag': 'compile_flag_language_standard_unsupported',
    'unsupported other compile flag': 'compile_flag_other_unsupported',
    'incomplete target flags': 'compile_target_flags_incomplete',
    'NDK Clang preprocessing failed or exceeded its bounds': 'preprocessor_failed',
    'invalid or incomplete compiler witness': 'compiler_witness_invalid',
    'unexpected Android x86_64 compiler target or branch': 'compiler_target_or_branch_unexpected',
    'ggml_v_expf definition missing or ambiguous': 'pinned_vec_branch_invalid',
    'unbalanced vec.h conditional': 'pinned_vec_branch_invalid',
    'ggml_v_expf definition is not on a preprocessor branch': 'pinned_vec_branch_invalid',
    'pinned ggml_v_expf branch chain mismatch': 'pinned_vec_branch_invalid',
    'unsupported vec.h condition': 'pinned_vec_branch_invalid',
    'unknown ggml_v_expf branch': 'pinned_vec_branch_invalid',
}
# Only replay reviewed flag families. In particular no general driver forwarding,
# response/config files, forced headers, plugins, or additional inputs.
_FLAG = re.compile(
    r'-W(?!l(?:=|$))[\w-]+(?:=[\w-]+)?|-O[0-3szg]|-g(?:[0-3]|gdb)?|-std=(?:gnu|c)\+\+\w+'
    r'|-m(?:arch|tune)=(?!native$)[\w-]+|-mfpmath=sse'
    r'|-m(?:no-)?(?:sse[234]?(?:\.[12])?|ssse3|avx\w*|fma|f16c|bmi2?|popcnt)'
    r'|-f(?:no-)?(?:PIC|pic|PIE|pie|exceptions|rtti|omit-frame-pointer|addrsig'
    r'|(?:data|function)-sections|(?:asynchronous-)?unwind-tables|stack-protector(?:-strong|-all)?'
    r'|(?:fast|finite|unsafe)-math(?:-only|-optimizations)?|math-errno|strict-aliasing'
    r'|visibility-inlines-hidden|signed-char)|-fvisibility=(?:hidden|default|protected)'
    r'|-ffp-contract=(?:off|on|fast)|-flto(?:=thin)?|-pthread|-no-canonical-prefixes', re.ASCII)


def _text(value):
    return isinstance(value, str) and value.isprintable() and bool(value.strip())


def _path(value, base, roots):
    if not _text(value):
        fail('empty compile input path')
    if value.startswith(('-', '@')):
        fail('unsupported compile input path form')
    path = Path(value)
    # Normalize parent segments and symlinks before enforcing the input-root boundary.
    resolved = (path if path.is_absolute() else base / path).resolve()
    if not any(resolved.is_relative_to(root) for root in roots):
        fail('compile input path outside allowed roots')
    return resolved


def _args(row):
    if 'arguments' not in row and _text(row.get('command')):
        # shlex handles CMake's POSIX quoting, not shell expansion or operators.
        if re.search(r'[;&|<>$`*?\[\]~#()]', row['command']):
            fail('unsupported shell syntax in compile input')
        args = shlex.split(row['command'])
    elif 'command' not in row and isinstance(row.get('arguments'), list):
        args = row['arguments']
    else:
        fail('invalid compile command representation')
    if not args or not all(map(_text, args)):
        fail('invalid compile arguments')
    return args


def _unsupported_flag_family(flag):
    # Report only a closed category; the flag token and command stay private.
    if flag == '-Wl' or flag.startswith(('-X', '-Wl,', '-Wl=')):
        return 'driver-forwarding'
    if flag.startswith('-W'):
        return 'warning'
    if flag.startswith('-m'):
        return 'machine'
    if flag.startswith('-f'):
        return 'frontend'
    if flag.startswith('-O'):
        return 'optimization'
    if flag.startswith('-g'):
        return 'debug'
    if flag.startswith('-std='):
        return 'language-standard'
    return 'other'


def _compile_input(rows, build, source, llvm, api):
    if not isinstance(rows, list):
        fail('invalid compile database')
    selected, objects = [], set()
    allowed_roots = (build.resolve(), llvm.resolve())
    for row in rows:
        if not isinstance(row, dict) or not _text(row.get('directory')):
            fail('invalid compile database row')
        cwd = Path(row['directory'])
        if not cwd.is_absolute():
            fail('invalid compile working directory')
        cwd = cwd.resolve()
        path = _path(row.get('file'), cwd, allowed_roots)
        args = _args(row)
        if (len(args) < 5 or args[-4::2] != ['-o', '-c']
                or _path(args[-1], cwd, allowed_roots) != path):
            fail('incomplete or inconsistent CMake Ninja compile input')
        obj = _path(args[-3], cwd, allowed_roots)
        if (obj in objects or ('output' in row
                               and _path(row['output'], cwd, allowed_roots) != obj)):
            fail('ambiguous or inconsistent compile output')
        objects.add(obj)
        if path.resolve() == source:
            selected.append((args, cwd, path, obj))
    if len(selected) != 1:
        fail('ops.cpp compile input missing or ambiguous')
    args, cwd, path, obj = selected[0]
    target_dir = obj.parent.parent if obj.parent.name == 'ggml-cpu' else obj.parent
    if (cwd != build or path != source or obj.name != 'ops.cpp.o'
            or target_dir.parts[-2:] != ('CMakeFiles', 'ggml-cpu.dir')
            or not obj.is_relative_to(build / '_deps/llama_cpp-build')):
        fail('compile source or ggml-cpu object mismatch')
    compiler = llvm / 'bin/clang++'
    if Path(args[0]) != compiler:
        fail('compile command does not select the configured NDK Clang CXX driver')
    binary = compiler.resolve(strict=True)
    if (binary.parent != compiler.parent or not re.fullmatch(r'clang(?:\+\+|-[0-9]+)?', binary.name)
            or not binary.is_file() or not os.access(binary, os.X_OK)):
        fail('invalid NDK Clang executable')

    flags = args[1:-4]
    target_seen = sysroot_seen = False
    options = iter(flags)
    for flag in options:
        if flag == '-Xclang' and next(options, None) == '-fno-pch-timestamp':
            continue
        kind = next((opt for opt in ('-D', '-U', '-I', '-isystem', '-iquote')
                     if flag.startswith(opt)), '')
        value = flag[len(kind):] or next(options, None)
        if value is None:
            fail('incomplete target flags')
        if kind in ('-D', '-U'):
            name = value.split('=', 1)[0] if kind == '-D' else value
            if (not re.fullmatch(r'[A-Za-z_][A-Za-z_0-9]*', name)
                    or name in _GUARDS or name.startswith('KOTOHA_WITNESS')):
                fail('invalid or reserved compile macro argument')
        elif kind:
            _path(value, cwd, allowed_roots)
        elif flag.startswith('--target='):
            match = _TRIPLE.fullmatch(flag)
            if target_seen or not match or int(match[1]) != api:
                fail('compile target is not the expected Android x86_64 API')
            target_seen = True
        elif flag.startswith('--sysroot='):
            sysroot = llvm / 'sysroot'
            if (sysroot_seen or Path(flag.partition('=')[2]) != sysroot
                    or not sysroot.is_dir() or sysroot.resolve() != sysroot):
                fail('invalid or ambiguous NDK sysroot')
            sysroot_seen = True
        elif not _FLAG.fullmatch(flag):
            fail(f'unsupported {_unsupported_flag_family(flag)} compile flag')
    if not (target_seen and sysroot_seen):
        fail('incomplete target flags')
    digest = hashlib.sha256(json.dumps([str(cwd), args], separators=(',', ':')).encode('ascii'))
    return compiler, flags, digest.hexdigest()


def _preprocess(compiler, flags, build, deadline, max_output_bytes):
    # Emit both outcomes so truncated output cannot turn a defined macro false.
    witness = ('#if defined(__clang__) && defined(__cplusplus) && defined(__ANDROID__) '
               '&& defined(__x86_64__)\nKOTOHA_WITNESS __ANDROID_MIN_SDK_VERSION__ '
               + ' '.join(_CLANG_MACROS) + '\n#endif\n')
    witness += ''.join(f'#ifdef {name}\n1\n#else\n0\n#endif\n' for name in MACRO_NAMES)
    with tempfile.TemporaryDirectory() as tmp:
        probe = Path(tmp) / 'witness.cpp'
        probe.write_text(witness, encoding='ascii')
        try:
            output, _ = _run([str(compiler), *flags, '-E', '-P', '-x', 'c++', str(probe)],
                             deadline, max_output_bytes, 'NDK Clang preprocessing',
                             capture_stderr=True, max_diagnostic_bytes=1, cwd=build,
                             env={'LC_ALL': 'C'})
        except ValueError:
            fail('NDK Clang preprocessing failed or exceeded its bounds')
    fields = output.decode('ascii').split()
    if (len(fields) != 5 + len(MACRO_NAMES) or fields[0] != 'KOTOHA_WITNESS'
            or any(not re.fullmatch(r'0|[1-9][0-9]{0,2}', field) for field in fields[1:5])
            or fields[2] == '0' or any(value not in ('0', '1') for value in fields[5:])):
        fail('invalid or incomplete compiler witness')
    return int(fields[1]), '.'.join(fields[2:5]), dict(zip(MACRO_NAMES, (v == '1' for v in fields[5:])))


def capture(build, ndk, api, ndk_version, output, *, max_bytes, max_output_bytes, timeout):
    if (not 1 <= api <= 999 or not re.fullmatch(_VERSION, ndk_version)
            or min(max_bytes, max_output_bytes) < 1 or not math.isfinite(timeout) or timeout <= 0):
        fail('invalid witness configuration')
    build, ndk = (p.resolve(strict=True) for p in (build, ndk))
    llvm = ndk / _LLVM
    if (not llvm.is_dir() or (llvm / 'bin').resolve() != llvm / 'bin'
            or re.findall(r'(?m)^\s*Pkg\.Revision\s*[:=]\s*(.*?)\s*$',
                          _read(ndk / 'source.properties', max_bytes).decode('ascii')) != [ndk_version]):
        fail('NDK toolchain directory or package revision mismatch')
    cpu = build / '_deps/llama_cpp-src' / _CPU
    if cpu.resolve(strict=True) != cpu:
        fail('unexpected pinned source directory')
    vec, ops = (_read(cpu / name, max_bytes) for name in ('vec.h', 'ops.cpp'))
    if hashlib.sha256(vec).hexdigest() != VEC_SHA256 or hashlib.sha256(ops).hexdigest() != _OPS_SHA256:
        fail('vec.h or ops.cpp does not match its pinned digest')
    ordered = conditions(vec.decode('utf-8'))
    rows = _decode(_read(build / 'compile_commands.json', max_bytes))
    compiler, flags, digest = _compile_input(rows, build, cpu / 'ops.cpp', llvm, api)
    actual_api, version, macros = _preprocess(compiler, flags, build,
                                              time.monotonic() + timeout, max_output_bytes)
    selected = selected_branch(ordered, {name for name, defined in macros.items() if defined})
    if actual_api != api or selected not in ('avx512', 'avx2', 'sse2', 'none'):
        fail('unexpected Android x86_64 compiler target or branch')
    report = {'schema': 1, 'target': 'ggml-cpu', 'abi': 'x86_64', 'android_api': actual_api,
              'target_triple': f'x86_64-linux-android{actual_api}', 'ndk_version': ndk_version,
              'compiler': 'Clang', 'compiler_version': version, 'vec_sha256': VEC_SHA256,
              'ops_sha256': _OPS_SHA256, 'compile_input_sha256': digest,
              'macros': macros, 'selected_branch': selected}
    write_report(output, report)
    return report


def _failure_code(error):
    if isinstance(error, CaptureError):
        return _FAILURE_CODES.get(str(error), 'unclassified_capture_error')
    if isinstance(error, ValueError):
        return 'malformed_or_unavailable_input'
    if isinstance(error, OSError):
        return 'io_or_tool_unavailable'
    if isinstance(error, RuntimeError):
        return 'runtime_tool_error'
    return 'unexpected_internal_error'


class _Parser(argparse.ArgumentParser):
    def error(self, _message):
        self.exit(2, 'FAIL: Android SIMD capture failed: invalid arguments\n')


def main():
    parser = _Parser(description=__doc__)
    for name in ('build', 'ndk', 'output'):
        parser.add_argument('--' + name, type=Path, required=True)
    parser.add_argument('--api', type=positive_int, required=True)
    parser.add_argument('--ndk-version', required=True)
    parser.add_argument('--failure-output', type=Path, required=True)
    for name in ('max-bytes', 'max-output-bytes'):
        parser.add_argument('--' + name, type=positive_int, required=True)
    parser.add_argument('--timeout-seconds', type=float, required=True)
    args = parser.parse_args()
    success_path, failure_path = args.output.resolve(), args.failure_output.resolve()
    if success_path == failure_path or success_path.parent != failure_path.parent:
        parser.error('success and failure reports must be distinct files in one directory')
    try:
        args.output.unlink(missing_ok=True)
        args.failure_output.unlink(missing_ok=True)
        capture(args.build, args.ndk, args.api, args.ndk_version, args.output,
                max_bytes=args.max_bytes, max_output_bytes=args.max_output_bytes,
                timeout=args.timeout_seconds)
    except Exception as exc:
        reason = _failure_code(exc)
        try:
            write_report(args.failure_output, {
                'schema_version': 1,
                'stage': 'android_simd_capture',
                'command_id': 'android_simd',
                'reason_code': reason,
                'raw_input_retained': False,
                'raw_output_retained': False,
            })
        except OSError:
            pass
        parser.exit(1, 'FAIL: Android SIMD capture failed\n')


if __name__ == '__main__':
    main()
