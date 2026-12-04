import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest

# The filesystem fixtures validate the Linux NDK path contract and run in the
# Ubuntu Android-probe suite; Windows has a separate native probe.
LINUX_NDK_FILESYSTEM_ONLY = unittest.skipIf(
    os.name == 'nt', 'Linux NDK filesystem fixtures run in the Ubuntu validation job')

from thin_archive_paths import is_build_member_path, normalize_member_path
from thin_archive_selftest import (
    _COMPILER_WITNESS, _check_ndk, _check_selected_toolchain, _summary, main,
)


class ThinArchivePathTests(unittest.TestCase):
    def test_normalizes_only_in_build_relative_parent_references(self):
        self.assertEqual(
            normalize_member_path('../CMakeFiles/lib.dir/a/same.o', 'archives/libx.a'),
            'CMakeFiles/lib.dir/a/same.o')
        self.assertEqual(
            normalize_member_path('../../CMakeFiles/lib.dir/a/same.o',
                                  'third_party/archives/libx.a'),
            'CMakeFiles/lib.dir/a/same.o')
        with self.assertRaises(ValueError):
            normalize_member_path('same.o', 'libx.a')

    def test_rejects_paths_that_are_unsafe_or_not_unique_object_paths(self):
        for member in (
            '', '/CMakeFiles/lib.dir/a.o', r'C:\build\a.o', 'CMakeFiles\\lib.dir\\a.o',
            '../../../outside/a.o', '../a.o', 'CMakeFiles/lib.dir/a.c',
            'CMakeFiles//lib.dir/a.o', 'CMakeFiles/./lib.dir/a.o',
            'CMakeFiles/ümlaut/a.o', 'CMakeFiles/lib.dir/a.o/../b.o',
        ):
            with self.subTest(member=member), self.assertRaises(ValueError):
                normalize_member_path(member, 'archives/libx.a')

    def test_rejects_unsafe_archive_paths(self):
        for archive in ('', '/tmp/lib.a', '../lib.a', 'dir/../lib.a', r'dir\lib.a',
                        'dir/lib.so', 'dir//lib.a'):
            with self.subTest(archive=archive), self.assertRaises(ValueError):
                normalize_member_path('objects/a.o', archive)

    def test_selftest_failure_summary_records_only_the_unverified_boundary(self):
        summary = _summary('linker_map')
        self.assertEqual(summary['result'], 'failed')
        self.assertEqual(summary['stage'], 'linker_map')
        self.assertEqual(summary['reason'], 'member_path_normalization_unverified')
        self.assertIsNone(summary['thin_supported'])
        self.assertIsNone(summary['duplicate_basename_preserved'])
        self.assertFalse(summary['raw_input_retained'])
        self.assertFalse(summary['raw_output_retained'])
        self.assertTrue(all(not isinstance(value, str) or '/' not in value
                            for value in summary.values()))

    @LINUX_NDK_FILESYSTEM_ONLY
    def test_early_toolchain_failures_write_fixed_substage_summaries(self):
        def metadata(ndk, revision='28.2.13676358'):
            ndk.mkdir()
            (ndk / 'source.properties').write_text(
                f'Pkg.Revision = {revision}\n', encoding='ascii')

        def llvm_directory(ndk):
            metadata(ndk)
            (ndk / 'toolchains' / 'llvm' / 'prebuilt' / 'linux-x86_64' / 'bin').mkdir(
                parents=True)

        def llvm_ar_only(ndk):
            llvm_directory(ndk)
            llvm = ndk / 'toolchains' / 'llvm' / 'prebuilt' / 'linux-x86_64' / 'bin'
            (llvm / 'llvm-ar').write_text('', encoding='ascii')

        def llvm_tools(ndk):
            llvm_ar_only(ndk)
            llvm = ndk / 'toolchains' / 'llvm' / 'prebuilt' / 'linux-x86_64' / 'bin'
            (llvm / 'clang').write_text('', encoding='ascii')

        cases = (
            ('ndk_root', lambda ndk: None, 'ndk_root', 'ndk_root_unverified'),
            ('ndk_metadata', lambda ndk: ndk.mkdir(), 'ndk_metadata',
             'ndk_metadata_unavailable'),
            ('ndk_version', lambda ndk: metadata(ndk, '0.0.0'), 'ndk_version',
             'ndk_revision_unverified'),
            ('ndk_llvm_bin', metadata, 'ndk_llvm_bin',
             'ndk_llvm_directory_unverified'),
            ('ndk_llvm_ar_missing', llvm_directory, 'ndk_llvm_ar_not_file',
             'ndk_tool_not_regular_file'),
            ('ndk_clang_missing', llvm_ar_only, 'ndk_clang_not_file',
             'ndk_tool_not_regular_file'),
            ('ndk_cmake_toolchain', llvm_tools, 'ndk_cmake_toolchain',
             'ndk_cmake_toolchain_unverified'),
        )
        for name, setup_ndk, expected_stage, expected_reason in cases:
            with self.subTest(stage=expected_stage), tempfile.TemporaryDirectory() as temporary:
                root = Path(temporary)
                build = root / 'build'
                build.mkdir()
                ndk = root / 'ndk'
                setup_ndk(ndk)
                output = build / f'{name}.json'
                argv = [
                    'thin_archive_selftest.py', '--ndk', str(ndk), '--temp-root', str(root),
                    '--output', str(output), '--max-bytes', '4096', '--timeout-seconds', '5',
                ]
                old_argv = sys.argv
                try:
                    sys.argv = argv
                    with self.assertRaises(SystemExit):
                        main()
                finally:
                    sys.argv = old_argv
                summary = json.loads(output.read_text(encoding='ascii'))
                self.assertEqual(summary['schema_version'], 1)
                self.assertEqual(summary['result'], 'failed')
                self.assertEqual(summary['stage'], expected_stage)
                self.assertEqual(summary['reason'], expected_reason)
                self.assertFalse(summary['raw_input_retained'])
                self.assertFalse(summary['raw_output_retained'])
                self.assertTrue(all(not isinstance(value, str) or '/' not in value
                                    for value in summary.values()))

    @LINUX_NDK_FILESYSTEM_ONLY
    def test_in_root_tool_symlinks_are_verified_canonically(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            build = root / 'build'
            build.mkdir()
            ndk = root / 'ndk'
            ndk.mkdir()
            (ndk / 'source.properties').write_text(
                'Pkg.Revision = 28.2.13676358\n', encoding='ascii')
            llvm = ndk / 'toolchains' / 'llvm' / 'prebuilt' / 'linux-x86_64' / 'bin'
            llvm.mkdir(parents=True)
            (llvm / 'llvm-ar-18').write_text('', encoding='ascii')
            (llvm / 'clang-18').write_text('', encoding='ascii')
            try:
                (llvm / 'clang++').symlink_to('clang-18')
                (llvm / 'llvm-ar').symlink_to('llvm-ar-18')
                (llvm / 'clang').symlink_to('clang-18')
            except (NotImplementedError, OSError):
                self.skipTest('symlink creation is unavailable')
            toolchain = ndk / 'build' / 'cmake' / 'android.toolchain.cmake'
            toolchain.parent.mkdir(parents=True)
            toolchain.write_text('', encoding='ascii')
            stages = []
            checked_ndk, checked_toolchain = _check_ndk(ndk, stages.append)
            self.assertEqual(checked_ndk, ndk)
            self.assertEqual(checked_toolchain, toolchain)
            self.assertIn('ndk_tools', stages)
            cache = build / 'CMakeCache.txt'
            cache.write_text(
                f'CMAKE_AR:FILEPATH={llvm / "llvm-ar"}\n'
                f'CMAKE_C_COMPILER:FILEPATH={llvm / "clang"}\n'
                f'CMAKE_CXX_COMPILER:FILEPATH={llvm / "clang++"}\n',
                encoding='utf-8')
            (build / _COMPILER_WITNESS).write_text(
                f'CMAKE_C_COMPILER={llvm / "clang"}\n'
                f'CMAKE_CXX_COMPILER={llvm / "clang++"}\n', encoding='utf-8')
            _check_selected_toolchain(build, ndk, 4096)

    @LINUX_NDK_FILESYSTEM_ONLY
    def test_unsafe_tool_symlinks_fail_with_path_free_codes(self):
        cases = (
            ('clang', 'outside', 'ndk_clang_symlink_unverified'),
            ('llvm-ar', 'missing', 'ndk_llvm_ar_symlink_unverified'),
        )
        for tool_name, target_kind, expected_stage in cases:
            with self.subTest(tool=tool_name, target=target_kind), \
                    tempfile.TemporaryDirectory() as temporary:
                root = Path(temporary)
                build = root / 'build'
                build.mkdir()
                ndk = root / 'ndk'
                ndk.mkdir()
                (ndk / 'source.properties').write_text(
                    'Pkg.Revision = 28.2.13676358\n', encoding='ascii')
                llvm = ndk / 'toolchains' / 'llvm' / 'prebuilt' / 'linux-x86_64' / 'bin'
                llvm.mkdir(parents=True)
                other_tool = 'llvm-ar' if tool_name == 'clang' else 'clang'
                (llvm / other_tool).write_text('', encoding='ascii')
                tool = llvm / tool_name
                if target_kind == 'outside':
                    target = root / 'outside-tool'
                    target.write_text('', encoding='ascii')
                else:
                    target = Path('missing-tool')
                try:
                    tool.symlink_to(target)
                except (NotImplementedError, OSError):
                    self.skipTest('symlink creation is unavailable')
                output = build / 'unsafe_tool_symlink.json'
                old_argv = sys.argv
                try:
                    sys.argv = [
                        'thin_archive_selftest.py', '--ndk', str(ndk), '--temp-root', str(root),
                        '--output', str(output), '--max-bytes', '4096', '--timeout-seconds', '5',
                    ]
                    with self.assertRaises(SystemExit):
                        main()
                finally:
                    sys.argv = old_argv
                summary = json.loads(output.read_text(encoding='ascii'))
                self.assertEqual(summary['stage'], expected_stage)
                self.assertEqual(summary['reason'], 'ndk_tool_symlink_unverified')
                self.assertFalse(summary['raw_input_retained'])
                self.assertFalse(summary['raw_output_retained'])
                self.assertTrue(all(not isinstance(value, str) or '/' not in value
                                    for value in summary.values()))

    def test_ndk_selftest_cli_imports_without_a_toolchain(self):
        script = Path(__file__).with_name('thin_archive_selftest.py')
        result = subprocess.run([sys.executable, str(script), '--help'],
                                capture_output=True, text=True)
        self.assertEqual(result.returncode, 0)

    def test_canonical_build_member_validation(self):
        self.assertTrue(is_build_member_path('CMakeFiles/lib.dir/a/same.o'))
        for member in ('same.o', '../same.o', '/same.o', 'CMakeFiles//same.o',
                       'CMakeFiles/./same.o', 'CMakeFiles/lib.dir/a.c', 'CMakeFiles/é/same.o'):
            with self.subTest(member=member):
                self.assertFalse(is_build_member_path(member))


@LINUX_NDK_FILESYSTEM_ONLY
class ToolchainSelectionTests(unittest.TestCase):
    def setUp(self):
        temporary = tempfile.TemporaryDirectory()
        self.addCleanup(temporary.cleanup)
        root = Path(temporary.name)
        self.build = root / 'build'
        self.build.mkdir()
        self.ndk = root / 'ndk'
        self.llvm = self.ndk / 'toolchains' / 'llvm' / 'prebuilt' / 'linux-x86_64' / 'bin'
        self.llvm.mkdir(parents=True)
        for name in ('llvm-ar', 'clang', 'clang++', 'other-tool'):
            (self.llvm / name).touch()
        self.ar = f'CMAKE_AR:FILEPATH={self.llvm / "llvm-ar"}\n'
        self.c = f'CMAKE_C_COMPILER={self.llvm / "clang"}\n'
        self.cxx = f'CMAKE_CXX_COMPILER={self.llvm / "clang++"}\n'
        self.cache = self.build / 'CMakeCache.txt'
        self.cache.write_text(self.ar, encoding='utf-8')
        self.witness = self.build / _COMPILER_WITNESS
        self.witness.write_text(self.c + self.cxx, encoding='utf-8')

    def assert_selection_failure(self, stage, reason, *, ndk=None):
        stages = []
        with self.assertRaises(SystemExit) as error:
            _check_selected_toolchain(self.build, ndk or self.ndk, 4096, stages.append)
        self.assertEqual(stages[-1], stage)
        self.assertNotIn('/', str(error.exception))
        summary = _summary(stages[-1])
        self.assertEqual(summary['reason'], reason)
        self.assertFalse(summary['raw_input_retained'])
        self.assertFalse(summary['raw_output_retained'])
        self.assertTrue(all(not isinstance(value, str) or '/' not in value
                            for value in summary.values()))

    def test_accepts_compilers_witnessed_without_cache_entries(self):
        _check_selected_toolchain(self.build, self.ndk, 4096)

    def test_requires_one_pinned_archiver_cache_entry(self):
        wrong = self.ar.replace('llvm-ar', 'other-tool')
        for contents, stage, reason in (
            (None, 'toolchain_cache', 'cmake_cache_unavailable'),
            ('', 'toolchain_ar_entry_missing', 'cmake_archiver_entry_missing'),
            (self.ar * 2, 'toolchain_ar_entry_ambiguous', 'cmake_archiver_entry_ambiguous'),
            (self.ar.replace('llvm-ar', 'missing'), 'toolchain_ar_path',
             'cmake_archiver_path_unverified'),
            (wrong, 'toolchain_ar_selected', 'ndk_archiver_not_selected'),
        ):
            with self.subTest(stage=stage):
                if contents is None:
                    self.cache.unlink()
                else:
                    self.cache.write_text(contents, encoding='utf-8')
                self.assert_selection_failure(stage, reason)
        self.assert_selection_failure('toolchain_llvm_bin', 'ndk_llvm_directory_unverified',
                                      ndk=self.ndk / 'missing')
        (self.llvm / 'llvm-ar').unlink()
        self.assert_selection_failure('toolchain_expected_ar', 'ndk_archiver_unverified')

    def test_requires_bounded_nonsymlink_witness(self):
        self.witness.unlink()
        self.assert_selection_failure('toolchain_compiler_witness',
                                      'cmake_compiler_witness_unavailable')
        self.witness.write_bytes(b'x' * 4097)
        self.assert_selection_failure('toolchain_compiler_witness',
                                      'cmake_compiler_witness_unavailable')
        target = self.build / 'other-witness'
        target.write_text(self.c + self.cxx, encoding='utf-8')
        self.witness.unlink()
        self.witness.symlink_to(target)
        self.assert_selection_failure('toolchain_compiler_witness',
                                      'cmake_compiler_witness_unavailable')

    def test_requires_exactly_one_value_for_each_compiler(self):
        for contents in (self.c, self.cxx, self.c * 2, self.c + self.cxx * 2,
                         self.c + 'CMAKE_CXX_COMPILER=\n', self.c + self.cxx.rstrip('\n')):
            with self.subTest(case=contents.count('\n')):
                self.witness.write_text(contents, encoding='utf-8')
                self.assert_selection_failure('toolchain_compiler_witness_format',
                                              'cmake_compiler_witness_malformed')

    def test_witness_requires_the_exact_pinned_compilers(self):
        (self.llvm / 'clang++').unlink()
        self.assert_selection_failure('toolchain_compiler_witness_path',
                                      'cmake_compiler_witness_path_unverified')
        (self.llvm / 'clang++').touch()
        # Another tool within LLVM bin is not enough to attribute either compiler.
        for contents in (self.c.replace('clang', 'other-tool') + self.cxx,
                         self.c + self.cxx.replace('clang++', 'clang')):
            self.witness.write_text(contents, encoding='utf-8')
            self.assert_selection_failure('toolchain_compilers_selected',
                                          'ndk_compilers_not_selected')
        (self.llvm / 'clang++').unlink()
        outside = self.build / 'outside-compiler'
        outside.touch()
        (self.llvm / 'clang++').symlink_to(outside)
        self.witness.write_text(self.c + self.cxx, encoding='utf-8')
        self.assert_selection_failure('toolchain_expected_compilers', 'ndk_compilers_unverified')

    def test_rejects_cxx_alias_even_with_same_resolved_target(self):
        for tool in ('clang', 'clang++'):
            (self.llvm / tool).unlink()
            (self.llvm / tool).symlink_to('other-tool')
        for alias in ('clang', './clang++'):
            wrong_cxx = self.cxx.replace('clang++', alias)
            with self.subTest(alias=alias, source='witness'):
                self.cache.write_text(self.ar, encoding='utf-8')
                self.witness.write_text(self.c + wrong_cxx, encoding='utf-8')
                self.assert_selection_failure('toolchain_compilers_selected',
                                              'ndk_compilers_not_selected')
            with self.subTest(alias=alias, source='cache'):
                self.witness.write_text(self.c + self.cxx, encoding='utf-8')
                self.cache.write_text(self.ar + wrong_cxx.replace('=', ':FILEPATH=', 1),
                                      encoding='utf-8')
                self.assert_selection_failure('toolchain_cxx_cache_conflict',
                                              'cmake_cxx_compiler_cache_conflicts_with_witness')

    def test_optional_compiler_cache_entries_must_agree_unambiguously(self):
        for label, compiler in (('c', self.c), ('cxx', self.cxx)):
            cache_line = compiler.replace('=', ':FILEPATH=', 1)
            for entry, suffix, reason in (
                (cache_line * 2, 'entry_ambiguous', 'entry_ambiguous'),
                (cache_line.replace(str(self.llvm), str(self.build)),
                 'path', 'path_unverified'),
                (cache_line.rstrip('\n') + '\x0bwrong\n', 'path', 'path_unverified'),
                (cache_line.split('=', 1)[0] + '\n', 'entry', 'entry_unverified'),
                (cache_line.split('=', 1)[0] + f'={self.llvm / "other-tool"}\n',
                 'cache_conflict', 'cache_conflicts_with_witness'),
            ):
                with self.subTest(language=label, failure=suffix):
                    self.cache.write_text(self.ar + entry, encoding='utf-8')
                    self.assert_selection_failure(f'toolchain_{label}_{suffix}',
                                                  f'cmake_{label}_compiler_{reason}')


if __name__ == '__main__':
    unittest.main()
