import json
from pathlib import Path
import tempfile
import unittest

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
        direct_depfile = direct_object.with_suffix('.o.d')
        llama_depfile = llama_object.with_suffix('.o.d')
        direct_depfile.write_text(
            f'{direct_object}: {direct} ' + '\\' + '\n  ' +
            f'{kotoha_header} {ndk_header}\n', encoding='utf-8')
        llama_depfile.write_text(
            f'{llama_object}: {llama_source} {llama_header} {generated_header} {ndk_header}\n',
            encoding='utf-8')
        (build / 'compile_commands.json').write_text(json.dumps([
            {'directory': str(build), 'file': str(direct), 'output': str(direct_object),
             'command': f'clang++ -c {direct} -o {direct_object} -MF {direct_depfile}'},
            {'directory': str(build), 'file': str(llama_source), 'output': str(llama_object),
             'command': f'clang++ -c {llama_source} -o {llama_object} -MF {llama_depfile}'},
        ]), encoding='utf-8')
        (evidence / 'direct-sources').write_text(f'{direct}\n', encoding='utf-8')
        archive_report = build / 'validated-kotoha-runtime-link/kotoha-runtime.map.archives.json'
        archive_report.parent.mkdir(parents=True)
        archive_report.write_text(json.dumps({
            'schema': 2,
            'archives': [{'root': 'build', 'path': 'libllama.a',
                          'members': ['CMakeFiles/llama.dir/llama.cpp.o']}],
        }), encoding='utf-8')
        return build, evidence, ndk, llama, source_root, direct_depfile

    def test_records_direct_and_selected_project_compile_closure(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            build, evidence, ndk, llama, source_root, _ = self._fixture(root)
            report = source_provenance(build, evidence, ndk, llama, source_root, 1024 * 1024)
            self.assertEqual(report['llama.cpp'], {'revision': 'a' * 40, 'archive_sha256': 'b' * 64})
            self.assertEqual(len(report['compile_units']), 2)
            self.assertEqual(report['compile_units'][0]['archive'], 'direct')
            self.assertEqual(report['compile_units'][1]['archive'], 'libllama.a')
            inputs = {(row['origin'], row['path']) for row in report['source_and_header_inputs']}
            self.assertIn(('kotoha', 'android/app/src/main/cpp/runtime.h'), inputs)
            self.assertIn(('llama.cpp', 'include/llama.h'), inputs)
            self.assertIn(('generated', 'generated/config.h'), inputs)
            self.assertIn(('ndk', 'sysroot/include/c++/header.h'), inputs)
            self.assertNotIn(str(root), json.dumps(report))

    def test_rejects_dependency_outside_pinned_roots(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            build, evidence, ndk, llama, source_root, depfile = self._fixture(root)
            outside = root / 'untracked.h'
            outside.write_bytes(b'untracked')
            depfile.write_text(depfile.read_text() + f'{outside}\n', encoding='utf-8')
            with self.assertRaisesRegex(ValueError, 'outside pinned roots'):
                source_provenance(build, evidence, ndk, llama, source_root, 1024 * 1024)


if __name__ == '__main__':
    unittest.main()
