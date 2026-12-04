"""Small POSIX Ninja records, not Android compilation or binary closure."""
import hashlib
import json
import os
from pathlib import Path
import sys
import tempfile
import unittest
from unittest.mock import patch

import build_member_sources
import ninja_reads
from linker_contribution_audit import AuditError


def ar_member(name, data):
    return (f"{name:16}{0:12}{0:6}{0:6}{644:8}{len(data):<10}`\n".encode('ascii') +
            data + (b'\n' if len(data) % 2 else b''))


@unittest.skipIf(os.name == 'nt', 'Clang/Ninja POSIX records; MSVC has separate tests')
class NinjaReadsTest(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name)
        self.build, self.source, self.ndk, self.probe = (self.root / n for n in ('build', 'source', 'ndk', 'probe'))
        for root in (self.build, self.source, self.ndk, self.probe):
            root.mkdir()
        self.cpp = self.source / 'selected.cpp'
        self.cpp.write_text('selected')
        (self.source / 'unselected.cpp').write_text('unselected')
        self.header = self.ndk / 'header.h'
        self.header.write_text('header')
        (self.build / 'selected.o').write_bytes(b'object')
        self.commands = [{'directory': str(self.build), 'file': str(self.cpp),
                          'command': f'clang -o selected.o -c {self.cpp}'},
                         {'directory': str(self.build), 'file': str(self.source / 'unselected.cpp'),
                          'command': f'clang -o unbuilt.o -c {self.source / "unselected.cpp"}'}]
        (self.build / '.ninja_log').write_text('# ninja log v5\n0\t1\t123\tselected.o\t0123456789abcdef\n')
        self.records = f'selected.o: #deps 2, deps mtime 123 (VALID)\n    {self.cpp}\n    {self.header}\n\n'

    def write_records(self):
        (self.build / 'compile_commands.json').write_text(json.dumps(self.commands))
        (self.build / 'ninja-deps.txt').write_text(self.records)

    def capture(self):
        self.write_records()
        outputs, _, _ = ninja_reads.capture(self.build, self.source, self.ndk, self.probe, max_bytes=4096)
        return outputs

    def test_built_objects_only_and_selected_hashes_change(self):
        outputs = self.capture()
        manifest = outputs[ninja_reads.OUTPUTS[0]]
        self.assertIn('source/selected.cpp', manifest)
        self.assertIn('ndk/header.h', manifest)
        self.assertNotIn('unselected', manifest)
        self.assertIn('represented: 1', outputs[ninja_reads.OUTPUTS[2]])
        self.header.write_text('changed')
        self.assertNotEqual(manifest, self.capture()[ninja_reads.OUTPUTS[0]])

    def test_link_target_dependency_record_is_not_a_compiler_read(self):
        link_input = self.ndk / 'link-only.a'
        link_input.write_bytes(b'archive')
        (self.build / '.ninja_log').write_text(
            '# ninja log v5\n'
            '0\t1\t123\tselected.o\t0123456789abcdef\n'
            '1\t2\t124\tbin/llama-simple\tfedcba9876543210\n')
        self.records += (
            'bin/llama-simple: #deps 2, deps mtime 124 (VALID)\n'
            '    selected.o\n'
            f'    {link_input}\n')
        outputs = self.capture()
        manifest = outputs[ninja_reads.OUTPUTS[0]]
        self.assertIn('source/selected.cpp', manifest)
        self.assertNotIn('ndk/link-only.a', manifest)
        self.assertIn('represented: 1', outputs[ninja_reads.OUTPUTS[2]])

    def test_empty_unknown_stale_missing_escaping_and_unrepresented(self):
        valid = self.records
        for text in ('', '    header.h\n', valid.replace('(VALID)', '(STALE)'),
                     valid.replace('#deps 2', '#deps 0'), valid + valid,
                     valid.replace(str(self.header), str(self.root / 'missing')),
                     valid.replace(str(self.header), str(self.root / 'outside.h')),
                     valid.replace(str(self.cpp), str(self.header)),
                     valid.replace('selected.o:', 'unbuilt.o:'),
                     valid.replace(str(self.header), '../ndk/header.h')):
            (self.root / 'outside.h').write_text('outside')
            self.records = text
            with self.subTest(text=text), self.assertRaises((ValueError, OSError)):
                self.capture()
        self.records = valid
        self.commands.append(self.commands[0])
        with self.assertRaisesRegex(ValueError, 'colliding'):
            self.capture()

    def test_dependency_record_failures_name_object_and_counts(self):
        valid = self.records
        cases = (
            (valid.replace('#deps 2', '#deps 0'),
             r'empty Ninja dependency record for selected\.o'),
            (valid.replace('#deps 2', '#deps 3'),
             r'Ninja dependency count mismatch for selected\.o: expected 3, parsed 2'),
            (valid.replace('selected.o:', 'unknown.o:'),
             r'unrepresented Ninja dependency object unknown\.o'),
        )
        for records, message in cases:
            self.records = records
            with self.subTest(message=message), self.assertRaisesRegex(ValueError, message):
                self.capture()
        self.records = valid

    def test_dependency_aliases_are_validated_and_deduplicated(self):
        alias = self.ndk / 'header-alias.h'
        alias.symlink_to(self.header)
        cases = (
            (self.cpp, self.header, alias),
            (self.cpp, self.header, self.header),
        )
        for dependencies in cases:
            self.records = (
                f'selected.o: #deps {len(dependencies)}, deps mtime 123 (VALID)\n'
                + ''.join(f'    {path}\n' for path in dependencies)
            )
            manifest = self.capture()[ninja_reads.OUTPUTS[0]]
            self.assertEqual(manifest.count('ndk/header.h'), 1)
            self.assertNotIn('header-alias.h', manifest)

    def test_v7_build_log_uses_supported_five_field_records(self):
        text = '# ninja log v7\n0\t1\t123\tselected.o\t0123456789abcdef\n'
        (self.build / '.ninja_log').write_text(text)
        outputs = self.capture()
        self.assertIn('source/selected.cpp', outputs[ninja_reads.OUTPUTS[0]])
        self.assertIn('represented: 1', outputs[ninja_reads.OUTPUTS[2]])

    def test_build_log_requires_every_actual_compiler_object(self):
        for text in ('', '# ninja log v6\n', '# ninja log v5\nmalformed',
                     '# ninja log v7\nmalformed', '# ninja log v5\n',
                     '# ninja log v5\n0\t1\t123\tunbuilt.o\t1234\n',
                     '# ninja log v5\n0\t1\t123\tunknown.o\t1234\n'):
            (self.build / '.ninja_log').write_text(text)
            with self.subTest(text=text), self.assertRaises(ValueError):
                self.capture()

    def test_dependency_alias_cannot_escape_scope(self):
        outside = self.root / 'outside.h'
        outside.write_text('outside')
        self.header.unlink()
        self.header.symlink_to(outside)
        with self.assertRaisesRegex(ValueError, 'outside'):
            self.capture()


    def archive_inventory(self, data, member='selected.o'):
        (self.build / 'libtest.a').write_bytes(data)
        normalized = self.build / 'validated-linker-map'
        normalized.mkdir(exist_ok=True)
        map_id = {'size': 100, 'sha256': 'a' * 64}
        (normalized / 'llama-simple.map.sha256.json').write_text(json.dumps(map_id))
        (normalized / 'llama-simple.map.archives.json').write_text(json.dumps({
            'schema': 1, 'link_map': map_id, 'archives': [
                {'root': 'build', 'path': 'libtest.a', 'size': len(data),
                 'sha256': hashlib.sha256(data).hexdigest(), 'members': [member]},
                {'root': 'ndk', 'path': 'libignored.a', 'size': 1,
                 'sha256': 'b' * 64, 'git_blob_sha1': 'c' * 40, 'members': ['selected.o']},
            ],
        }))

    def test_build_member_report_from_compiled_source(self):
        name = 'long_compiled_object.cpp.o'
        data = b'bytes retained only in synthetic input'
        (self.build / 'selected.o').rename(self.build / name)
        (self.build / name).write_bytes(data)
        self.commands[0]['command'] = self.commands[0]['command'].replace('selected.o', name)
        self.commands[0]['output'] = name
        self.records = self.records.replace('selected.o', name)
        log = self.build / '.ninja_log'
        log.write_text(log.read_text().replace('selected.o', name))
        self.write_records()
        table = b'unselected_object.cpp.o/\n' + (name + '/\n').encode('ascii')
        # The selected long-name reference starts at the second table entry.
        self.archive_inventory(b'!<arch>\n' + ar_member('/', b'symbol index') +
                               ar_member('//', table) + ar_member('unused.o/', b'odd') +
                               ar_member('/' + str(table.index(name.encode('ascii'))), data), name)
        query = (f'libtest.a:\n  input: C_STATIC_LIBRARY_LINKER__test_Release\n'
                 f'    {name}\n    unused.o\n    || other/{name}\n  outputs:\n').encode('ascii')
        failure_output = self.build / 'failure-ninja_reads-detail.json'
        argv = ['ninja_reads.py', '--build', str(self.build), '--source', str(self.source),
                '--ndk', str(self.ndk), '--probe', str(self.probe), '--max-bytes', '4096',
                '--query-timeout-seconds', '5', '--failure-output', str(failure_output)]
        with patch.object(sys, 'argv', argv), patch.object(ninja_reads, '_run', return_value=query) as run:
            ninja_reads.main()
            run.assert_called_once()
            self.assertEqual(run.call_args.args[0],
                             ['ninja', '-C', str(self.build), '-t', 'query', './libtest.a'])
            output = self.build / build_member_sources.OUTPUT
            payload = output.read_text()
            report = json.loads(payload)
            [archive] = report['archives']
            self.assertEqual(
                report['source_hash_scope'],
                'primary compile-command source path; SHA-256 of file bytes at post-build capture time, '
                'not a compiler-time byte attestation')
            self.assertEqual(report['dependency_scope'],
                             'Ninja dependency records are not attributed per archive member')
            self.assertEqual(archive['root'], 'build')
            archive_hash = hashlib.sha256((self.build / 'libtest.a').read_bytes()).hexdigest()
            self.assertEqual(archive['sha256'], archive_hash)
            obj_hash = hashlib.sha256(data).hexdigest()
            self.assertEqual(archive['members'], [{
                'member': name, 'member_sha256': obj_hash, 'object_path': name, 'object_sha256': obj_hash,
                'source_root': 'source', 'source_path': 'selected.cpp',
                'source_sha256': hashlib.sha256(self.cpp.read_bytes()).hexdigest(),
            }])
            self.assertNotIn(str(self.root), payload)
            self.assertNotIn(data.decode('ascii'), payload)
            (self.build / name).write_bytes(b'different object')
            with self.assertRaisesRegex(SystemExit, 'Android build evidence capture failed'):
                ninja_reads.main()
            self.assertFalse(output.exists())
            failure_bytes = failure_output.read_bytes()
            self.assertEqual(json.loads(failure_bytes), {
                'schema_version': 1,
                'command_id': 'ninja_reads',
                'stage': 'source_join',
                'reason': 'member_object_digest_mismatch',
                'exit_code': 1,
                'raw_input_retained': False,
                'raw_output_retained': False,
            })
            self.assertNotIn(str(self.root).encode(), failure_bytes)
            self.assertNotIn(b'different object', failure_bytes)

    def test_build_member_rejects_ambiguous_or_missing_matches(self):
        obj = self.build / 'selected.o'
        self.archive_inventory(b'!<arch>\n' + ar_member('selected.o/', obj.read_bytes()))
        self.write_records()
        _, objects, compiled = ninja_reads.capture(self.build, self.source, self.ndk, self.probe, max_bytes=4096)
        cases = (
            ('    selected.o\n    other/selected.o\n', objects, 'ambiguous build archive object',
             'ninja_query', 'ambiguous_object_match'),
            ('    selected.o\n    selected.o\n', objects, 'ambiguous build archive object',
             'ninja_query', 'ambiguous_object_match'),
            ('    | selected.o\n', objects, 'missing from Ninja inputs',
             'ninja_query', 'object_missing'),
            ('    selected.o\n', {}, 'missing a compiled source',
             'source_join', 'source_binding_missing'),
        )
        for entries, mapping, message, stage, reason in cases:
            query = f'libtest.a:\n  input: C_STATIC_LIBRARY_LINKER__test_Release\n{entries}  outputs:\n'
            with self.subTest(entries=entries, message=message), self.assertRaisesRegex(AuditError, message) as raised:
                build_member_sources.capture(self.build, mapping, compiled, 4096, lambda _: query.encode('ascii'))
            self.assertEqual((raised.exception.stage, raised.exception.reason), (stage, reason))

    def test_build_member_ignores_duplicate_unselected_archive_names(self):
        magic = b'!<arch>\n'
        selected = ar_member('selected.o/', b'object')
        unused_a = ar_member('unused.o/', b'first duplicate')
        unused_b = ar_member('unused.o/', b'second duplicate')
        hashes = build_member_sources._members(magic + selected + unused_a + unused_b,
                                               {'selected.o'})
        self.assertEqual(hashes, {'selected.o': hashlib.sha256(b'object').hexdigest()})

    def test_build_member_rejects_malformed_missing_duplicate_or_oversize_archive(self):
        magic = b'!<arch>\n'
        member = ar_member('selected.o/', b'object')
        cases = (
            (b'!<thin>\n', 'unsupported build archive signature', 'archive_parse',
             'unsupported_archive_format'),
            (magic + member[:-1], 'malformed build archive member extent', 'archive_parse',
             'malformed_archive'),
            (magic + ar_member('/1', b'object'), 'unsupported build archive name reference',
             'archive_parse', 'unsupported_archive_format'),
            (magic + ar_member('different.o/', b'object'), 'archive member is missing',
             'archive_selection', 'member_missing'),
            (magic + member + member, 'duplicate selected build archive member', 'archive_parse',
             'duplicate_member'),
            (magic + ar_member('selected.o/', b'x' * 4096), 'outside bounds', 'archive_read',
             'input_unavailable'),
        )
        for data, message, stage, reason in cases:
            self.archive_inventory(data)
            with self.subTest(message=message), self.assertRaisesRegex(AuditError, message) as raised:
                build_member_sources.capture(self.build, {}, {}, 4096, self.fail)
            self.assertEqual((raised.exception.stage, raised.exception.reason), (stage, reason))
        self.archive_inventory(magic + member)
        (self.build / 'libtest.a').write_bytes(magic + ar_member('selected.o/', b'Object'))
        with self.assertRaisesRegex(AuditError, 'archive identity mismatch') as raised:
            build_member_sources.capture(self.build, {}, {}, 4096, self.fail)
        self.assertEqual((raised.exception.stage, raised.exception.reason),
                         ('archive_identity', 'identity_mismatch'))
        with self.assertRaisesRegex(AuditError, 'metadata exceeds configured byte bound') as raised:
            build_member_sources.write_report(self.build, {'schema': 1}, 12)
        self.assertEqual((raised.exception.stage, raised.exception.reason),
                         ('report_write', 'metadata_too_large'))
        self.assertFalse((self.build / build_member_sources.OUTPUT).exists())

    def test_main_sanitizes_broad_input_failures(self):
        failure_output = self.build / 'failure-ninja_reads-detail.json'
        secret = str(self.root / 'private-input')
        argv = ['ninja_reads.py', '--build', str(self.build), '--source', str(self.source),
                '--ndk', str(self.ndk), '--probe', str(self.probe), '--max-bytes', '4096',
                '--query-timeout-seconds', '5', '--failure-output', str(failure_output)]
        with patch.object(sys, 'argv', argv), \
             patch.object(ninja_reads, 'capture', side_effect=ValueError(secret)):
            with self.assertRaisesRegex(SystemExit, 'Android build evidence capture failed'):
                ninja_reads.main()
        report_bytes = failure_output.read_bytes()
        report = json.loads(report_bytes)
        self.assertEqual(report['stage'], 'input_validation')
        self.assertEqual(report['reason'], 'invalid_or_unavailable')
        self.assertFalse(report['raw_input_retained'])
        self.assertFalse(report['raw_output_retained'])
        self.assertNotIn(secret.encode(), report_bytes)

    def test_compile_database_rejects_conflicting_output_and_duplicate_fields(self):
        self.commands[0]['output'] = 'other.o'
        with self.assertRaisesRegex(ValueError, 'colliding'):
            self.capture()
        database = self.build / 'compile_commands.json'
        database.write_text('[{"file": "one.cpp", "file": "two.cpp"}]')
        with self.assertRaisesRegex(AuditError, 'duplicate JSON key'):
            ninja_reads.capture(self.build, self.source, self.ndk, self.probe, max_bytes=4096)


if __name__ == '__main__':
    unittest.main()
