"""Contract tests for metadata-only Android APK membership evidence."""

import hashlib
import json
from subprocess import CompletedProcess
import tempfile
import unittest
from unittest.mock import patch
import warnings
from pathlib import Path
from zipfile import BadZipFile, ZipFile

from tools.android_apk_inventory import build_inventory, main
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


class AndroidApkInventoryTests(unittest.TestCase):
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
            self.assertEqual(report["schema_version"], 4)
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
        with tempfile.TemporaryDirectory() as temporary:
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
            cc = ndk / 'clang'
            cc.write_bytes(b'compiler')
            map_path = build / 'kotoha-runtime.map.pending'
            private_section = '.text._ZN3private12secretSymbolEv'
            map_path.write_text(
                f'  1000 1000 8 4 .text\n'
                f'  1000 1000 8 4 {archive}(regex.cpp.o):({private_section})\n',
                encoding='utf-8',
            )
            (evidence / 'inputs').write_text(
                f'{build}\n{ndk}\n{linked}\n{cc}\n{cc}\n{map_path}\n', encoding='utf-8')
            (ndk / 'source.properties').write_text('Pkg.Revision = 28.2.13676358\n')
            (evidence / 'archives').write_text(
                f'members\textracted\tarchive\n2\t1\t{archive}\n2\t0\t{archive}\n',
                encoding='utf-8')
            (evidence / 'extractions').write_text(
                f'reference\textracted\tsymbol\nprivate.o\t{archive}(regex.cpp.o)\tprivateSymbol\n',
                encoding='utf-8')
            map_digest = hashlib.sha256(map_path.read_bytes()).hexdigest()
            elf = {'build_id': 'abcd', 'needed': ['libm.so']}
            with patch('tools.android_runtime_link._elf', side_effect=[elf, elf]) as inspect:
                _write_apk(apk, {f'lib/{abi.name}/{RUNTIME}': b'packaged'})
                report = build_inventory(
                    apk, notices={}, source_sha=SOURCE_SHA, run_id='123', run_attempt='1',
                    link_evidence=root / 'evidence', link_map_max_bytes=4096)
                link = report['native_libraries'][0]['link']
                digest = hashlib.sha256(b'compiler').hexdigest()
                self.assertEqual(link['configured_clang_sha256'], {'c': digest, 'cxx': digest})
                self.assertEqual(link['needed'], ['libm.so'])
                retained = link['retained_sections']
                self.assertEqual(retained['schema_version'], 1)
                self.assertEqual(retained['map']['sha256'], map_digest)
                self.assertEqual(link['build_id'], elf['build_id'])
                self.assertEqual(report['native_libraries'][0]['sha256'],
                                 hashlib.sha256(b'packaged').hexdigest())
                self.assertEqual(retained['archive_count'], 1)
                self.assertEqual(retained['member_count'], 1)
                self.assertEqual(retained['contribution_count'], 1)
                self.assertEqual(retained['archives'][0]['archive'], archive.name)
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
                inspect.side_effect = [elf, {'build_id': 'abce', 'needed': ['libm.so']}]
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
