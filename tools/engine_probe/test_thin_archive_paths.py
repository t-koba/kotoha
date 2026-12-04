import json
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest

from thin_archive_paths import is_build_member_path, normalize_member_path
from thin_archive_selftest import _check_ndk, _check_selected_toolchain, _summary, main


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
            (llvm / 'clang++').write_text('', encoding='ascii')
            try:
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
            _check_selected_toolchain(build, ndk, 4096)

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

    def test_toolchain_selection_failures_have_path_free_substages(self):
        missing_stages = {
            'toolchain_ar_entry_missing': 0,
            'toolchain_c_entry_missing': 1,
            'toolchain_cxx_entry_missing': 2,
        }
        ambiguous_stages = {
            'toolchain_ar_entry_ambiguous': 0,
            'toolchain_c_entry_ambiguous': 1,
            'toolchain_cxx_entry_ambiguous': 2,
        }
        path_stages = {
            'toolchain_ar_path': 0,
            'toolchain_c_path': 1,
            'toolchain_cxx_path': 2,
        }
        reasons = (
            ('toolchain_cache', 'cmake_cache_unavailable'),
            ('toolchain_ar_entry_missing', 'cmake_archiver_entry_missing'),
            ('toolchain_c_entry_missing', 'cmake_c_compiler_entry_missing'),
            ('toolchain_cxx_entry_missing', 'cmake_cxx_compiler_entry_missing'),
            ('toolchain_ar_entry_ambiguous', 'cmake_archiver_entry_ambiguous'),
            ('toolchain_c_entry_ambiguous', 'cmake_c_compiler_entry_ambiguous'),
            ('toolchain_cxx_entry_ambiguous', 'cmake_cxx_compiler_entry_ambiguous'),
            ('toolchain_ar_path', 'cmake_archiver_path_unverified'),
            ('toolchain_c_path', 'cmake_c_compiler_path_unverified'),
            ('toolchain_cxx_path', 'cmake_cxx_compiler_path_unverified'),
            ('toolchain_llvm_bin', 'ndk_llvm_directory_unverified'),
            ('toolchain_expected_ar', 'ndk_archiver_unverified'),
            ('toolchain_ar_selected', 'ndk_archiver_not_selected'),
            ('toolchain_compilers_selected', 'ndk_compilers_not_selected'),
        )
        keys = ('CMAKE_AR', 'CMAKE_C_COMPILER', 'CMAKE_CXX_COMPILER')

        def write_cache(build, root, *, target_index=None, mode=None):
            lines = []
            for index, key in enumerate(keys):
                if mode == 'missing' and index == target_index:
                    break
                if target_index is not None and index > target_index:
                    break
                tool = root / f'tool-{index}'
                if mode == 'path' and index == target_index:
                    tool = root / f'missing-{index}'
                else:
                    tool.write_text('', encoding='ascii')
                line = f'{key}:FILEPATH={tool}\n'
                lines.append(line)
                if mode == 'ambiguous' and index == target_index:
                    lines.append(line)
                if target_index is not None and index == target_index:
                    break
            (build / 'CMakeCache.txt').write_text(''.join(lines), encoding='utf-8')

        def summary_for_failure(build, ndk):
            stages = []
            with self.assertRaises(SystemExit):
                _check_selected_toolchain(build, ndk, 4096, stages.append)
            self.assertTrue(stages)
            return _summary(stages[-1])

        for expected_stage, expected_reason in reasons:
            with self.subTest(stage=expected_stage), tempfile.TemporaryDirectory() as temporary:
                root = Path(temporary)
                build = root / 'build'
                build.mkdir()
                ndk = root / 'ndk'
                if expected_stage == 'toolchain_cache':
                    pass
                elif expected_stage in missing_stages:
                    write_cache(build, root, target_index=missing_stages[expected_stage],
                                mode='missing')
                elif expected_stage in ambiguous_stages:
                    write_cache(build, root, target_index=ambiguous_stages[expected_stage],
                                mode='ambiguous')
                elif expected_stage in path_stages:
                    write_cache(build, root, target_index=path_stages[expected_stage],
                                mode='path')
                elif expected_stage == 'toolchain_llvm_bin':
                    write_cache(build, root)
                else:
                    llvm = ndk / 'toolchains' / 'llvm' / 'prebuilt' / 'linux-x86_64' / 'bin'
                    llvm.mkdir(parents=True)
                    tool_names = ('clang', 'clang++', 'wrong-ar')
                    if expected_stage != 'toolchain_expected_ar':
                        tool_names = ('llvm-ar',) + tool_names
                    for name in tool_names:
                        (llvm / name).write_text('', encoding='ascii')
                    ar = llvm / ('wrong-ar' if expected_stage in
                                 ('toolchain_expected_ar', 'toolchain_ar_selected') else
                                 'llvm-ar')
                    c = (root / 'outside-compiler' if expected_stage ==
                         'toolchain_compilers_selected' else llvm / 'clang')
                    if c.parent == root:
                        c.write_text('', encoding='ascii')
                    cache = build / 'CMakeCache.txt'
                    cache.write_text(
                        f'CMAKE_AR:FILEPATH={ar}\n'
                        f'CMAKE_C_COMPILER:FILEPATH={c}\n'
                        f'CMAKE_CXX_COMPILER:FILEPATH={llvm / "clang++"}\n',
                        encoding='utf-8')
                summary = summary_for_failure(build, ndk)
                self.assertEqual(summary['stage'], expected_stage)
                self.assertEqual(summary['reason'], expected_reason)
                self.assertFalse(summary['raw_input_retained'])
                self.assertFalse(summary['raw_output_retained'])
                self.assertTrue(all(not isinstance(value, str) or '/' not in value
                                    for value in summary.values()))

    def test_selftest_requires_the_pinned_ndk_archiver_and_compilers(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            build = root / 'build'
            ndk = root / 'ndk'
            llvm_bin = ndk / 'toolchains' / 'llvm' / 'prebuilt' / 'linux-x86_64' / 'bin'
            build.mkdir()
            llvm_bin.mkdir(parents=True)
            tools = {name: llvm_bin / name for name in ('llvm-ar', 'clang', 'clang++')}
            for tool in tools.values():
                tool.write_text('', encoding='ascii')
            cache = build / 'CMakeCache.txt'
            cache.write_text(''.join(f'{key}:FILEPATH={tools[name]}\n' for key, name in (
                ('CMAKE_AR', 'llvm-ar'), ('CMAKE_C_COMPILER', 'clang'),
                ('CMAKE_CXX_COMPILER', 'clang++'))), encoding='utf-8')
            _check_selected_toolchain(build, ndk, 4096)
            cache.write_text(cache.read_text().replace(str(tools['llvm-ar']), str(tools['clang'])),
                             encoding='utf-8')
            with self.assertRaises(SystemExit):
                _check_selected_toolchain(build, ndk, 4096)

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


if __name__ == '__main__':
    unittest.main()
