"""Exercise the standalone reader with normalized fixtures only."""
from copy import deepcopy
import hashlib
import json
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest

from linker_contribution_audit import AuditError, audit


_BUILD_PATH = '_deps/engine with space/libengine.a'
_LINK_INPUTS = (
    'bin/llama-simple:\n'
    '  input: CXX_EXECUTABLE_LINKER__llama-simple_Release\n'
    '    CMakeFiles/simple.cpp.o\n'
    f'    | {_BUILD_PATH}\n'
    '    libunused.a\n'
    '    || ordering.a\n'
    '  validations:\n'
    '    validator.a\n'
    '  outputs:\n'
    '    llama-simple\n'
)


class LinkerContributionAuditTests(unittest.TestCase):
    def setUp(self):
        temporary = tempfile.TemporaryDirectory()
        self.addCleanup(temporary.cleanup)
        self.build = Path(temporary.name)
        normalized = self.build / 'validated-linker-map'
        normalized.mkdir()
        self.files = {name: normalized / f'llama-simple.map.{name}.json'
                      for name in ('sha256', 'archives', 'contributions')}
        self.files['link-inputs'] = self.build / 'link-inputs.txt'
        self.limit = 4096

        map_id = {'size': 100, 'sha256': 'a' * 64}
        engine = {'root': 'build', 'path': _BUILD_PATH, 'size': 4096, 'sha256': 'b' * 64}
        ndk = {'root': 'ndk', 'path': 'toolchains/libc++_static.a', 'size': 12000,
               'sha256': 'c' * 64, 'git_blob_sha1': 'd' * 40}
        # Two sections may have the same name. The second one ends at the ELF64 limit.
        sections = [
            {'line': 2, 'name': '.text', 'vma_start': 0x100, 'vma_end': 0x110,
             'lma_start': 0x200, 'lma_end': 0x210},
            {'line': 8, 'name': '.text', 'vma_start': (1 << 64) - 1, 'vma_end': 1 << 64,
             'lma_start': 0, 'lma_end': 1},
        ]
        row = {'line': 4, 'section_line': 2, 'member': 'CMakeFiles/engine.dir/simple.cpp.o', 'output_section': '.text',
               'input_section': '.text.simple', 'vma': '0x102', 'lma': '0x202',
               'size_bytes': 3, 'align_bytes': 1}
        self.records = {
            'sha256': deepcopy(map_id),
            'archives': {'schema': 2, 'link_map': deepcopy(map_id), 'archives': [
                {**engine, 'members': ['CMakeFiles/engine.dir/simple.cpp.o']}, {**ndk, 'members': ['string.cpp.o']},
            ]},
            'contributions': {
                'schema': 4,
                'scope': 'link-map input-section contributions for all selected build and NDK archives; '
                         'build thin-archive members identified by unique relative object paths, '
                         'NDK members by name only',
                'link_map': deepcopy(map_id),
                'output_sections': sections,
                'archives': [
                    {**engine, 'counts': {'members': 1, 'contributions': 2}, 'contributions': [
                        row, {**row, 'line': 5, 'vma': '0x110', 'lma': '0x210', 'size_bytes': 0},
                    ]},
                    {**ndk, 'counts': {'members': 1, 'contributions': 1}, 'contributions': [
                        {**row, 'line': 9, 'section_line': 8, 'member': 'string.cpp.o',
                         'vma': '0xffffffffffffffff', 'lma': '0x0', 'size_bytes': 1},
                    ]},
                ],
            },
        }
        for name, record in self.records.items():
            self.write(name, record)
        self.files['link-inputs'].write_bytes(_LINK_INPUTS.encode())

    def write(self, name, record):
        self.files[name].write_bytes((json.dumps(record, indent=2) + '\n').encode())

    def run_cli(self):
        script = Path(__file__).with_name('linker_contribution_audit.py')
        return subprocess.run([sys.executable, str(script), str(self.build),
                               '--max-bytes', str(self.limit)], capture_output=True, text=True)

    def reject_change(self, name, path, value, message):
        record = deepcopy(self.records[name])
        parent = record
        for key in path[:-1]:
            parent = parent[key]
        parent[path[-1]] = value
        self.write(name, record)
        try:
            with self.assertRaisesRegex(AuditError, message):
                audit(self.build, self.limit)
        finally:
            self.write(name, self.records[name])

    def test_reports_full_file_digest_size_and_observed_counts(self):
        data = self.files['contributions'].read_bytes()
        result = self.run_cli()
        self.assertEqual((result.returncode, result.stderr), (0, ''))
        self.assertEqual(json.loads(result.stdout), {
            'schema': 2,
            'counts': {'archives': 2, 'build_archives': 1, 'ndk_archives': 1,
                       'members': 2, 'contributions': 3, 'output_sections': 2},
            'contributions': {'size': len(data), 'sha256': hashlib.sha256(data).hexdigest()},
            # The only path is the safe relative archive identity; raw map/source paths are excluded.
            'members': [
                dict(root='build', path=_BUILD_PATH, archive_size=4096, archive_sha256='b' * 64,
                     member='CMakeFiles/engine.dir/simple.cpp.o', contributions=2, nonzero_contributions=1,
                     output_sections=['.text']),
                dict(root='ndk', path='toolchains/libc++_static.a', archive_size=12000,
                     archive_sha256='c' * 64, member='string.cpp.o', contributions=1,
                     nonzero_contributions=1, output_sections=['.text']),
            ],
        })
        self.files['contributions'].write_bytes(data + b' \n')
        self.assertEqual(audit(self.build, self.limit)['contributions'], {
            'size': len(data) + 2, 'sha256': hashlib.sha256(data + b' \n').hexdigest(),
        })

    def test_aggregates_by_archive_and_member_with_deterministic_order(self):
        manifest = self.records['archives']
        record = self.records['contributions']
        engine, ndk = manifest['archives']
        build_rows, ndk_rows = record['archives']
        nonzero, zero = build_rows['contributions']
        text = record['output_sections'][0]
        record['output_sections'] += [dict(text, line=10, name='.data'),
                                      dict(text, line=12, name='.unused')]
        build_rows['contributions'] += [
            dict(nonzero, line=6),
            dict(nonzero, line=11, section_line=10, output_section='.data'),
            dict(zero, line=13, section_line=12, output_section='.unused'),
            dict(zero, line=14, section_line=12, output_section='.unused',
                 member='CMakeFiles/engine.dir/first.o'),
        ]
        engine['members'].append('CMakeFiles/engine.dir/first.o')
        build_rows['counts'] = dict(members=2, contributions=6)

        # A common member name does not merge entries from different paths or roots.
        manifest['archives'].append(dict(engine, path='libunused.a', members=['CMakeFiles/engine.dir/simple.cpp.o']))
        record['archives'].append(dict(build_rows, path='libunused.a',
                                       counts=dict(members=1, contributions=1),
                                       contributions=[dict(nonzero, line=7)]))
        ndk.update(path=_BUILD_PATH, members=['simple.cpp.o'])
        ndk_rows['path'] = _BUILD_PATH
        ndk_rows['contributions'][0]['member'] = 'simple.cpp.o'

        expected = [
            dict(root='build', path=_BUILD_PATH, archive_size=4096, archive_sha256='b' * 64,
                 member='CMakeFiles/engine.dir/first.o', contributions=1, nonzero_contributions=0, output_sections=[]),
            dict(root='build', path=_BUILD_PATH, archive_size=4096, archive_sha256='b' * 64,
                 member='CMakeFiles/engine.dir/simple.cpp.o', contributions=5, nonzero_contributions=3,
                 output_sections=['.data', '.text']),
            dict(root='build', path='libunused.a', archive_size=4096, archive_sha256='b' * 64,
                 member='CMakeFiles/engine.dir/simple.cpp.o', contributions=1, nonzero_contributions=1,
                 output_sections=['.text']),
            dict(root='ndk', path=_BUILD_PATH, archive_size=12000, archive_sha256='c' * 64,
                 member='simple.cpp.o', contributions=1, nonzero_contributions=1,
                 output_sections=['.text']),
        ]
        for order in ('original', 'reversed'):
            with self.subTest(order=order):
                self.write('archives', manifest)
                self.write('contributions', record)
                self.assertEqual(audit(self.build, 2 * self.limit)['members'], expected)
            manifest['archives'].reverse()
            record['archives'].reverse()
            engine['members'].reverse()

    def test_rejects_digest_identity_inventory_and_member_corruption(self):
        archives = self.records['archives']['archives']
        for name, path, value, message in (
            ('sha256', ('sha256',), 'G' * 64, 'invalid link-map digest'),
            ('sha256', ('sha256',), '0' * 64, 'link-map identity mismatch'),
            ('contributions', ('link_map', 'size'), 101, 'link-map identity mismatch'),
            ('contributions', ('archives', 0, 'sha256'), 'f' * 64, 'archive inventory or identity mismatch'),
            ('archives', ('archives', 0, 'size'), 1024, 'archive inventory or identity mismatch'),
            ('archives', ('archives', 1, 'git_blob_sha1'), 'e' * 40, 'archive inventory or identity mismatch'),
            ('archives', ('archives', 0, 'path'), '../libengine.a', 'invalid archive identity'),
            ('archives', ('archives',), archives + archives[:1], 'duplicate archive in inventory'),
            ('archives', ('archives',), archives[:1], 'archive inventory or identity mismatch'),
            ('contributions', ('archives',), self.records['contributions']['archives'][:1],
             'archive inventory or identity mismatch'),
            ('archives', ('archives', 0, 'members'), ['CMakeFiles/engine.dir/simple.cpp.o', 'CMakeFiles/engine.dir/simple.cpp.o'], 'duplicate archive member'),
            ('archives', ('archives', 0, 'members'), ['CMakeFiles/engine.dir/unexpected.o'], 'archive member coverage mismatch'),
        ):
            with self.subTest(name=name, path=path, value=value):
                self.reject_change(name, path, value, message)

    def test_build_archive_must_be_a_direct_link_input_not_order_only_validation_or_output(self):
        for query in (
            _LINK_INPUTS.replace(_BUILD_PATH, '_elsewhere/libengine.a'),
            _LINK_INPUTS.replace(f'    | {_BUILD_PATH}', f'    || {_BUILD_PATH}'),
            _LINK_INPUTS.replace(f'    | {_BUILD_PATH}\n', '').replace('validator.a', _BUILD_PATH),
            _LINK_INPUTS.replace(f'    | {_BUILD_PATH}\n', '').replace('    llama-simple', f'    {_BUILD_PATH}'),
        ):
            with self.subTest(query=query):
                self.files['link-inputs'].write_bytes(query.encode())
                with self.assertRaisesRegex(AuditError, 'build archive missing from link-inputs'):
                    audit(self.build, self.limit)
        self.files['link-inputs'].write_bytes(_LINK_INPUTS.replace('  outputs:', '  unexpected:').encode())
        with self.assertRaisesRegex(AuditError, 'malformed link-inputs'):
            audit(self.build, self.limit)

    def test_rejects_extra_fields_invalid_types_counts_and_ranges(self):
        row = ('archives', 0, 'contributions', 0)
        ndk_row = ('archives', 1, 'contributions', 0)
        for path, value, message in (
            (('schema',), 3.0, 'invalid contribution schema'),
            (('archives', 0, 'counts'), {'members': 1, 'contributions': 2, 'extra': 0}, 'invalid archive count fields'),
            (('archives', 0, 'counts', 'members'), True, 'archive count mismatch'),
            (('archives', 0, 'counts', 'contributions'), 1, 'archive count mismatch'),
            (row + ('extra',), 'unexpected', 'invalid contribution fields'),
            (row + ('section_line',), 3, 'invalid contribution section reference'),
            (ndk_row + ('section_line',), 2, 'does not match enclosing output section'),
            (ndk_row + ('line',), 4, 'invalid or duplicate contribution line'),
            (row + ('output_section',), '.not_text', 'does not match enclosing output section'),
            (row + ('input_section',), 17, 'invalid contribution section or member name'),
            (row + ('align_bytes',), '1', 'invalid contribution size or alignment'),
            (row + ('vma',), '0x0102', 'invalid contribution address'),
            (row + ('vma',), '0xff', 'contribution outside output section range'),
            (row + ('lma',), '0x20e', 'contribution outside output section range'),
            (ndk_row + ('size_bytes',), 2, 'contribution outside output section range'),
            (('output_sections', 0, 'lma_end'), 0x211, 'invalid output section size'),
            (('output_sections', 1, 'vma_end'), (1 << 64) + 1, 'invalid output section bounds'),
        ):
            with self.subTest(path=path, value=value):
                self.reject_change('contributions', path, value, message)

    def test_accepts_unused_output_sections(self):
        record = deepcopy(self.records['contributions'])
        record['output_sections'] = [
            record['output_sections'][0],
            {'line': 6, 'name': '.unused', 'vma_start': 0x110, 'vma_end': 0x110,
             'lma_start': 0x210, 'lma_end': 0x210},
            record['output_sections'][1],
        ]
        self.write('contributions', record)
        try:
            result = audit(self.build, self.limit)
            self.assertEqual(result['counts']['output_sections'], 3)
            self.assertEqual(result['counts']['contributions'], 3)
        finally:
            self.write('contributions', self.records['contributions'])

    def test_rejects_contribution_skipping_intervening_header(self):
        record = deepcopy(self.records['contributions'])
        record['output_sections'] = [
            record['output_sections'][0],
            {'line': 6, 'name': '.unused', 'vma_start': 0x110, 'vma_end': 0x110,
             'lma_start': 0x210, 'lma_end': 0x210},
            record['output_sections'][1],
        ]
        skipped = deepcopy(record['archives'][0]['contributions'][0])
        skipped.update({'line': 7, 'section_line': 2, 'vma': '0x110', 'lma': '0x210',
                        'size_bytes': 0})
        record['archives'][0]['contributions'].append(skipped)
        record['archives'][0]['counts']['contributions'] = 3
        self.write('contributions', record)
        try:
            with self.assertRaisesRegex(AuditError, 'does not match enclosing output section'):
                audit(self.build, self.limit)
        finally:
            self.write('contributions', self.records['contributions'])

    def test_duplicate_and_malformed_json_fail_without_echoes_or_partial_summary(self):
        for name, data, message in (
            ('sha256', b'{"private/path": 1, "private/path": 2}', 'duplicate JSON key'),
            ('archives', b'{"outer": {"raw-text": 1, "raw-text": 2}}', 'duplicate JSON key'),
            ('contributions', b'{"raw-text": NaN}', 'malformed JSON'),
            ('contributions', b'{"raw-text": ', 'malformed JSON'),
            ('contributions', b'\xff', 'malformed JSON'),
        ):
            with self.subTest(name=name, data=data):
                self.files[name].write_bytes(data)
                try:
                    result = self.run_cli()
                    self.assertNotEqual(result.returncode, 0)
                    self.assertEqual(result.stdout, '')
                    self.assertEqual(result.stderr, f'Android linker contribution audit failed: {message}\n')
                finally:
                    self.write(name, self.records[name])

    def test_configured_byte_bound_is_exact_and_applies_to_each_input(self):
        size = self.files['contributions'].stat().st_size
        self.assertEqual(audit(self.build, size)['contributions']['size'], size)
        with self.assertRaisesRegex(AuditError, 'configured byte bound'):
            audit(self.build, size - 1)
        for name, path in self.files.items():
            with self.subTest(name=name):
                original = path.read_bytes()
                path.write_bytes(original.ljust(self.limit + 1, b' '))
                with self.assertRaisesRegex(AuditError, 'configured byte bound'):
                    audit(self.build, self.limit)
                path.write_bytes(original)


if __name__ == '__main__':
    unittest.main()
