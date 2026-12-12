"""Synthetic CMake inputs and Clang witness output; no NDK or build required."""
from contextlib import redirect_stderr
import hashlib
import io
import json
import os
from pathlib import Path
import shlex
import sys
import tempfile
import unittest
from unittest.mock import patch

import capture_android_simd as simd
from vec_simd import EXP_CONDITIONS, MACRO_NAMES


@unittest.skipIf(os.name != 'posix', 'Android probe runs on Linux')
class AndroidSimdTest(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory(prefix='private path ')
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name).resolve()
        self.build, self.ndk = (self.root / name for name in ('build', 'ndk'))
        self.llvm = self.ndk / 'toolchains/llvm/prebuilt/linux-x86_64'
        self.clang = self.llvm / 'bin/clang++'
        self.clang.parent.mkdir(parents=True)
        (self.llvm / 'sysroot').mkdir()
        (self.ndk / 'source.properties').write_text('Pkg.Revision = 28.2.13676358\n')
        self.clang.touch(mode=0o700)
        self.cpu = self.build / '_deps/llama_cpp-src/ggml/src/ggml-cpu'
        self.cpu.mkdir(parents=True)
        vec = '\n'.join(('#if ' if i == 0 else '#elif ') + rule + (
            '\ninline static __m128 ggml_v_expf(__m128 x) { }' if i == 4 else '')
            for i, rule in enumerate(EXP_CONDITIONS)) + '\n#endif\n'
        (self.cpu / 'vec.h').write_text(vec)
        self.ops = self.cpu / 'ops.cpp'
        self.ops.write_text('private source text\n')
        for name, value in [('VEC_SHA256', vec), ('_OPS_SHA256', self.ops.read_text())]:
            pin = patch.object(simd, name, hashlib.sha256(value.encode()).hexdigest())
            pin.start()
            self.addCleanup(pin.stop)
        self.object = '_deps/llama_cpp-build/ggml/src/CMakeFiles/ggml-cpu.dir/ggml-cpu/ops.cpp.o'
        self.flags = ['--target=x86_64-none-linux-android35', f'--sysroot={self.llvm / "sysroot"}',
                      '-DPRIVATE_DEFINE=quoted value', '-I', str(self.cpu), '-O3', '-std=gnu++17',
                      '-mavx2', '-mfma', '-Werror=format-security']
        self.db = self.build / 'compile_commands.json'
        self.output = self.build / 'android-simd.json'

    def row(self, *, flags=None, driver=None, source=None, obj=None, **extra):
        source, obj = source or self.ops, obj or self.object
        args = [str(driver or self.clang), *(self.flags if flags is None else flags),
                '-o', obj, '-c', str(source)]
        return {'directory': str(self.build), 'file': str(source),
                'command': shlex.join(args), 'output': obj, **extra}

    def database(self, *rows):
        self.db.write_text(json.dumps(rows))

    def capture(self, *, max_output_bytes=8192):
        return simd.capture(self.build, self.ndk, 35, '28.2.13676358', self.output,
                            max_bytes=4096, max_output_bytes=max_output_bytes, timeout=10)

    @staticmethod
    def witness(*macros, api=35):
        return ('\nKOTOHA_WITNESS %d 19 0 1\n' % api + '\n'.join(
            '1' if name in macros else '0' for name in MACRO_NAMES)).encode('ascii')

    def test_exact_compile_input_and_redacted_schema(self):
        self.flags[5:5] = ['-Xclang', '-fno-pch-timestamp']
        self.database(self.row(source=self.cpu / 'not-ops.cpp', obj='unselected.o'), self.row())

        def run(argv, *limits, **options):
            self.assertEqual(argv[:-1], [str(self.clang), *self.flags, '-E', '-P', '-x', 'c++'])
            self.assertEqual(options['cwd'], self.build)
            self.assertEqual(limits[1], 8192)
            probe = Path(argv[-1]).read_text()
            self.assertNotIn('private source text', probe)
            self.assertNotIn('#include', probe)
            self.assertIn('#ifdef __FMA__\n1\n#else\n0\n#endif', probe)
            return self.witness('__SSE2__', '__AVX2__', '__FMA__'), 0

        with patch.object(simd, '_run', side_effect=run):
            report = self.capture()
        self.assertEqual(report, {
            'schema': 1, 'target': 'ggml-cpu', 'abi': 'x86_64', 'android_api': 35,
            'target_triple': 'x86_64-linux-android35', 'ndk_version': '28.2.13676358',
            'compiler': 'Clang', 'compiler_version': '19.0.1', 'vec_sha256': simd.VEC_SHA256,
            'ops_sha256': simd._OPS_SHA256, 'compile_input_sha256': hashlib.sha256(json.dumps(
                [str(self.build), shlex.split(self.row()['command'])],
                separators=(',', ':')).encode('ascii')).hexdigest(),
            'selected_branch': 'avx2',
            'macros': {name: name in ('__SSE2__', '__AVX2__', '__FMA__') for name in MACRO_NAMES},
        })
        text = self.output.read_text()
        self.assertEqual(json.loads(text), report)
        for raw in (str(self.root), 'PRIVATE_DEFINE', 'private source text', 'KOTOHA_WITNESS'):
            self.assertNotIn(raw, text)

    def test_parent_segments_resolve_only_within_build_or_ndk_roots(self):
        flags = self.flags.copy()
        flags[4] = str(self.cpu / 'unused' / '..')
        source = self.cpu / 'unused' / '..' / 'ops.cpp'
        obj = 'unused/../' + self.object
        row = self.row(flags=flags, source=source, obj=obj)
        row['directory'] = str(self.build / 'unused' / '..')
        self.database(row)
        with patch.object(simd, '_run', return_value=(self.witness('__SSE2__'), 0)):
            self.assertEqual(self.capture()['selected_branch'], 'sse2')
        self.output.unlink()

        flags[4] = str(self.root / 'outside')
        self.database(self.row(flags=flags))
        with patch.object(simd, '_run') as run:
            with self.assertRaisesRegex(
                    simd.CaptureError, 'outside allowed roots') as raised:
                self.capture()
            self.assertEqual(
                simd._failure_code(raised.exception), 'compile_input_path_outside_roots')
            run.assert_not_called()

    def test_branch_priority_and_complete_macro_witness(self):
        row = self.row()
        row['arguments'] = shlex.split(row.pop('command'))
        self.database(row)
        for features, branch in [
            (('__AVX512F__', '__AVX512DQ__', '__AVX2__', '__FMA__', '__SSE2__'), 'avx512'),
            (('__AVX2__', '__SSE2__'), 'sse2'), ((), 'none'),
        ]:
            with self.subTest(branch=branch), patch.object(simd, '_run', return_value=(self.witness(*features), 0)):
                self.assertEqual(self.capture()['selected_branch'], branch)
                self.output.unlink()
        for output in (self.witness()[:-2], self.witness() + b' 1', self.witness(api=34),
                       self.witness('__aarch64__', '__ARM_NEON')):
            with self.subTest(output=output), patch.object(simd, '_run', return_value=(output, 0)):
                with self.assertRaises(simd.CaptureError):
                    self.capture()
                self.assertFalse(self.output.exists())

    def test_missing_ambiguous_or_unsupported_input_never_invokes_clang(self):
        row = self.row()
        bad_flags = (self.flags[0], self.flags[1], '@private.rsp', '-include',
                     '-D__ANDROID_MIN_SDK_VERSION__=35', '-I')
        for rows in [(), (row, row), (row, self.row(obj='another.o')),
                     (self.row(source=self.cpu / 'other.cpp'),),
                     (row, self.row(file=str(self.cpu / 'wrong.cpp'), obj='another.o')),
                     (self.row(output='wrong.o'),), (self.row(arguments=[]),),
                     ({**row, 'command': '"' + row['command']},),
                     ({**row, 'command': row['command'] + ' ; private command'},),
                     (self.row(driver='/usr/bin/clang++'),),
                     (self.row(flags=self.flags[1:]),), (self.row(flags=self.flags[:1]),),
                     (self.row(flags=['--target=aarch64-linux-android35', *self.flags[1:]]),),
                     (self.row(flags=['--target=x86_64-linux-android34', *self.flags[1:]]),),
                     *((self.row(flags=[*self.flags, flag]),) for flag in bad_flags)]:
            with self.subTest(rows=rows), patch.object(simd, '_run') as run:
                self.database(*rows)
                with self.assertRaises(ValueError):
                    self.capture()
                run.assert_not_called()
                self.assertFalse(self.output.exists())
        self.database(row)
        self.ops.write_text('wrong bytes')
        with patch.object(simd, '_run') as run:
            with self.assertRaisesRegex(simd.CaptureError, 'pinned digest'):
                self.capture()
            run.assert_not_called()

    def test_failure_codes_are_allowlisted_and_do_not_echo_unknown_errors(self):
        self.assertEqual(
            simd._failure_code(simd.CaptureError('unsupported compile flag')),
            'compile_flag_unsupported',
        )
        self.assertEqual(
            simd._failure_code(simd.CaptureError('/private/unexpected detail')),
            'unclassified_capture_error',
        )
        for message, code in (
            ('empty compile input path', 'compile_input_path_missing'),
            ('unsupported compile input path form', 'compile_input_path_unsupported'),
            ('compile input path outside allowed roots', 'compile_input_path_outside_roots'),
        ):
            with self.subTest(message=message):
                self.assertEqual(simd._failure_code(simd.CaptureError(message)), code)
        self.assertEqual(
            simd._failure_code(ValueError('/private/input')),
            'malformed_or_unavailable_input',
        )

    def test_unsupported_flag_families_are_fixed_and_redacted(self):
        cases = (
            *((flag, 'compile_flag_driver_forwarding_unsupported') for flag in (
                '-Xclang', '-Xclang -O3', '-Xclang -O3 -fno-pch-timestamp',
                '-Xclang=-fno-pch-timestamp', '-Xlinker', '-Wl', '-Wl,foo', '-Wl=foo')),
            ('-fno-pch-timestamp', 'compile_flag_frontend_unsupported'),
            ('-fno-pch-timestamp -Xclang', 'compile_flag_frontend_unsupported'),
            ('-I -Xclang -fno-pch-timestamp include', 'compile_input_path_unsupported'),
            ('-Wbad=punctuation,token', 'compile_flag_warning_unsupported'),
            ('-munknown-target-feature', 'compile_flag_machine_unsupported'),
            ('-funknown-codegen-option', 'compile_flag_frontend_unsupported'),
            ('-O4', 'compile_flag_optimization_unsupported'),
            ('-g99', 'compile_flag_debug_unsupported'),
            ('-std=unknown', 'compile_flag_language_standard_unsupported'),
            ('-custom-option', 'compile_flag_other_unsupported'),
        )
        for flag, expected in cases:
            with self.subTest(flag=flag):
                self.database(self.row(flags=[*self.flags, *flag.split()]))
                with patch.object(simd, '_run') as run:
                    with self.assertRaises(simd.CaptureError) as raised:
                        self.capture()
                    self.assertEqual(simd._failure_code(raised.exception), expected)
                    for token in flag.split():
                        self.assertNotIn(token, str(raised.exception))
                    run.assert_not_called()

    def test_unsupported_flag_cli_report_contains_only_fixed_category(self):
        self.database(self.row(flags=[*self.flags, '-Xclang']))
        stderr = io.StringIO()
        failure_path = self.build / 'failure-reason.json'
        argv = [
            'capture_android_simd.py', '--build', str(self.build), '--ndk', str(self.ndk),
            '--api', '35', '--ndk-version', '28.2.13676358', '--output', str(self.output),
            '--failure-output', str(failure_path), '--max-bytes', '4096',
            '--max-output-bytes', '128', '--timeout-seconds', '10',
        ]
        with patch.object(sys, 'argv', argv), redirect_stderr(stderr), \
                self.assertRaises(SystemExit) as exc:
            simd.main()
        self.assertEqual(exc.exception.code, 1)
        self.assertEqual(stderr.getvalue(), 'FAIL: Android SIMD capture failed\n')
        failure = json.loads(failure_path.read_text())
        self.assertEqual(failure, {
            'schema_version': 1, 'stage': 'android_simd_capture',
            'command_id': 'android_simd',
            'reason_code': 'compile_flag_driver_forwarding_unsupported',
            'raw_input_retained': False, 'raw_output_retained': False,
        })
        for raw in (str(self.root), '-Xclang', 'PRIVATE_DEFINE'):
            self.assertNotIn(raw, json.dumps(failure))

    def test_bounded_tool_and_cli_failure_do_not_disclose_raw_text(self):
        self.database(self.row())
        self.clang.write_text('#!/bin/sh\nprintf "%09000dPRIVATE_STDOUT" 0\n'
                              'printf "PRIVATE_STDERR %s\\n" "$*" >&2\nexit 1\n')
        self.output.write_text('stale report')
        stderr = io.StringIO()
        with patch.object(sys, 'argv', [
            'capture_android_simd.py', '--build', str(self.build), '--ndk', str(self.ndk),
            '--api', '35', '--ndk-version', '28.2.13676358', '--output', str(self.output),
            '--failure-output', str(self.build / 'failure-reason.json'),
            '--max-bytes', '4096', '--max-output-bytes', '128', '--timeout-seconds', '10',
        ]), redirect_stderr(stderr), self.assertRaises(SystemExit) as exc:
            simd.main()
        self.assertEqual(exc.exception.code, 1)
        self.assertFalse(self.output.exists())
        self.assertEqual(stderr.getvalue(), 'FAIL: Android SIMD capture failed\n')
        failure = json.loads((self.build / 'failure-reason.json').read_text())
        self.assertEqual(failure, {
            'schema_version': 1,
            'stage': 'android_simd_capture',
            'command_id': 'android_simd',
            'reason_code': 'preprocessor_failed',
            'raw_input_retained': False,
            'raw_output_retained': False,
        })
        for raw in (str(self.root), 'PRIVATE_STDOUT', 'PRIVATE_STDERR'):
            self.assertNotIn(raw, json.dumps(failure))


if __name__ == '__main__':
    unittest.main()
