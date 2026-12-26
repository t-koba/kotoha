import hashlib
import json
import re
from pathlib import Path
import tempfile
import unittest

from linker_map import record


class LinkerMapTests(unittest.TestCase):
    def setUp(self):
        self.temporary = tempfile.TemporaryDirectory()
        self.root = Path(self.temporary.name)
        self.build = self.root / 'build'
        self.ndk = self.root / 'ndk'
        self.build.mkdir()
        self.ndk.mkdir()
        self.map_path = self.build / 'llama-simple.map.pending'
        self.output_dir = self.build / 'validated-linker-map'
        self.build_archive = self.build / '_deps' / 'llama' / 'libllama.a'
        self.build_archive_rel = self.build_archive.relative_to(self.build)
        self.build_archive.parent.mkdir(parents=True)
        self.build_archive.write_bytes(b'linked llama archive')
        self.ndk_archive = self.ndk / 'toolchains' / 'libc++_static.a'
        self.ndk_archive.parent.mkdir(parents=True)
        self.ndk_archive.write_bytes(b'linked NDK C++ archive')

    def tearDown(self):
        self.temporary.cleanup()

    def write_map(self, content=None):
        if content is None:
            archive = self.build_archive_rel
            content = (
                '  62d18 62d18 10 4 .text\n'
                f'  62d18 62d18 4 4 {archive}(../../CMakeFiles/llama.dir/llama.cpp.o):(.text.llama)\n'
                f'  62d1c 62d1c 4 4 .text {archive}(../../CMakeFiles/llama.dir/llama-context.cpp.o):(.text)\n'
                f'  62d20 62d20 8 4 {self.ndk_archive}(string.cpp.o):(.text)\n'
                '  0 0 0 1 .unused\n'
                '  62d28 72d28 8 2 .rodata\n'
                f'  62d28 72d28 4 4 .rodata {self.ndk_archive}(locale.cpp.o):(.rodata)\n'
                f'  62d2c 72d2c 2 2 {self.ndk_archive}(wchar.cpp.o):(.rodata)\n'
                f'  62d2e 72d2e 2 2 {archive}(../../CMakeFiles/llama.dir/llama.cpp.o):(.rodata.llama)\n'
            )
        self.map_path.write_text(content, encoding='utf-8')

    def capture(self, max_bytes=4096, map_name='llama-simple'):
        return record(self.map_path, max_bytes, self.output_dir, self.build, self.ndk, map_name)

    def test_map_name_is_validated_and_applied_to_all_private_evidence_files(self):
        self.write_map()
        self.capture(map_name='kotoha-runtime')

        self.assertTrue((self.output_dir / 'kotoha-runtime.map').is_file())
        self.assertTrue((self.output_dir / 'kotoha-runtime.map.sha256.json').is_file())
        self.assertTrue((self.output_dir / 'kotoha-runtime.map.archives.json').is_file())
        self.assertTrue((self.output_dir / 'kotoha-runtime.map.contributions.json').is_file())

        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            build, ndk = root / 'build', root / 'ndk'
            build.mkdir(); ndk.mkdir()
            path = build / 'runtime.map.pending'
            path.write_text('map', encoding='utf-8')
            with self.assertRaisesRegex(ValueError, 'map name is invalid'):
                record(path, 4096, build / 'validated', build, ndk, '../runtime')

    def test_publishes_map_and_exact_selected_archive_hashes_together(self):
        self.write_map()
        expected_bytes = self.map_path.read_bytes()

        result = self.capture()

        map_bytes = (self.output_dir / 'llama-simple.map').read_bytes()
        manifest = json.loads((self.output_dir / 'llama-simple.map.archives.json').read_text())
        self.assertEqual(map_bytes, expected_bytes)
        self.assertEqual(result, {'size': len(map_bytes), 'sha256': hashlib.sha256(map_bytes).hexdigest()})
        self.assertEqual(json.loads((self.output_dir / 'llama-simple.map.sha256.json').read_text()), result)
        self.assertEqual(manifest['link_map'], result)
        self.assertEqual(manifest['schema'], 2)
        self.assertFalse(self.map_path.exists())
        self.assertEqual(manifest['archives'], [
            {
                'root': 'build',
                'path': '_deps/llama/libllama.a',
                'size': self.build_archive.stat().st_size,
                'sha256': hashlib.sha256(self.build_archive.read_bytes()).hexdigest(),
                'members': ['CMakeFiles/llama.dir/llama-context.cpp.o', 'CMakeFiles/llama.dir/llama.cpp.o'],
            },
            {
                'root': 'ndk',
                'path': 'toolchains/libc++_static.a',
                'size': self.ndk_archive.stat().st_size,
                'sha256': hashlib.sha256(self.ndk_archive.read_bytes()).hexdigest(),
                'git_blob_sha1': 'e9b63b079edd8087c7912936b003b5e4d4f1ae6d',
                'members': ['locale.cpp.o', 'string.cpp.o', 'wchar.cpp.o'],
            },
        ])
        contributions = json.loads(
            (self.output_dir / 'llama-simple.map.contributions.json').read_text())
        self.assertEqual(contributions['schema'], 4)
        self.assertEqual(contributions['link_map'], result)
        self.assertEqual(contributions['output_sections'], [
            {'line': 1, 'name': '.text', 'vma_start': 0x62d18, 'vma_end': 0x62d28,
             'lma_start': 0x62d18, 'lma_end': 0x62d28},
            {'line': 5, 'name': '.unused', 'vma_start': 0, 'vma_end': 0,
             'lma_start': 0, 'lma_end': 0},
            {'line': 6, 'name': '.rodata', 'vma_start': 0x62d28, 'vma_end': 0x62d30,
             'lma_start': 0x72d28, 'lma_end': 0x72d30},
        ])
        build, ndk = contributions['archives']
        for mapped, inventoried in zip((build, ndk), manifest['archives']):
            identity = {key: value for key, value in mapped.items() if key not in ('counts', 'contributions')}
            self.assertEqual(identity, {key: value for key, value in inventoried.items() if key != 'members'})
            self.assertEqual(sorted({row['member'] for row in mapped['contributions']}), inventoried['members'])
        self.assertEqual(build['counts'], {'members': 2, 'contributions': 3})
        self.assertEqual(ndk['counts'], {'members': 3, 'contributions': 3})
        self.assertEqual(build['contributions'], [
            {
                'line': 2, 'section_line': 1, 'member': 'CMakeFiles/llama.dir/llama.cpp.o',
                'output_section': '.text', 'input_section': '.text.llama',
                'vma': '0x62d18', 'lma': '0x62d18',
                'size_bytes': 4, 'align_bytes': 4,
            },
            {
                'line': 3, 'section_line': 1, 'member': 'CMakeFiles/llama.dir/llama-context.cpp.o',
                'output_section': '.text', 'input_section': '.text',
                'vma': '0x62d1c', 'lma': '0x62d1c',
                'size_bytes': 4, 'align_bytes': 4,
            },
            {
                'line': 9, 'section_line': 6, 'member': 'CMakeFiles/llama.dir/llama.cpp.o',
                'output_section': '.rodata', 'input_section': '.rodata.llama',
                'vma': '0x62d2e', 'lma': '0x72d2e',
                'size_bytes': 2, 'align_bytes': 2,
            },
        ])
        self.assertEqual(ndk['contributions'], [
            {
                'line': 4, 'section_line': 1, 'member': 'string.cpp.o',
                'output_section': '.text', 'input_section': '.text',
                'vma': '0x62d20', 'lma': '0x62d20',
                'size_bytes': 8, 'align_bytes': 4,
            },
            {
                'line': 7, 'section_line': 6, 'member': 'locale.cpp.o',
                'output_section': '.rodata', 'input_section': '.rodata',
                'vma': '0x62d28', 'lma': '0x72d28',
                'size_bytes': 4, 'align_bytes': 4,
            },
            {
                'line': 8, 'section_line': 6, 'member': 'wchar.cpp.o',
                'output_section': '.rodata', 'input_section': '.rodata',
                'vma': '0x62d2c', 'lma': '0x72d2c',
                'size_bytes': 2, 'align_bytes': 2,
            },
        ])

    def test_retains_unused_output_sections_and_points_to_immediate_header(self):
        self.write_map(
            '  100 100 20 4 .text\n'
            f'  104 104 4 4 {self.build_archive_rel}(../../CMakeFiles/test.dir/text.o):(.text)\n'
            '  0 0 0 1 .unused\n'
            '  200 200 8 4 .other\n'
            f'  200 200 4 4 {self.build_archive_rel}(../../CMakeFiles/test.dir/other.o):(.other)\n'
        )
        self.capture()

        contributions = json.loads(
            (self.output_dir / 'llama-simple.map.contributions.json').read_text())
        self.assertEqual(contributions['output_sections'], [
            {'line': 1, 'name': '.text', 'vma_start': 0x100, 'vma_end': 0x120,
             'lma_start': 0x100, 'lma_end': 0x120},
            {'line': 3, 'name': '.unused', 'vma_start': 0, 'vma_end': 0,
             'lma_start': 0, 'lma_end': 0},
            {'line': 4, 'name': '.other', 'vma_start': 0x200, 'vma_end': 0x208,
             'lma_start': 0x200, 'lma_end': 0x208},
        ])
        [mapped] = contributions['archives']
        self.assertEqual(
            [(row['line'], row['section_line'], row['output_section']) for row in mapped['contributions']],
            [(2, 1, '.text'), (5, 4, '.other')],
        )

    def test_captures_non_libcxx_ndk_archive_without_requiring_libcxx(self):
        archive = self.ndk_archive.with_name('libunwind.a')
        archive.write_bytes(b'unwind archive')
        self.write_map('  100 100 4 4 .text\n'
                       f'  100 100 4 4 {archive}(unwind.o):(.text)\n')
        self.capture()

        contributions = json.loads(
            (self.output_dir / 'llama-simple.map.contributions.json').read_text())
        [mapped] = contributions['archives']
        self.assertEqual((mapped['root'], mapped['path']), ('ndk', 'toolchains/libunwind.a'))
        self.assertEqual([row['member'] for row in mapped['contributions']], ['unwind.o'])

    def test_captures_elf_identifier_input_section_name(self):
        self.write_map(
            '  100 100 20 4 .text\n'
            f'  100 100 4 4 {self.build_archive_rel}(../../CMakeFiles/test.dir/member.o):(__lcxx_override)\n'
        )
        self.capture()

        contributions = json.loads(
            (self.output_dir / 'llama-simple.map.contributions.json').read_text())
        [mapped] = contributions['archives']
        [row] = mapped['contributions']
        self.assertEqual(row['input_section'], '__lcxx_override')
        self.assertEqual(row['output_section'], '.text')

    def test_tracks_non_dot_output_section_and_ignores_indented_symbol(self):
        self.write_map(
            '  100 100 20 4 .text\n'
            '  104 104 0 1                 _global_symbol\n'
            f'  108 108 4 4         {self.build_archive_rel}(../../CMakeFiles/test.dir/text.o):(.text)\n'
            '  200 200 8 4 __lcxx_override\n'
            f'  200 200 4 4         {self.build_archive_rel}(../../CMakeFiles/test.dir/override.o):(__lcxx_override)\n'
        )
        self.capture()

        contributions = json.loads(
            (self.output_dir / 'llama-simple.map.contributions.json').read_text())
        [mapped] = contributions['archives']
        self.assertEqual(
            [(row['output_section'], row['input_section'])
             for row in mapped['contributions']],
            [('.text', '.text'), ('__lcxx_override', '__lcxx_override')],
        )

    def test_rejects_contribution_outside_non_dot_output_section_range(self):
        self.write_map(
            '  100 100 20 4 .text\n'
            '  200 200 8 4 __lcxx_override\n'
            f'  208 208 4 4         {self.build_archive_rel}(../../CMakeFiles/test.dir/override.o):(__lcxx_override)\n'
        )
        with self.assertRaisesRegex(
                RuntimeError, 'outside enclosing output section range') as raised:
            self.capture()

        message = str(raised.exception)
        self.assertIn("output='__lcxx_override'[15]", message)
        self.assertIn('vma=after, lma=after', message)
        self.assertNotIn(str(self.root), message)
        self.assertFalse(self.output_dir.exists())

    def test_ignores_lld_map_column_heading_before_contributions(self):
        self.write_map(
            'VMA LMA Size Align Out     In      Symbol\n'
            '  100 100 20 4 .text\n'
            f'  104 104 4 4 {self.build_archive_rel}(../../CMakeFiles/test.dir/member.o):(.text)\n'
        )
        self.capture()

        contributions = json.loads(
            (self.output_dir / 'llama-simple.map.contributions.json').read_text())
        [mapped] = contributions['archives']
        [row] = mapped['contributions']
        self.assertEqual(row['output_section'], '.text')

    def test_rejects_malformed_non_dot_header_instead_of_reusing_section(self):
        self.write_map(
            '  100 100 20 4 .text\n'
            '  100 100 20 x __other extra\n'
            f'  104 104 4 4 {self.build_archive_rel}(../../CMakeFiles/test.dir/member.o):(.text)\n'
        )
        with self.assertRaisesRegex(RuntimeError, 'malformed output section header'):
            self.capture()
        self.assertFalse(self.output_dir.exists())

    def test_rejects_malformed_header_with_crlf(self):
        content = (
            '  100 100 20 4 .text\r\n'
            '  100 100 20 .data\r\n'
            f'  104 104 4 4 {self.build_archive_rel}(../../CMakeFiles/test.dir/member.o):(.text)\r\n'
        )
        self.map_path.write_bytes(content.encode('utf-8'))
        with self.assertRaisesRegex(RuntimeError, 'output section header'):
            self.capture()
        self.assertFalse(self.output_dir.exists())

    def test_rejects_missing_or_out_of_root_archive_without_publishing(self):
        outside = self.root / 'outside.a'
        outside.write_bytes(b'not in build or NDK')
        cases = (
            ('_deps/missing.a', 'archive is missing'),
            (outside, 'archive escapes configured roots'),
        )
        for index, (reference, message) in enumerate(cases):
            with self.subTest(case=index):
                self.map_path.unlink(missing_ok=True)
                self.write_map('  1000 1000 4 4 .text\n'
                               f'  1000 1000 4 4 {reference}(../../CMakeFiles/test.dir/member.o):(.text)\n')
                with self.assertRaisesRegex(RuntimeError, message) as raised:
                    self.capture()
                self.assertNotIn(str(outside), str(raised.exception))
                self.assertFalse(self.output_dir.exists())

    def test_rejects_parent_traversal_and_maps_without_archive_rows(self):
        self.write_map('  1000 1000 4 4 .text\n'
                       '  1000 1000 4 4 ../outside.a(../../CMakeFiles/test.dir/member.o):(.text)\n')
        with self.assertRaisesRegex(RuntimeError, 'parent traversal'):
            self.capture()
        self.assertFalse(self.output_dir.exists())

        self.map_path.unlink(missing_ok=True)
        self.write_map('  1000 1000 4 4 .text <internal>:(.text)\n')
        with self.assertRaisesRegex(RuntimeError, 'no archive-member rows'):
            self.capture()
        self.assertFalse(self.output_dir.exists())

    def test_rejects_archive_rows_without_a_valid_section_mapping(self):
        build = self.build_archive_rel
        cases = (
            (f'  62d20 62d20 8 4 {self.ndk_archive}(string.cpp.o):(.text)\n',
             'missing enclosing output section'),
            ('  62d20 62d20 10 4 .text\n'
             f'  62d20 62d20 4 4 .rodata {build}(../../CMakeFiles/llama.dir/llama.cpp.o):(.text)\n',
             'explicit output section disagrees with enclosing section'),
            ('  62d20 62d20 10 4 .text\n'
             f'  62d20 62d20 4 4 {build}(../../CMakeFiles/llama.dir/llama.cpp.o):(bad/name)\n',
             'malformed archive input section'),
            ('  62d20 62d20 10 4 .text\n'
             f'  62d20 62d20 4 4 {build}(../../CMakeFiles/llama.dir/llama.cpp.o):(.text) junk\n',
             'malformed archive input section'),
            ('  62d20 62d20 10 4 .text\n'
             f'  62d20 62d20 4 nope {build}(../../CMakeFiles/llama.dir/llama.cpp.o):(.text)\n',
             'malformed archive contribution address/size/alignment'),
            ('  62d20 62d20 10 4 .text\n'
             f'  62d20 62d20 4 4 {build}(../../../escape.o):(.text)\n',
             'malformed archive member'),
        )
        for content, message in cases:
            with self.subTest(content=content):
                self.write_map(content)
                with self.assertRaisesRegex(RuntimeError, re.escape(message)):
                    self.capture()
                self.assertFalse(self.output_dir.exists())

    def test_malformed_input_section_diagnostic_is_bounded_and_path_safe(self):
        name = '.bad/name' + ('x' * 80)
        self.write_map(
            '  100 100 20 4 .text\n'
            f'  104 104 4 4 {self.build_archive_rel}(../../CMakeFiles/test.dir/member.o):({name})\n'
        )
        with self.assertRaisesRegex(RuntimeError, 'malformed archive input section') as raised:
            self.capture()
        message = str(raised.exception)
        self.assertIn("candidate='.bad?name" + ('x' * 55) + "'", message)
        self.assertIn('name_length=89', message)
        self.assertNotIn('/bad/name', message)
        self.assertNotIn(str(self.root), message)
        self.assertLess(len(message), 256)
        self.assertFalse(self.output_dir.exists())

        self.write_map(
            '  100 100 20 4 .text\n'
            f'  104 104 4 4 {self.build_archive_rel}(../../CMakeFiles/test.dir/member.o): .text\n'
        )
        with self.assertRaisesRegex(RuntimeError, "shape=': .AAAA'"):
            self.capture()
        self.assertFalse(self.output_dir.exists())

    def test_rejects_malformed_header_instead_of_reusing_previous_section(self):
        for header in (
                '100 100 20 4 .bad/name',
                '100 100 20 4 __bad/name',
                'nope 100 20 4 .data',
                '100 100 20 .data'):
            with self.subTest(header=header):
                self.write_map(
                    '  100 100 20 4 .text\n'
                    f'  {header}\n'
                    f'  104 104 4 4 {self.build_archive_rel}(../../CMakeFiles/test.dir/member.o):(.text)\n'
                )
                with self.assertRaisesRegex(RuntimeError, 'output section header'):
                    self.capture()
                self.assertFalse(self.output_dir.exists())

    def test_ignores_standalone_section_directive_before_valid_contributions(self):
        self.write_map(
            '.text\n'
            '  100 100 20 4 .text\n'
            f'  104 104 4 4 {self.build_archive_rel}(../../CMakeFiles/test.dir/member.o):(.text)\n'
        )
        self.capture()

        contributions = json.loads(
            (self.output_dir / 'llama-simple.map.contributions.json').read_text())
        [mapped] = contributions['archives']
        self.assertEqual((mapped['root'], mapped['path']),
                         ('build', self.build_archive_rel.as_posix()))
        self.assertEqual([row['member'] for row in mapped['contributions']], ['CMakeFiles/test.dir/member.o'])
        self.assertEqual(mapped['contributions'][0]['line'], 3)
        self.assertEqual(mapped['contributions'][0]['output_section'], '.text')

    def test_rejects_build_archive_contribution_outside_either_enclosing_range(self):
        cases = (
            ('ff', '200', '4', 'before', 'within'),
            ('100', '1ff', '4', 'within', 'before'),
            ('10e', '200', '4', 'after', 'within'),
            ('100', '20e', '4', 'within', 'after'),
            ('f0', '1f0', '30', 'crosses', 'crosses'),
        )
        for vma, lma, size, vma_position, lma_position in cases:
            with self.subTest(vma=vma, lma=lma, size=size):
                self.write_map('  100 200 10 4 .text\n'
                               f'  {vma} {lma} {size} 4 {self.build_archive_rel}(../../CMakeFiles/test.dir/member.o):(.text)\n')
                with self.assertRaisesRegex(RuntimeError, 'outside enclosing output section range') as raised:
                    self.capture()
                message = str(raised.exception)
                self.assertIn(f'vma={vma_position}', message)
                self.assertIn(f'lma={lma_position}', message)
                self.assertIn("output='.text'[5]", message)
                self.assertIn("input='.text'[5]", message)
                self.assertNotIn(str(self.root), message)
                self.assertNotIn('member.o', message)
                self.assertNotIn('0x', message)
                self.assertLess(len(message), 256)
                self.assertFalse(self.output_dir.exists())

    def test_range_diagnostic_truncates_long_section_labels(self):
        output_section = '.' + ('output' * 20)
        input_section = 'input' * 20
        self.write_map(
            f'  100 200 10 4 {output_section}\n'
            f'  100 1ff 4 4 {self.build_archive_rel}(../../CMakeFiles/test.dir/member.o):({input_section})\n'
        )
        with self.assertRaisesRegex(RuntimeError, 'outside enclosing output section range') as raised:
            self.capture()
        message = str(raised.exception)
        self.assertIn(f'output={output_section[:32]!r}[{len(output_section)}]', message)
        self.assertIn(f'input={input_section[:32]!r}[{len(input_section)}]', message)
        self.assertIn('vma=within, lma=before', message)
        self.assertNotIn(str(self.root), message)
        self.assertNotIn('member.o', message)
        self.assertNotIn('0x', message)
        self.assertLess(len(message), 256)
        self.assertFalse(self.output_dir.exists())

    def test_rejects_incomplete_build_mapping_even_with_other_valid_contributions(self):
        for member in ('../../CMakeFiles/llama.dir/llama.cpp.o', '../../CMakeFiles/test.dir/unmapped.cpp.o'):
            with self.subTest(member=member):
                self.write_map()
                with self.map_path.open('a', encoding='utf-8') as stream:
                    stream.write(f'  62d28 72d28 2 2 {self.build_archive_rel}({member})\n')
                with self.assertRaisesRegex(RuntimeError, 'missing archive input section'):
                    self.capture()
                self.assertFalse(self.output_dir.exists())

    def test_contribution_byte_bound_includes_entire_artifact(self):
        self.write_map()
        map_size = self.map_path.stat().st_size
        self.capture()
        output_name = 'llama-simple.map.contributions.json'
        artifact_size = (self.output_dir / output_name).stat().st_size
        self.assertGreater(artifact_size - 1, map_size)

        self.output_dir = self.build / 'validated-tight'
        self.write_map()
        with self.assertRaisesRegex(RuntimeError, 'archive contribution metadata exceeds configured linker-map byte bound'):
            self.capture(max_bytes=artifact_size - 1)
        self.assertFalse(self.output_dir.exists())
        self.assertEqual(list(self.build.glob('.linker-map-*')), [])

        self.write_map()
        self.capture(max_bytes=artifact_size)
        self.assertEqual((self.output_dir / output_name).stat().st_size, artifact_size)

    def test_rejects_invalid_map_bounds_and_symlink_map(self):
        self.write_map()
        for limit in (0, -1, True):
            with self.subTest(limit=limit), self.assertRaisesRegex(ValueError, 'positive integer'):
                record(self.map_path, limit, self.output_dir / f'invalid-{limit}', self.build, self.ndk)
        with self.assertRaisesRegex(RuntimeError, 'exceeds configured byte bound'):
            self.capture(max_bytes=1)
        self.map_path.unlink(missing_ok=True)
        target = self.build / 'map-target'
        target.write_text('map', encoding='utf-8')
        try:
            self.map_path.symlink_to(target)
        except (OSError, NotImplementedError) as exc:
            self.skipTest(f'symlinks unavailable: {exc}')
        with self.assertRaisesRegex(RuntimeError, 'not a regular file'):
            self.capture()
        self.assertFalse(self.output_dir.exists())

    def test_rejects_empty_and_missing_maps(self):
        self.map_path.write_bytes(b'')
        with self.assertRaisesRegex(RuntimeError, 'empty'):
            self.capture()
        self.assertFalse(self.output_dir.exists())

        self.map_path.unlink(missing_ok=True)
        with self.assertRaisesRegex(RuntimeError, 'missing'):
            self.capture()
        self.assertFalse(self.output_dir.exists())


if __name__ == '__main__':
    unittest.main()
