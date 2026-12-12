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


UNITY_NOLINT = '/* NOLINTNEXTLINE(bugprone-suspicious-include,misc-include-cleaner) */\n'


def ar_header(name, size):
    return f"{name:16}{0:12}{0:6}{0:6}{644:8}{size:<10}`\n".encode('ascii')


def ar_member(name, data):
    return ar_header(name, len(data)) + data + (b'\n' if len(data) % 2 else b'')


def thin_archive(entries):
    table = bytearray()
    offsets = []
    for name, _ in entries:
        offsets.append(len(table))
        table.extend(name.encode('ascii') + b'/\n')
    archive = bytearray(b'!<thin>\n' + ar_header('//', len(table)) + table)
    if len(table) % 2:
        archive.extend(b'\n')
    for (name, data), offset in zip(entries, offsets):
        archive.extend(ar_header('/' + str(offset), len(data)))
    return bytes(archive)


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
        self.object_rel = 'CMakeFiles/test.dir/selected.o'
        self.object = self.build / self.object_rel
        self.object.parent.mkdir(parents=True)
        self.object.write_bytes(b'object')
        self.commands = [{'directory': str(self.build), 'file': str(self.cpp),
                          'command': f'clang -o {self.object_rel} -c {self.cpp}'},
                         {'directory': str(self.build), 'file': str(self.source / 'unselected.cpp'),
                          'command': f'clang -o unbuilt.o -c {self.source / "unselected.cpp"}'}]
        (self.build / '.ninja_log').write_text(
            f'# ninja log v5\n0\t1\t123\t{self.object_rel}\t0123456789abcdef\n')
        self.records = f'{self.object_rel}: #deps 2, deps mtime 123 (VALID)\n    {self.cpp}\n    {self.header}\n\n'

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
            f'0\t1\t123\t{self.object_rel}\t0123456789abcdef\n'
            '1\t2\t124\tbin/llama-simple\tfedcba9876543210\n')
        self.records += (
            'bin/llama-simple: #deps 2, deps mtime 124 (VALID)\n'
            f'    {self.object_rel}\n'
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
                     valid.replace(f'{self.object_rel}:', 'unbuilt.o:'),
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
             r'empty Ninja dependency record.*selected\.o'),
            (valid.replace('#deps 2', '#deps 3'),
             r'Ninja dependency count mismatch.*selected\.o: expected 3, parsed 2'),
            (valid.replace(f'{self.object_rel}:', 'unknown.o:'),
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
                f'{self.object_rel}: #deps {len(dependencies)}, deps mtime 123 (VALID)\n'
                + ''.join(f'    {path}\n' for path in dependencies)
            )
            manifest = self.capture()[ninja_reads.OUTPUTS[0]]
            self.assertEqual(manifest.count('ndk/header.h'), 1)
            self.assertNotIn('header-alias.h', manifest)

    def test_v7_build_log_uses_supported_five_field_records(self):
        text = f'# ninja log v7\n0\t1\t123\t{self.object_rel}\t0123456789abcdef\n'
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


    def archive_inventory(self, data, member=None):
        member = member or self.object_rel
        (self.build / 'libtest.a').write_bytes(data)
        normalized = self.build / 'validated-linker-map'
        normalized.mkdir(exist_ok=True)
        map_id = {'size': 100, 'sha256': 'a' * 64}
        (normalized / 'llama-simple.map.sha256.json').write_text(json.dumps(map_id))
        (normalized / 'llama-simple.map.archives.json').write_text(json.dumps({
            'schema': 2, 'link_map': map_id, 'archives': [
                {'root': 'build', 'path': 'libtest.a', 'size': len(data),
                 'sha256': hashlib.sha256(data).hexdigest(), 'members': [member]},
                {'root': 'ndk', 'path': 'libignored.a', 'size': 1,
                 'sha256': 'b' * 64, 'git_blob_sha1': 'c' * 40, 'members': ['selected.o']},
            ],
        }))

    def main_args(self, failure_output):
        return ['ninja_reads.py', '--build', str(self.build), '--source', str(self.source),
                '--ndk', str(self.ndk), '--probe', str(self.probe), '--max-bytes', '4096',
                '--query-timeout-seconds', '5', '--failure-output', str(failure_output)]

    def test_build_member_report_from_compiled_source(self):
        name = 'CMakeFiles/test.dir/long_compiled_object.cpp.o'
        data = b'bytes retained only in synthetic input'
        self.object.rename(self.build / name)
        (self.build / name).write_bytes(data)
        self.commands[0]['command'] = self.commands[0]['command'].replace(self.object_rel, name)
        self.commands[0]['output'] = name
        self.records = self.records.replace(self.object_rel, name)
        log = self.build / '.ninja_log'
        log.write_text(log.read_text().replace(self.object_rel, name))
        self.write_records()
        unused = 'CMakeFiles/test.dir/unselected.cpp.o'
        self.archive_inventory(thin_archive([(unused, b'odd'), (name, data)]), name)
        query = (f'libtest.a:\n  input: C_STATIC_LIBRARY_LINKER__test_Release\n'
                 f'    {name}\n    {unused}\n    || other/{name}\n  outputs:\n').encode('ascii')
        failure_output = self.build / 'failure-ninja_reads-detail.json'
        argv = self.main_args(failure_output)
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
            self.assertEqual(report['member_hash_scope'],
                             'thin archives store external object paths, not member bytes; hashes are from the '
                             'matched build object at capture time, not link-time attestation')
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
                'source_projection': {'kind': 'non_unity'},
            }])
            self.assertNotIn(str(self.root), payload)
            self.assertNotIn(data.decode('ascii'), payload)
            original_read = build_member_sources._read
            object_reads = [0]
            def change_between_reads(path, max_bytes):
                if path == self.build / name:
                    object_reads[0] += 1
                    if object_reads[0] == 2:
                        return b'x' * len(data)
                return original_read(path, max_bytes)
            with patch.object(build_member_sources, '_read', side_effect=change_between_reads):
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
            self.assertNotIn(b'x' * len(data), failure_bytes)

    def unity_fixture(self):
        wrapper = self.build / '_deps/upstream-build/CMakeFiles/test.dir/Unity/unity_0_cxx.cxx'
        wrapper.parent.mkdir(parents=True)
        other = self.source / 'subdir' / self.cpp.name
        other.parent.mkdir()
        other.write_text('#include "unprojected-private-header.h"\n')
        wrapper.write_text(self.unity_wrapper(self.cpp, other))
        member = wrapper.relative_to(self.build).as_posix() + '.o'
        self.object.rename(self.build / member)
        self.commands[0].update(file=str(wrapper), command=f'clang -o {member} -c {wrapper}')
        (self.build / '.ninja_log').write_text(f'# ninja log v5\n0\t1\t123\t{member}\t0123456789abcdef\n')
        self.records = (f'{member}: #deps 4, deps mtime 123 (VALID)\n'
                        + ''.join(f'    {path}\n' for path in (wrapper, self.cpp, other, self.header)))
        self.write_records()
        decoy = f'other/Unity/{Path(member).name}'
        archive = thin_archive([(decoy, b'decoy'), (member, b'object')])
        self.archive_inventory(archive, member)
        query = (f'libtest.a:\n  input: CXX_STATIC_LIBRARY_LINKER__test_Release\n'
                 f'    {decoy}\n    {member}\n  outputs:\n').encode('ascii')
        return wrapper, other, member, archive, query

    @staticmethod
    def unity_wrapper(*paths):
        return '/* generated by CMake */\n\n' + ''.join(f'#include "{path}"\n\n' for path in paths)

    def unity_report(self, query):
        _, objects, compiled = ninja_reads.capture(self.build, self.source, self.ndk, self.probe, max_bytes=4096)
        return build_member_sources.capture(self.build, self.source, objects, compiled, 4096, lambda _: query)

    def test_unity_projection_is_joined_and_redacted(self):
        wrapper, other, member, archive, query = self.unity_fixture()
        argv = self.main_args(self.build / 'failure-ninja_reads-detail.json')
        with patch.object(sys, 'argv', argv), patch.object(ninja_reads, '_run', return_value=query):
            ninja_reads.main()
        output = self.build / build_member_sources.OUTPUT
        payload = output.read_bytes()
        report = json.loads(payload)

        def digest(path):
            return hashlib.sha256(path.read_bytes()).hexdigest()

        wrapper_rel = wrapper.relative_to(self.build).as_posix()
        wrapper_hash = digest(wrapper)
        object_hash = hashlib.sha256(b'object').hexdigest()
        self.assertEqual(report['schema'], 3)
        self.assertEqual(report['archives'], [{
            'root': 'build', 'path': 'libtest.a', 'size': len(archive),
            'sha256': hashlib.sha256(archive).hexdigest(), 'members': [{
                'member': member, 'member_sha256': object_hash, 'object_path': member, 'object_sha256': object_hash,
                'source_root': 'generated', 'source_path': wrapper_rel, 'source_sha256': wrapper_hash,
                'source_projection': {
                    'kind': 'cmake_unity_direct_includes',
                    'wrapper': {'root': 'generated', 'path': wrapper_rel, 'sha256': wrapper_hash},
                    'included_source_root': 'source',
                    'includes': [{'path': path.relative_to(self.source).as_posix(), 'sha256': digest(path)}
                                 for path in (self.cpp, other)],
                },
            }],
        }])
        for text in (os.fsencode(self.root), b'#include', b'unprojected-private-header', b'ndk/header.h'):
            self.assertNotIn(text, payload)
        output.unlink()
        with self.assertRaisesRegex(AuditError, 'metadata exceeds configured byte bound'):
            build_member_sources.write_report(self.build, report, len(payload) - 1)
        self.assertFalse(output.exists())

    def test_unity_nolint_preserves_direct_includes(self):
        wrapper, _, _, _, query = self.unity_fixture()

        def projection():
            return self.unity_report(query)['archives'][0]['members'][0]['source_projection']

        plain = projection()
        wrapper.write_text(wrapper.read_text().replace('#include', UNITY_NOLINT + '#include'))
        annotated = projection()
        self.assertEqual(annotated['includes'], plain['includes'])
        self.assertEqual(annotated['wrapper']['sha256'], hashlib.sha256(wrapper.read_bytes()).hexdigest())

    def test_unity_projection_rejects_unsafe_unknown_and_over_bound_inputs(self):
        wrapper, other, member, _, query = self.unity_fixture()
        key = 'generated/' + wrapper.relative_to(self.build).as_posix()
        objects = {self.build / member: (key, ())}
        alias = self.source / 'linked-dir'
        alias.symlink_to(other.parent, target_is_directory=True)
        linked_source = self.source / 'linked.cpp'
        linked_source.symlink_to(self.cpp)
        max_bytes = 4096
        valid = self.unity_wrapper(self.cpp, other)
        cases = (
            ('comment', valid.replace('#include', '/* comment */\n#include'), 'include_syntax_invalid'),
            ('variant', valid.replace('#include', ' ' + UNITY_NOLINT + '#include'), 'include_syntax_invalid'),
            ('repeated', valid.replace('#include', UNITY_NOLINT * 2 + '#include'), 'include_syntax_invalid'),
            ('gap', valid.replace('#include', UNITY_NOLINT + '\n#include'), 'include_syntax_invalid'),
            ('dangling', valid + UNITY_NOLINT, 'include_syntax_invalid'),
            ('annotated macro', valid + UNITY_NOLINT + '#include MACRO\n', 'include_syntax_invalid'),
            ('traversal', self.unity_wrapper(f'{self.source}/subdir/../selected.cpp'), 'include_path_invalid'),
            ('outside', self.unity_wrapper(self.root / 'private.cpp'), 'include_outside_source'),
            ('relative', self.unity_wrapper('selected.cpp'), 'include_outside_source'),
            ('header', self.unity_wrapper(self.source / 'private.h'), 'include_suffix_unsupported'),
            ('macro', '/* generated by CMake */\n#include PRIVATE_MACRO\n', 'include_syntax_invalid'),
            ('conditional', valid + '#if 0\n#endif\n', 'include_syntax_invalid'),
            ('duplicate', self.unity_wrapper(self.cpp, self.cpp), 'duplicate_include'),
            ('unrecognized', '/* private marker */\n' + valid, 'unsupported_wrapper'),
            ('empty', self.unity_wrapper(), 'unsupported_wrapper'),
            ('missing', self.unity_wrapper(self.source / 'missing.cpp'), 'input_unavailable'),
            ('symlink file', self.unity_wrapper(linked_source), 'input_unavailable'),
            ('symlink parent', self.unity_wrapper(alias / other.name), 'input_unavailable'),
            ('oversized wrapper', valid + '\n' * max_bytes, 'input_unavailable'),
            ('cumulative source bound', valid, 'input_unavailable'),
        )
        for case, text, reason in cases:
            if case == 'cumulative source bound':
                other.write_bytes(b'x' * max_bytes)  # Individually fits, but not with the other reads.
            wrapper.write_text(text)
            compiled = {key: hashlib.sha256(text.encode()).hexdigest()}
            with self.subTest(case=case):
                with self.assertRaises(build_member_sources.CaptureFailure) as raised:
                    build_member_sources.capture(self.build, self.source, objects, compiled, max_bytes, lambda _: query)
                self.assertEqual((raised.exception.stage, raised.exception.reason), ('unity_projection', reason))
                self.assertNotIn(str(self.root), str(raised.exception))
                self.assertNotIn('PRIVATE_MACRO', str(raised.exception))
        compiled = {key: hashlib.sha256(valid.encode()).hexdigest()}
        wrapper.write_text(valid + '\n')
        with self.assertRaises(build_member_sources.CaptureFailure) as raised:
            build_member_sources.capture(self.build, self.source, objects, compiled, max_bytes, lambda _: query)
        self.assertEqual(raised.exception.reason, 'wrapper_digest_mismatch')

    def test_unity_projection_failure_report_contains_only_fixed_reason(self):
        wrapper, _, _, _, query = self.unity_fixture()
        wrapper.write_text(self.unity_wrapper(self.root / 'private.cpp'))
        failure_output = self.build / 'failure-ninja_reads-detail.json'
        argv = self.main_args(failure_output)
        with patch.object(sys, 'argv', argv), patch.object(ninja_reads, '_run', return_value=query):
            with self.assertRaisesRegex(SystemExit, 'Android build evidence capture failed'):
                ninja_reads.main()
        report = json.loads(failure_output.read_text(encoding='utf-8'))
        self.assertEqual(report, {
            'schema_version': 1,
            'command_id': 'ninja_reads',
            'stage': 'unity_projection',
            'reason': 'include_outside_source',
            'exit_code': 1,
            'raw_input_retained': False,
            'raw_output_retained': False,
        })
        diagnostic = failure_output.read_text(encoding='utf-8')
        self.assertNotIn(str(self.root), diagnostic)
        self.assertNotIn('private.cpp', diagnostic)

    def test_selected_unity_wrapper_cannot_be_aliased_or_use_an_unknown_name(self):
        wrapper, _, _, _, query = self.unity_fixture()
        alias = self.build / 'alias.cxx'
        alias.symlink_to(wrapper)
        self.commands[0]['command'] = self.commands[0]['command'].replace(str(wrapper), str(alias))
        self.write_records()
        with self.assertRaises(build_member_sources.CaptureFailure) as raised:
            self.unity_report(query)
        self.assertEqual(raised.exception.reason, 'unsupported_wrapper')

        alias.unlink()
        wrapper.rename(alias)
        wrapper.symlink_to(alias)
        with self.assertRaises(build_member_sources.CaptureFailure) as raised:
            self.unity_report(query)
        self.assertEqual(raised.exception.reason, 'unsupported_wrapper')

        wrapper.unlink()
        unknown = wrapper.with_name('unknown.cxx')
        alias.rename(unknown)
        self.commands[0].update(file=str(unknown), command=self.commands[0]['command'].replace(str(alias), str(unknown)))
        self.records = self.records.replace(str(wrapper), str(unknown))
        self.write_records()
        with self.assertRaises(build_member_sources.CaptureFailure) as raised:
            self.unity_report(query)
        self.assertEqual(raised.exception.reason, 'unsupported_wrapper')

    def test_thin_duplicate_member_paths_join_exact_ninja_inputs(self):
        left = 'CMakeFiles/test.dir/a/selected.o'
        right = 'CMakeFiles/test.dir/b/selected.o'
        for path, data in ((left, b'left object'), (right, b'right object')):
            target = self.build / path
            target.parent.mkdir(parents=True, exist_ok=True)
            target.write_bytes(data)
        archive_dir = self.build / 'archives'
        archive_dir.mkdir()
        archive_path = archive_dir / 'libtest.a'
        data = thin_archive([('../' + left, b'left object'),
                             ('../' + right, b'right object')])
        selected = {left, right}
        hashes = build_member_sources._members(data, selected, archive_path, self.build, 4096)
        query = (f'archives/libtest.a:\n  input: CXX_STATIC_LIBRARY_LINKER__test_Release\n'
                 f'    {left}\n    {right}\n  outputs:\n').encode('ascii')
        objects = build_member_sources._archive_objects(query, 'archives/libtest.a', selected, self.build)
        self.assertEqual(set(hashes), selected)
        self.assertEqual(objects, {left: left, right: right})
        self.assertEqual(Path(left).name, Path(right).name)

    def test_build_member_matches_duplicate_basenames_by_exact_path(self):
        member = self.object_rel
        self.archive_inventory(thin_archive([(member, self.object.read_bytes())]), member)
        self.write_records()
        _, objects, compiled = ninja_reads.capture(self.build, self.source, self.ndk, self.probe, max_bytes=4096)
        query = (f'libtest.a:\n  input: C_STATIC_LIBRARY_LINKER__test_Release\n'
                 f'    {member}\n    other/selected.o\n  outputs:\n')
        report = build_member_sources.capture(
            self.build, self.source, objects, compiled, 4096, lambda _: query.encode('ascii'))
        self.assertEqual(report['archives'][0]['members'][0]['object_path'], member)

        cases = (
            (f'    {member}\n    {member}\n', objects,
             'ambiguous build archive object', 'ninja_query', 'ambiguous_object_match'),
            ('    | ' + member + '\n', objects,
             'missing from Ninja inputs', 'ninja_query', 'object_missing'),
            (f'    {member}\n', {},
             'missing a compiled source', 'source_join', 'source_binding_missing'),
        )
        for entries, mapping, message, stage, reason in cases:
            query = f'libtest.a:\n  input: C_STATIC_LIBRARY_LINKER__test_Release\n{entries}  outputs:\n'
            with self.subTest(entries=entries, message=message), self.assertRaisesRegex(AuditError, message) as raised:
                build_member_sources.capture(
                    self.build, self.source, mapping, compiled, 4096, lambda _: query.encode('ascii'))
            self.assertEqual((raised.exception.stage, raised.exception.reason), (stage, reason))

    def test_build_member_ignores_duplicate_unselected_archive_names(self):
        member = self.object_rel
        unused = 'CMakeFiles/test.dir/unused.cpp.o'
        data = thin_archive([(member, b'object'), (unused, b'first duplicate'),
                             (unused, b'second duplicate')])
        hashes = build_member_sources._members(
            data, {member}, self.build / 'libtest.a', self.build, 4096)
        self.assertEqual(hashes, {member: hashlib.sha256(b'object').hexdigest()})

    def test_build_member_normalizes_nested_archive_and_rejects_symlinks(self):
        member = self.object_rel
        archive_dir = self.build / 'archives'
        archive_dir.mkdir()
        archive_path = archive_dir / 'libtest.a'
        data = thin_archive([('../' + member, b'object')])
        hashes = build_member_sources._members(data, {member}, archive_path, self.build, 4096)
        self.assertEqual(hashes, {member: hashlib.sha256(b'object').hexdigest()})

        symlink_member = 'CMakeFiles/test.dir/selected-link.o'
        symlink_path = self.build / symlink_member
        try:
            symlink_path.symlink_to(self.object)
        except (NotImplementedError, OSError):
            self.skipTest('symlink creation is unavailable')
        self.archive_inventory(thin_archive([(symlink_member, b'object')]), symlink_member)
        with self.assertRaisesRegex(AuditError, 'build archive member is unavailable') as raised:
            build_member_sources.capture(self.build, self.source, {}, {}, 4096, self.fail)
        self.assertEqual((raised.exception.stage, raised.exception.reason),
                         ('archive_read', 'input_unavailable'))
        symlink_path.unlink()

        outside = self.root / 'outside'
        outside.mkdir()
        outside_object = outside / 'selected.o'
        self.object.rename(outside_object)
        self.object.parent.rmdir()
        try:
            self.object.parent.symlink_to(outside, target_is_directory=True)
        except (NotImplementedError, OSError):
            self.skipTest('directory symlink creation is unavailable')
        self.archive_inventory(thin_archive([(member, b'object')]), member)
        with self.assertRaisesRegex(AuditError, 'noncanonical build archive member path') as raised:
            build_member_sources.capture(self.build, self.source, {}, {}, 4096, self.fail)
        self.assertEqual((raised.exception.stage, raised.exception.reason),
                         ('archive_read', 'input_unavailable'))

    def test_build_member_rejects_malformed_missing_duplicate_or_oversize_archive(self):
        member = self.object_rel
        other = 'CMakeFiles/test.dir/other.cpp.o'
        valid = thin_archive([(member, b'object')])
        cases = (
            (b'!<arch>\n' + ar_member(member, b'object'), member,
             'unsupported build archive signature', 'archive_parse', 'unsupported_archive_format'),
            (valid[:-1], member, 'malformed build archive header', 'archive_parse', 'malformed_archive'),
            (b'!<thin>\n' + ar_header('/1', 6), member,
             'unsupported build archive name reference', 'archive_parse', 'unsupported_archive_format'),
            (thin_archive([(other, b'other')]), member,
             'archive member is missing', 'archive_selection', 'member_missing'),
            (thin_archive([(member, b'object'), (member, b'object')]), member,
             'duplicate selected build archive member', 'archive_parse', 'duplicate_member'),
        )
        for data, selected, message, stage, reason in cases:
            self.archive_inventory(data, selected)
            with self.subTest(message=message), self.assertRaisesRegex(AuditError, message) as raised:
                build_member_sources.capture(self.build, self.source, {}, {}, 4096, self.fail)
            self.assertEqual((raised.exception.stage, raised.exception.reason), (stage, reason))

        oversized = b'x' * 4097
        self.object.write_bytes(oversized)
        self.archive_inventory(thin_archive([(member, oversized)]), member)
        with self.assertRaisesRegex(AuditError, 'build archive member is unavailable') as raised:
            build_member_sources.capture(self.build, self.source, {}, {}, 4096, self.fail)
        self.assertEqual((raised.exception.stage, raised.exception.reason),
                         ('archive_read', 'input_unavailable'))
        self.object.write_bytes(b'object')

        self.archive_inventory(valid, member)
        (self.build / 'libtest.a').write_bytes(thin_archive([(member, b'changed')]))
        with self.assertRaisesRegex(AuditError, 'archive identity mismatch') as raised:
            build_member_sources.capture(self.build, self.source, {}, {}, 4096, self.fail)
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
        argv = self.main_args(failure_output)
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
