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

SOURCE_SHA = "a" * 40
RUNTIME = "libkotoha_android_runtime.so"
LICENSE = "assets/licenses/llama.cpp-MIT.txt"
APK_LICENSE = f"assets/flutter_assets/{LICENSE}"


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
                APK_LICENSE: b"MIT notice",
                "assets/user/model.gguf": b"user model bytes",
            })
            report = build_inventory(
                apk, source_sha=SOURCE_SHA, run_id="123", run_attempt="2",
                required_license_assets=(LICENSE,),
            )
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
                hashlib.sha256(b"MIT notice").hexdigest(),
            )
            self.assertNotIn("model.gguf", json.dumps(report))
            self.assertNotIn("user model bytes", json.dumps(report))

    def test_missing_required_asset_duplicate_and_invalid_apk_fail_closed(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            no_notice = root / "no-notice.apk"
            _write_apk(no_notice, {f"lib/arm64-v8a/{RUNTIME}": b"runtime"})
            with self.assertRaisesRegex(ValueError, "required license asset missing"):
                build_inventory(
                    no_notice, source_sha=SOURCE_SHA, run_id="1", run_attempt="1",
                    required_license_assets=(LICENSE,),
                )

            duplicate = root / "duplicate.apk"
            with warnings.catch_warnings():
                warnings.simplefilter("ignore", UserWarning)
                with ZipFile(duplicate, "w") as archive:
                    archive.writestr(f"lib/arm64-v8a/{RUNTIME}", b"one")
                    archive.writestr(f"lib/arm64-v8a/{RUNTIME}", b"two")
            with self.assertRaisesRegex(ValueError, "duplicate selected APK member"):
                build_inventory(
                    duplicate, source_sha=SOURCE_SHA, run_id="1", run_attempt="1"
                )

            invalid = root / "invalid.apk"
            invalid.write_bytes(b"not a ZIP")
            with self.assertRaises(BadZipFile):
                build_inventory(
                    invalid, source_sha=SOURCE_SHA, run_id="1", run_attempt="1"
                )

    def test_runtime_link_requires_matching_elf_and_omits_paths_and_symbols(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            abi = root / 'arm64-v8a'
            abi.mkdir()
            apk = root / 'app.apk'
            _write_apk(apk, {f'lib/{abi.name}/{RUNTIME}': b'runtime'})
            (abi / RUNTIME).write_bytes(b'linked')
            (abi / 'inputs').write_text(f'{abi}\n{abi}\n{abi / RUNTIME}\n')
            (abi / 'source.properties').write_text('Pkg.Revision = 28.2.13676358\n')
            archive = abi / 'libc++_static.a'
            archive.write_bytes(b'archive')
            (abi / 'archives').write_text(
                f'members\textracted\tarchive\n2\t1\t{archive}\n2\t0\t{archive}\n')
            (abi / 'extractions').write_text(
                f'reference\textracted\tsymbol\nprivate.o\t{archive}(regex.cpp.o)\tprivateSymbol\n')
            elf = (b'Build ID: abcd\nDynamic section at offset 0x1000 contains 1 entries:\n'
                   b' 0x01 (NEEDED) Shared library: [libm.so]\n')
            with patch('subprocess.run') as inspect:
                inspect.return_value.returncode = 0
                inspect.return_value.stdout = elf
                args = dict(source_sha=SOURCE_SHA, run_id='123', run_attempt='1', link_evidence=root)
                report = build_inventory(apk, **args)
                link = report['native_libraries'][0]['link']
                self.assertEqual(link['needed'], ['libm.so'])
                self.assertEqual(link['archives'], [{
                    'origin': 'ndk', 'archive': archive.name, 'members': 2, 'extracted': 1,
                    'named_extractions': ['regex.cpp.o'],
                    'sha256': hashlib.sha256(b'archive').hexdigest(),
                }])
                self.assertNotIn(temporary, json.dumps(report))
                self.assertNotIn('private', json.dumps(report))
                inspect.side_effect = [inspect.return_value,
                                       CompletedProcess([], 0, elf.replace(b'abcd', b'abce'))]
                with self.assertRaisesRegex(ValueError, 'does not match'):
                    build_inventory(apk, **args)

    def test_cli_writes_only_metadata(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            apk, output = root / "app.apk", root / "inventory.json"
            _write_apk(apk, {
                f"lib/arm64-v8a/{RUNTIME}": b"native payload",
                APK_LICENSE: b"notice bytes",
            })
            self.assertEqual(main([
                "--apk", str(apk), "--output", str(output), "--source-sha", SOURCE_SHA,
                "--run-id", "123", "--run-attempt", "1",
                "--require-license-asset", LICENSE,
            ]), 0)
            report = json.loads(output.read_text(encoding="utf-8"))
            self.assertEqual(report["license_assets"][0]["path"], APK_LICENSE)
            text = output.read_text(encoding="utf-8")
            self.assertNotIn("native payload", text)
            self.assertNotIn("notice bytes", text)


if __name__ == "__main__":
    unittest.main()
