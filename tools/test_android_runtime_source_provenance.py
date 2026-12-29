import json
import subprocess
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch

from tools.android_runtime_source_provenance import source_provenance


class RuntimeSourceProvenanceTests(unittest.TestCase):
    def _fixture(self, root):
        build, evidence, ndk, llama, source_root = [
            root / name for name in ('build', 'evidence', 'ndk', 'llama', 'checkout')
        ]
        for path in (build, evidence, ndk, llama, source_root):
            path.mkdir(parents=True)
        (source_root / 'tools/engine_probe').mkdir(parents=True)
        (source_root / 'tools/engine_probe/fixtures.json').write_text(json.dumps({
            'files': [{'revision': 'a' * 40, 'sha256': 'b' * 64}],
        }), encoding='utf-8')

        direct = source_root / 'android/app/src/main/cpp/direct.cpp'
        direct.parent.mkdir(parents=True)
        direct.write_bytes(b'direct source')
        kotoha_header = direct.parent / 'runtime.h'
        kotoha_header.write_bytes(b'kotoha header')
        llama_source = llama / 'src/llama.cpp'
        llama_source.parent.mkdir(parents=True)
        llama_source.write_bytes(b'llama source')
        llama_header = llama / 'include/llama.h'
        llama_header.parent.mkdir(parents=True)
        llama_header.write_bytes(b'llama header')
        generated_header = build / 'generated/config.h'
        generated_header.parent.mkdir(parents=True)
        generated_header.write_bytes(b'generated header')
        ndk_header = ndk / 'sysroot/include/c++/header.h'
        ndk_header.parent.mkdir(parents=True)
        ndk_header.write_bytes(b'ndk header')

        direct_object = build / 'CMakeFiles/kotoha_android_runtime.dir/direct.cpp.o'
        llama_object = build / 'CMakeFiles/llama.dir/llama.cpp.o'
        direct_object.parent.mkdir(parents=True)
        llama_object.parent.mkdir(parents=True)
        direct_object.write_bytes(b'direct object')
        llama_object.write_bytes(b'llama object')
        (build / 'compile_commands.json').write_text(json.dumps([
            {'directory': str(build), 'file': str(direct),
             'command': f'clang++ -c {direct} -o {direct_object}'},
            {'directory': str(build), 'file': str(llama_source),
             'command': f'clang++ -c {llama_source} -o {llama_object}'},
        ]), encoding='utf-8')
        (build / 'ninja-deps.json').write_text(json.dumps({
            'CMakeFiles/kotoha_android_runtime.dir/direct.cpp.o':
                [str(direct), str(kotoha_header), str(ndk_header)],
            'CMakeFiles/llama.dir/llama.cpp.o':
                [str(llama_source), str(llama_header), str(generated_header), str(ndk_header)],
        }), encoding='utf-8')
        ninja = root / 'ninja'
        ninja.write_bytes(b'ninja tool')
        symbol_tool = ndk / 'llvm-nm'
        symbol_tool.write_bytes(b'nm tool')
        (evidence / 'direct-sources').write_text(f'{direct}\n', encoding='utf-8')
        archive = build / 'archives/libllama.a'
        archive.parent.mkdir(parents=True)
        archive.write_bytes(b'archive')
        archive_report = build / 'validated-kotoha-runtime-link/kotoha-runtime.map.archives.json'
        archive_report.parent.mkdir(parents=True)
        archive_report.write_text(json.dumps({
            'schema': 2,
            'archives': [{'root': 'build', 'path': 'archives/libllama.a',
                          'members': ['archives/llama.cpp.o']}],
        }), encoding='utf-8')
        return build, evidence, ndk, llama, source_root, ninja, symbol_tool

    def _extraction_evidence(self, member=None, symbols=(), count=1, complete=True):
        evidence = {'symbols': {}, 'counts': {}, 'complete_archives': set()}
        if member is not None:
            key = ('archives/libllama.a', member)
            evidence['symbols'][key] = set(symbols)
            evidence['counts'][key] = count
            if complete:
                evidence['complete_archives'].add(key[0])
        return evidence

    def _ninja_output(self, ninja, build, tool, targets):
        if tool == 'query':
            target = targets[0]
            return subprocess.CompletedProcess(
                [], 0,
                f'{target}:\n  input: CXX_STATIC_LIBRARY_LINKER__llama_Debug\n'
                '    CMakeFiles/llama.dir/llama.cpp.o\n  outputs:\n'
                '    libkotoha_android_runtime.so\n', '')
        if tool != 'deps':
            raise AssertionError(f'unexpected Ninja tool: {tool}')
        mapping = json.loads((build / 'ninja-deps.json').read_text(encoding='utf-8'))
        rows = []
        for target in targets:
            if target not in mapping:
                continue
            paths = mapping[target]
            rows.append(f'{target}: #deps {len(paths)}, deps mtime 1 (VALID)')
            rows.extend(f'    {path}' for path in paths)
            rows.append('')
        return subprocess.CompletedProcess([], 0, '\n'.join(rows), '')

    def test_records_direct_and_selected_project_compile_closure(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            build, evidence, ndk, llama, source_root, ninja, symbol_tool = self._fixture(root)
            with patch('tools.android_runtime_source_provenance._run_ninja',
                       side_effect=self._ninja_output) as run:
                report = source_provenance(
                    build, evidence, ndk, llama, source_root, ninja, symbol_tool, self._extraction_evidence(), 1024 * 1024)
            self.assertEqual(run.call_args_list[0].args[2:],
                             ('query', ['archives/libllama.a']))
            self.assertEqual(run.call_args_list[1].args[2:],
                             ('deps', ['CMakeFiles/kotoha_android_runtime.dir/direct.cpp.o',
                                       'CMakeFiles/llama.dir/llama.cpp.o']))
            self.assertEqual(
                report['ninja_sha256'],
                '77641a38cc7610e317e6c6d2225bdba6ddb388332425d65ee75fbdd591dc43d8')
            self.assertEqual(report['llama.cpp'], {'revision': 'a' * 40, 'archive_sha256': 'b' * 64})
            self.assertEqual(len(report['compile_units']), 2)
            self.assertEqual(report['compile_units'][0]['archive'], 'direct')
            self.assertEqual(report['compile_units'][1]['archive'], 'libllama.a')
            self.assertEqual(report['compile_units'][1]['object'],
                             'CMakeFiles/llama.dir/llama.cpp.o')
            inputs = {(row['origin'], row['path']) for row in report['source_and_header_inputs']}
            self.assertIn(('kotoha', 'android/app/src/main/cpp/runtime.h'), inputs)
            self.assertIn(('llama.cpp', 'include/llama.h'), inputs)
            self.assertIn(('generated', 'generated/config.h'), inputs)
            self.assertIn(('ndk', 'sysroot/include/c++/header.h'), inputs)
            self.assertNotIn(str(root), json.dumps(report))

    def test_rejects_ambiguous_regular_archive_member_basename(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            build, evidence, ndk, llama, source_root, ninja, symbol_tool = self._fixture(root)

            def ambiguous_output(ninja, build, tool, targets):
                if tool != 'query':
                    return self._ninja_output(ninja, build, tool, targets)
                target = targets[0]
                return subprocess.CompletedProcess(
                    [], 0,
                    f'{target}:\n  input: CXX_STATIC_LIBRARY_LINKER__llama_Debug\n'
                    '    CMakeFiles/llama.dir/one/llama.cpp.o\n'
                    '    CMakeFiles/llama.dir/two/llama.cpp.o\n'
                    '  outputs:\n    libkotoha_android_runtime.so\n', '')

            with patch('tools.android_runtime_source_provenance._run_ninja',
                       side_effect=ambiguous_output):
                with self.assertRaisesRegex(ValueError, 'missing or ambiguous in Ninja inputs') as error:
                    source_provenance(
                        build, evidence, ndk, llama, source_root, ninja, symbol_tool, self._extraction_evidence(), 1024 * 1024)
            message = str(error.exception)
            self.assertIn('archive=archives/libllama.a', message)
            self.assertIn('member=archives/llama.cpp.o', message)
            self.assertIn('inputs=2; basename_matches=2', message)
            self.assertIn(
                'candidates=CMakeFiles/llama.dir/one/llama.cpp.o,'
                'CMakeFiles/llama.dir/two/llama.cpp.o', message)
            self.assertNotIn(str(root), message)

            symbol_tool.write_text(
                '#!/bin/sh\nprintf "%s\n" ambiguous_symbol\n', encoding='utf-8')
            symbol_tool.chmod(0o755)
            with patch('tools.android_runtime_source_provenance._run_ninja',
                       side_effect=ambiguous_output):
                with self.assertRaisesRegex(ValueError, 'missing or ambiguous in Ninja inputs'):
                    source_provenance(
                        build, evidence, ndk, llama, source_root, ninja, symbol_tool,
                        self._extraction_evidence(
                            'llama.cpp.o', {'ambiguous_symbol'}), 1024 * 1024)

    def test_disambiguates_regular_archive_member_with_unique_extraction_symbol(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            build, evidence, ndk, llama, source_root, ninja, symbol_tool = self._fixture(root)
            arm_source = llama / 'ggml-cpu/arch/arm/quants.c'
            core_source = llama / 'ggml-cpu/quants.c'
            arm_header = llama / 'ggml-cpu/arch/arm/arm.h'
            core_header = llama / 'ggml-cpu/core.h'
            for path, contents in ((arm_source, b'arm source'), (core_source, b'core source'),
                                   (arm_header, b'arm header'), (core_header, b'core header')):
                path.parent.mkdir(parents=True, exist_ok=True)
                path.write_bytes(contents)

            arm_object = build / 'CMakeFiles/llama.dir/ggml-cpu/arch/arm/quants.c.o'
            core_object = build / 'CMakeFiles/llama.dir/ggml-cpu/quants.c.o'
            for path, contents in ((arm_object, b'arm object'), (core_object, b'core object')):
                path.parent.mkdir(parents=True, exist_ok=True)
                path.write_bytes(contents)
            compile_database = json.loads((build / 'compile_commands.json').read_text())
            compile_database.extend([
                {'directory': str(build), 'file': str(arm_source),
                 'command': f'clang -c {arm_source} -o {arm_object}'},
                {'directory': str(build), 'file': str(core_source),
                 'command': f'clang -c {core_source} -o {core_object}'},
            ])
            (build / 'compile_commands.json').write_text(json.dumps(compile_database))
            dependencies = json.loads((build / 'ninja-deps.json').read_text())
            dependencies[arm_object.relative_to(build).as_posix()] = [str(arm_source), str(arm_header)]
            dependencies[core_object.relative_to(build).as_posix()] = [str(core_source), str(core_header)]
            (build / 'ninja-deps.json').write_text(json.dumps(dependencies))

            archive_report = build / 'validated-kotoha-runtime-link/kotoha-runtime.map.archives.json'
            archive_report.write_text(json.dumps({
                'schema': 2,
                'archives': [{'root': 'build', 'path': 'archives/libllama.a',
                              'members': ['archives/quants.c.o']}],
            }))
            symbol_tool.write_text(
                '#!/bin/sh\n'
                'case "$4" in\n'
                '  */arch/arm/quants.c.o) printf "%s\n" arm_quant_symbol shared_quant_symbol ;;\n'
                '  */ggml-cpu/quants.c.o) printf "%s\n" core_quant_symbol shared_quant_symbol ;;\n'
                '  *) exit 1 ;;\n'
                'esac\n', encoding='utf-8')
            symbol_tool.chmod(0o755)

            def ambiguous_output(_ninja, _build, tool, targets):
                if tool == 'query':
                    target = targets[0]
                    return subprocess.CompletedProcess(
                        [], 0,
                        f'{target}:\n  input: CXX_STATIC_LIBRARY_LINKER__llama_Debug\n'
                        '    CMakeFiles/llama.dir/ggml-cpu/arch/arm/quants.c.o\n'
                        '    CMakeFiles/llama.dir/ggml-cpu/quants.c.o\n'
                        '  outputs:\n    libkotoha_android_runtime.so\n', '')
                return self._ninja_output(_ninja, _build, tool, targets)

            with patch('tools.android_runtime_source_provenance._run_ninja',
                       side_effect=ambiguous_output) as run:
                report = source_provenance(
                    build, evidence, ndk, llama, source_root, ninja, symbol_tool,
                    self._extraction_evidence(
                        'quants.c.o', {'arm_quant_symbol'}),
                    1024 * 1024)
                all_report = source_provenance(
                    build, evidence, ndk, llama, source_root, ninja, symbol_tool,
                    self._extraction_evidence(
                        'quants.c.o', {'shared_quant_symbol'}, count=2),
                    1024 * 1024)
                with self.assertRaisesRegex(
                        ValueError, 'missing or ambiguous in Ninja inputs'):
                    source_provenance(
                        build, evidence, ndk, llama, source_root, ninja, symbol_tool,
                        self._extraction_evidence(
                            'quants.c.o', {'arm_quant_symbol'}, complete=False),
                        1024 * 1024)

            compile_unit = next(row for row in report['compile_units'] if row['archive'] == 'libllama.a')
            self.assertEqual(compile_unit['object'], arm_object.relative_to(build).as_posix())
            inputs = {(row['origin'], row['path']) for row in report['source_and_header_inputs']}
            self.assertIn(('llama.cpp', 'ggml-cpu/arch/arm/quants.c'), inputs)
            self.assertIn(('llama.cpp', 'ggml-cpu/arch/arm/arm.h'), inputs)
            self.assertNotIn(('llama.cpp', 'ggml-cpu/quants.c'), inputs)
            self.assertNotIn(('llama.cpp', 'ggml-cpu/core.h'), inputs)
            self.assertNotIn('arm_quant_symbol', json.dumps(report))
            self.assertEqual(run.call_args_list[1].args[2:], (
                'deps', ['CMakeFiles/kotoha_android_runtime.dir/direct.cpp.o',
                         arm_object.relative_to(build).as_posix()]))

            selected_objects = {
                row['object'] for row in all_report['compile_units']
                if row['archive'] == 'libllama.a'
            }
            self.assertEqual(selected_objects, {
                arm_object.relative_to(build).as_posix(),
                core_object.relative_to(build).as_posix(),
            })
            all_inputs = {(row['origin'], row['path'])
                          for row in all_report['source_and_header_inputs']}
            self.assertIn(('llama.cpp', 'ggml-cpu/arch/arm/arm.h'), all_inputs)
            self.assertIn(('llama.cpp', 'ggml-cpu/core.h'), all_inputs)

    def test_rejects_dependency_outside_pinned_roots(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            build, evidence, ndk, llama, source_root, ninja, symbol_tool = self._fixture(root)
            outside = root / 'untracked.h'
            outside.write_bytes(b'untracked')
            dependency_file = build / 'ninja-deps.json'
            mapping = json.loads(dependency_file.read_text(encoding='utf-8'))
            mapping['CMakeFiles/kotoha_android_runtime.dir/direct.cpp.o'].append(str(outside))
            dependency_file.write_text(json.dumps(mapping), encoding='utf-8')
            with patch('tools.android_runtime_source_provenance._run_ninja',
                       side_effect=self._ninja_output):
                with self.assertRaisesRegex(ValueError, 'outside pinned roots'):
                    source_provenance(
                        build, evidence, ndk, llama, source_root, ninja, symbol_tool, self._extraction_evidence(), 1024 * 1024)

    def test_rejects_stale_ninja_dependency_record(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            build, evidence, ndk, llama, source_root, ninja, symbol_tool = self._fixture(root)

            def stale_output(*args):
                result = self._ninja_output(*args)
                return subprocess.CompletedProcess(
                    [], 0, result.stdout.replace('(VALID)', '(STALE)'), '')

            with patch('tools.android_runtime_source_provenance._run_ninja',
                       side_effect=stale_output):
                with self.assertRaisesRegex(ValueError, 'invalid runtime Ninja'):
                    source_provenance(
                        build, evidence, ndk, llama, source_root, ninja, symbol_tool, self._extraction_evidence(), 1024 * 1024)

    def test_rejects_missing_ninja_dependency_record(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            build, evidence, ndk, llama, source_root, ninja, symbol_tool = self._fixture(root)
            (build / 'ninja-deps.json').write_text('{}', encoding='utf-8')
            with patch('tools.android_runtime_source_provenance._run_ninja',
                       side_effect=self._ninja_output):
                with self.assertRaisesRegex(ValueError, 'record is missing'):
                    source_provenance(
                        build, evidence, ndk, llama, source_root, ninja, symbol_tool, self._extraction_evidence(), 1024 * 1024)


if __name__ == '__main__':
    unittest.main()
