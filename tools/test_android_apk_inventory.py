"""Contract tests for metadata-only Android APK membership evidence."""

import hashlib
import json
import subprocess
from shlex import quote
import tempfile
import unittest
from unittest.mock import patch
import warnings
from pathlib import Path
from zipfile import BadZipFile, ZipFile

from tools.android_apk_inventory import build_inventory, main
from tools.android_runtime_link import _archives, _selected_member_bytes, inspect_elf
from tools.release_artifacts import FLUTTER_ASSETS, tracked_notices

SOURCE_SHA = "a" * 40
RUNTIME = "libkotoha_android_runtime.so"
LICENSE = "assets/licenses/llama.cpp-MIT.txt"
APK_LICENSE = f"assets/flutter_assets/{LICENSE}"
NOTICES = tracked_notices(FLUTTER_ASSETS["android"])


def _write_apk(path: Path, entries: dict[str, bytes]) -> None:
    with ZipFile(path, "w") as archive:
        for name, contents in entries.items():
            archive.writestr(name, contents)


class SelectedArchiveMemberTests(unittest.TestCase):
    def _archive_tool(
        self, root: Path, members: list[str], member_body: str = 'exit 2',
    ) -> Path:
        tool = root / 'llvm-ar'
        listing = ' '.join(quote(member) for member in members)
        tool.write_text(
            '#!/bin/sh\n'
            'case "$1" in\n'
            f't) printf "%s\\n" {listing} ;;\n'
            f'p) {member_body} ;;\n'
            '*) exit 2 ;;\n'
            'esac\n',
            encoding='utf-8',
        )
        tool.chmod(0o755)
        return tool

    def test_hashes_unique_members_and_marks_duplicate_names_ambiguous(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            archive_tool = self._archive_tool(
                root,
                ['unique.o', 'duplicate.o', 'duplicate.o'],
                '[ "$3" = unique.o ] || exit 2; printf "%s" "exact object bytes"',
            )
            archive = root / 'runtime.a'
            archive.write_bytes(b'archive')

            records = _selected_member_bytes(
                archive_tool, archive, ['duplicate.o', 'unique.o', 'unique.o'])

            self.assertEqual(records, [
                {
                    'member': 'duplicate.o', 'status': 'duplicate_name',
                    'archive_occurrences': 2,
                },
                {
                    'member': 'unique.o', 'status': 'hashed',
                    'size_bytes': len(b'exact object bytes'),
                    'sha256': hashlib.sha256(b'exact object bytes').hexdigest(),
                },
            ])
            self.assertNotIn(str(archive), json.dumps(records))
            self.assertNotIn('exact object bytes', json.dumps(records))

    def test_missing_selected_member_fails_closed(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            archive_tool = self._archive_tool(root, ['present.o'])
            archive = root / 'runtime.a'
            archive.write_bytes(b'archive')
            with self.assertRaisesRegex(ValueError, 'selected NDK archive member is missing'):
                _selected_member_bytes(archive_tool, archive, ['missing.o'])

    def test_projects_lld_extraction_symbols_to_build_relative_archive_members(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            build, ndk, evidence = root / 'build', root / 'ndk', root / 'evidence'
            build.mkdir(); ndk.mkdir(); evidence.mkdir()
            archive = build / '_deps/llama/libggml-cpu.a'
            archive.parent.mkdir(parents=True)
            archive.write_bytes(b'project archive')
            (evidence / 'archives').write_text(
                f'members\textracted\tarchive\n16\t1\t{archive}\n', encoding='utf-8')
            (evidence / 'extractions').write_text(
                'reference\textracted\tsymbol\n'
                f'runtime.o\t{archive}(quants.c.o)\tarm_quant_symbol\n', encoding='utf-8')

            records, extraction_evidence = _archives(
                evidence, build, ndk, root, root / 'unused-llvm-ar')

            self.assertEqual(records[0]['archive'], 'libggml-cpu.a')
            self.assertEqual(extraction_evidence, {
                'symbols': {
                    ('_deps/llama/libggml-cpu.a', 'quants.c.o'): {'arm_quant_symbol'},
                },
                'counts': {('_deps/llama/libggml-cpu.a', 'quants.c.o'): 1},
                'complete_archives': {'_deps/llama/libggml-cpu.a'},
            })

            (evidence / 'archives').write_text(
                f'members\textracted\tarchive\n16\t2\t{archive}\n',
                encoding='utf-8')
            _, incomplete = _archives(evidence, build, ndk, root, root / 'unused-llvm-ar')
            self.assertEqual(incomplete['counts'], {
                ('_deps/llama/libggml-cpu.a', 'quants.c.o'): 1,
            })
            self.assertEqual(incomplete['complete_archives'], set())

    def test_archive_index_and_member_output_are_bounded(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            archive = root / 'runtime.a'
            archive.write_bytes(b'archive')

            index_tool = self._archive_tool(root, ['unique.o'])
            with patch('tools.android_runtime_link.MAX_ARCHIVE_INDEX_BYTES', 4):
                with self.assertRaisesRegex(ValueError, 'cannot inspect NDK archive members'):
                    _selected_member_bytes(index_tool, archive, ['unique.o'])

            member_tool = self._archive_tool(
                root, ['unique.o'], "while :; do printf '%s' 0123456789; done",
            )
            with patch('tools.android_runtime_link.MAX_ARCHIVE_MEMBER_BYTES', 4):
                with self.assertRaisesRegex(ValueError, 'cannot read selected NDK archive member'):
                    _selected_member_bytes(member_tool, archive, ['unique.o'])


class PackagedElfMetadataTests(unittest.TestCase):
    def test_records_ordered_needed_names_and_allows_empty_dependencies(self):
        with tempfile.TemporaryDirectory() as temporary:
            path = Path(temporary) / 'library.so'
            path.write_bytes(b'fixture')
            cases = [
                (
                    b'Dynamic section at offset 0x100 contains 2 entries:\n'
                    b' 0x0000000000000001 (NEEDED) Shared library: [libc.so]\n'
                    b' 0x0000000000000001 (NEEDED) Shared library: [libm.so]\n'
                    b'Build ID: abcd\n',
                    {'build_id': 'abcd', 'dt_needed': ['libc.so', 'libm.so']},
                ),
                (
                    b'Dynamic section at offset 0x100 contains 1 entry:\n',
                    {'build_id': None, 'dt_needed': []},
                ),
            ]
            for output, expected in cases:
                with self.subTest(expected=expected):
                    completed = subprocess.CompletedProcess([], 0, output, b'')
                    with patch('tools.android_runtime_link.subprocess.run',
                               return_value=completed):
                        self.assertEqual(inspect_elf(path), expected)


class AndroidApkInventoryTests(unittest.TestCase):
    def setUp(self):
        self.elf = {'build_id': 'abcd', 'dt_needed': ['libc.so']}
        patcher = patch('tools.android_runtime_link.inspect_elf', return_value=self.elf)
        patcher.start()
        self.addCleanup(patcher.stop)

    def test_inventory_hashes_selected_members_but_not_other_payloads(self):
        with tempfile.TemporaryDirectory() as temporary:
            apk = Path(temporary) / "app-debug.apk"
            _write_apk(apk, {
                f"lib/x86_64/{RUNTIME}": b"x86 runtime",
                f"lib/arm64-v8a/{RUNTIME}": b"arm runtime",
                APK_LICENSE: Path(LICENSE).read_bytes(),
                "assets/user/model.gguf": b"user model bytes",
            })
            report = build_inventory(
                apk, source_sha=SOURCE_SHA, run_id="123", run_attempt="2",
                notices={APK_LICENSE: NOTICES[APK_LICENSE]},
            )
            self.assertEqual(report["schema_version"], 8)
            self.assertEqual(report["source_sha"], SOURCE_SHA)
            self.assertEqual(report["run_id"], "123")
            self.assertEqual(report["run_attempt"], "2")
            self.assertEqual(report["apk"]["size_bytes"], apk.stat().st_size)
            self.assertEqual(
                report["apk"]["sha256"], hashlib.sha256(apk.read_bytes()).hexdigest()
            )
            self.assertEqual(
                [row["path"] for row in report["native_libraries"]],
                [f"lib/arm64-v8a/{RUNTIME}", f"lib/x86_64/{RUNTIME}"],
            )
            self.assertEqual(
                report["native_libraries"][0]["sha256"],
                hashlib.sha256(b"arm runtime").hexdigest(),
            )
            self.assertEqual(
                [row['elf'] for row in report['native_libraries']],
                [self.elf, self.elf],
            )
            self.assertEqual(
                [row["path"] for row in report["license_assets"]], [APK_LICENSE]
            )
            self.assertEqual(
                report["license_assets"][0]["sha256"],
                hashlib.sha256(Path(LICENSE).read_bytes()).hexdigest(),
            )
            self.assertNotIn("model.gguf", json.dumps(report))
            self.assertNotIn("user model bytes", json.dumps(report))

    def test_missing_required_asset_duplicate_and_invalid_apk_fail_closed(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            for entries, error in [({}, "required license asset missing"),
                                   ({APK_LICENSE: b"wrong"}, "changed android notice")]:
                apk = root / "bad-notice.apk"
                _write_apk(apk, entries)
                with self.assertRaisesRegex(ValueError, error):
                    build_inventory(apk, notices=NOTICES, source_sha=SOURCE_SHA,
                                    run_id="1", run_attempt="1")

            duplicate = root / "duplicate.apk"
            with warnings.catch_warnings():
                warnings.simplefilter("ignore", UserWarning)
                with ZipFile(duplicate, "w") as archive:
                    archive.writestr(f"lib/arm64-v8a/{RUNTIME}", b"one")
                    archive.writestr(f"lib/arm64-v8a/{RUNTIME}", b"two")
            with self.assertRaisesRegex(ValueError, "duplicate selected APK member"):
                build_inventory(
                    duplicate, notices={}, source_sha=SOURCE_SHA, run_id="1", run_attempt="1"
                )

            invalid = root / "invalid.apk"
            invalid.write_bytes(b"not a ZIP")
            with self.assertRaises(BadZipFile):
                build_inventory(
                    invalid, notices={}, source_sha=SOURCE_SHA, run_id="1", run_attempt="1"
                )

    def test_runtime_link_records_retained_sections_without_private_names(self):
        source_root = Path(__file__).resolve().parents[1]
        with tempfile.TemporaryDirectory(dir=source_root) as temporary:
            root = Path(temporary)
            abi = root / 'arm64-v8a'
            build, ndk = abi / 'build', abi / 'ndk'
            evidence = root / 'evidence' / abi.name
            build.mkdir(parents=True)
            ndk.mkdir()
            evidence.mkdir(parents=True)
            apk = root / 'app.apk'
            linked = build / RUNTIME
            linked.write_bytes(b'linked')
            archive = ndk / 'toolchains' / 'libc++_static.a'
            archive.parent.mkdir(parents=True)
            archive.write_bytes(b'archive')
            project_archive = build / '_deps/llama/libllama.a'
            project_archive.parent.mkdir(parents=True)
            project_archive.write_bytes(b'project archive')
            cc = ndk / 'clang'
            cc.write_bytes(b'compiler')
            (ndk / 'llvm-ar').write_bytes(b'archive tool')
            (ndk / 'llvm-nm').write_bytes(b'nm tool')
            map_path = build / 'kotoha-runtime.map.pending'
            private_section = '.text._ZN3private12secretSymbolEv'
            map_path.write_text(
                f'  1000 1000 32 4 .text\n'
                f'  1000 1000 8 4 {archive}(regex.cpp.o):({private_section})\n'
                f'  1010 1010 8 4 {project_archive}(../../CMakeFiles/llama.dir/llama.cpp.o):'
                f'({private_section})\n',
                encoding='utf-8',
            )
            direct_source = source_root / 'android/app/src/main/cpp/native_runtime_jni.cpp'
            direct_object = build / 'CMakeFiles/kotoha_android_runtime.dir/native_runtime_jni.cpp.o'
            direct_object.parent.mkdir(parents=True)
            direct_object.write_bytes(b'native object')
            header = source_root / 'android/app/src/main/cpp/kotoha_runtime_internal.h'
            ndk_header = ndk / 'sysroot/include/android/log.h'
            ndk_header.parent.mkdir(parents=True)
            ndk_header.write_bytes(b'ndk header')
            llama_source = build / '_deps/llama_cpp-src'
            llama_source_file = llama_source / 'src/llama.cpp'
            llama_source_file.parent.mkdir(parents=True)
            llama_source_file.write_bytes(b'llama source')
            llama_header = llama_source / 'include/llama.h'
            llama_header.parent.mkdir(parents=True)
            llama_header.write_bytes(b'llama header')
            llama_object = build / 'CMakeFiles/llama.dir/llama.cpp.o'
            llama_object.parent.mkdir(parents=True)
            llama_object.write_bytes(b'llama object')
            (build / 'compile_commands.json').write_text(json.dumps([
                {'directory': str(build), 'file': str(direct_source),
                 'command': f'clang++ -c {direct_source} -o {direct_object}'},
                {'directory': str(build), 'file': str(llama_source_file),
                 'command': f'clang++ -c {llama_source_file} -o {llama_object}'},
            ]), encoding='utf-8')
            ninja = root / 'ninja'
            ninja.write_bytes(b'ninja tool')
            (evidence / 'direct-sources').write_text(f'{direct_source}\n', encoding='utf-8')
            (evidence / 'inputs').write_text(
                f'{build}\n{ndk}\n{linked}\n{cc}\n{cc}\n{map_path}\n{llama_source}\n{ninja}\n',
                encoding='utf-8')
            (ndk / 'source.properties').write_text('Pkg.Revision = 28.2.13676358\n')
            (evidence / 'archives').write_text(
                f'members\textracted\tarchive\n'
                f'2\t1\t{archive}\n2\t0\t{archive}\n'
                f'1\t1\t{project_archive}\n', encoding='utf-8')
            (evidence / 'extractions').write_text(
                f'reference\textracted\tsymbol\n'
                f'private.o\t{archive}(regex.cpp.o)\tprivateSymbol\n'
                f'project.o\t{project_archive}(llama.cpp.o)\tprivateSymbol\n',
                encoding='utf-8')
            map_digest = hashlib.sha256(map_path.read_bytes()).hexdigest()
            elf = {'build_id': 'abcd', 'dt_needed': ['libm.so']}
            member_bytes = [{
                'member': 'regex.cpp.o', 'status': 'hashed', 'size_bytes': len(b'regex object'),
                'sha256': hashlib.sha256(b'regex object').hexdigest(),
            }]
            deps_output = (
                f'{direct_object.relative_to(build).as_posix()}: #deps 3, deps mtime 1 (VALID)\n'
                f'    {direct_source}\n    {header}\n    {ndk_header}\n'
                f'{llama_object.relative_to(build).as_posix()}: #deps 2, deps mtime 1 (VALID)\n'
                f'    {llama_source_file}\n    {llama_header}\n')

            def ninja_output(_ninja, _build, tool, targets):
                if tool == 'query':
                    target = targets[0]
                    return subprocess.CompletedProcess(
                        [], 0,
                        f'{target}:\n  input: CXX_STATIC_LIBRARY_LINKER__llama_Debug\n'
                        '    CMakeFiles/llama.dir/llama.cpp.o\n  outputs:\n'
                        '    libkotoha_android_runtime.so\n', '')
                if tool == 'deps':
                    return subprocess.CompletedProcess([], 0, deps_output, '')
                raise AssertionError(f'unexpected Ninja tool: {tool}')

            with (patch('tools.android_runtime_link.inspect_elf', side_effect=[elf, elf]) as inspect,
                  patch('tools.android_runtime_link._selected_member_bytes',
                        return_value=member_bytes),
                  patch('tools.android_runtime_source_provenance._run_ninja',
                        side_effect=ninja_output) as ninja_run):
                _write_apk(apk, {f'lib/{abi.name}/{RUNTIME}': b'packaged'})
                report = build_inventory(
                    apk, notices={}, source_sha=SOURCE_SHA, run_id='123', run_attempt='1',
                    link_evidence=root / 'evidence', link_map_max_bytes=4096)
                link = report['native_libraries'][0]['link']
                digest = hashlib.sha256(b'compiler').hexdigest()
                self.assertEqual(link['configured_clang_sha256'], {'c': digest, 'cxx': digest})
                self.assertEqual(
                    link['configured_llvm_ar_sha256'], hashlib.sha256(b'archive tool').hexdigest())
                self.assertEqual(
                    link['configured_llvm_nm_sha256'], hashlib.sha256(b'nm tool').hexdigest())
                self.assertEqual(report['native_libraries'][0]['elf'], elf)
                ndk_archive = next(row for row in link['archives'] if row['archive'] == archive.name)
                self.assertEqual(ndk_archive['selected_member_bytes'], member_bytes)
                self.assertEqual(ndk_archive['ndk_path'], 'toolchains/libc++_static.a')
                self.assertEqual(
                    ndk_archive['git_blob_sha1'],
                    hashlib.sha1(b'blob 7\0archive', usedforsecurity=False).hexdigest())
                project_record = next(
                    row for row in link['archives'] if row['archive'] == project_archive.name)
                self.assertNotIn('ndk_path', project_record)
                self.assertNotIn('git_blob_sha1', project_record)
                provenance = link['source_provenance']
                self.assertEqual(provenance['schema_version'], 1)
                self.assertEqual(len(provenance['compile_units']), 2)
                self.assertEqual(provenance['compile_units'][0]['source'], {
                    'origin': 'kotoha', 'path': 'android/app/src/main/cpp/native_runtime_jni.cpp',
                })
                self.assertEqual(provenance['compile_units'][1]['source'], {
                    'origin': 'llama.cpp', 'path': 'src/llama.cpp',
                })
                self.assertEqual(ninja_run.call_args_list[0].args[2:],
                                 ('query', ['_deps/llama/libllama.a']))
                self.assertEqual(ninja_run.call_args_list[1].args[2:],
                                 ('deps', [direct_object.relative_to(build).as_posix(),
                                           llama_object.relative_to(build).as_posix()]))
                self.assertIn({
                    'origin': 'ndk', 'path': 'sysroot/include/android/log.h',
                    'size_bytes': len(b'ndk header'),
                    'sha256': hashlib.sha256(b'ndk header').hexdigest(),
                }, provenance['source_and_header_inputs'])
                self.assertIn({'origin': 'llama.cpp', 'path': 'src/llama.cpp',
                               'size_bytes': len(b'llama source'),
                               'sha256': hashlib.sha256(b'llama source').hexdigest()},
                              provenance['source_and_header_inputs'])
                self.assertIn({'origin': 'llama.cpp', 'path': 'include/llama.h',
                               'size_bytes': len(b'llama header'),
                               'sha256': hashlib.sha256(b'llama header').hexdigest()},
                              provenance['source_and_header_inputs'])
                retained = link['retained_sections']
                self.assertEqual(retained['schema_version'], 1)
                self.assertEqual(retained['map']['sha256'], map_digest)
                self.assertEqual(report['native_libraries'][0]['sha256'],
                                 hashlib.sha256(b'packaged').hexdigest())
                self.assertEqual(retained['archive_count'], 2)
                self.assertEqual(retained['member_count'], 2)
                self.assertEqual(retained['contribution_count'], 2)
                self.assertEqual({row['archive'] for row in retained['archives']},
                                 {archive.name, project_archive.name})
                member = retained['archives'][0]['members'][0]
                input_id = hashlib.sha256(
                    b'kotoha-android-runtime-section-v1\0input\0' +
                    private_section.encode('utf-8')).hexdigest()
                output_id = hashlib.sha256(
                    b'kotoha-android-runtime-section-v1\0output\0.text').hexdigest()
                self.assertEqual(member['input_section_ids'], [input_id])
                self.assertEqual(member['output_section_ids'], [output_id])
                encoded = json.dumps(report)
                self.assertNotIn(private_section, encoded)
                self.assertNotIn('secretSymbol', encoded)
                self.assertNotIn(temporary, encoded)
                self.assertNotIn('regex.cpp.o', json.dumps(retained))
                self.assertNotIn('privateSymbol', encoded)
                self.assertEqual(inspect.call_count, 2)

                _write_apk(apk, {f'lib/{abi.name}/{RUNTIME}': b'packaged'})
                map_path.write_text('map still present for mismatch check\n', encoding='utf-8')
                inspect.side_effect = [elf, {'build_id': 'abce', 'dt_needed': ['libm.so']}]
                with self.assertRaisesRegex(ValueError, 'does not match'):
                    build_inventory(
                        apk, notices={}, source_sha=SOURCE_SHA, run_id='123', run_attempt='1',
                        link_evidence=root / 'evidence', link_map_max_bytes=4096)

    def test_cli_writes_only_metadata(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            apk, output = root / "app.apk", root / "inventory.json"
            _write_apk(apk, {
                f"lib/arm64-v8a/{RUNTIME}": b"native payload",
                **{name: Path(name.removeprefix(FLUTTER_ASSETS["android"])).read_bytes()
                   for name in NOTICES},
            })
            self.assertEqual(main([
                "--apk", str(apk), "--output", str(output), "--source-sha", SOURCE_SHA,
                "--run-id", "123", "--run-attempt", "1",
            ]), 0)
            report = json.loads(output.read_text(encoding="utf-8"))
            self.assertEqual({row["path"] for row in report["license_assets"]}, NOTICES.keys())
            text = output.read_text(encoding="utf-8")
            self.assertNotIn("native payload", text)
            self.assertNotIn("Permission is hereby granted", text)


if __name__ == "__main__":
    unittest.main()
