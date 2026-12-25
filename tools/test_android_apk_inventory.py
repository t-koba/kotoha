"""Contract tests for metadata-only Android APK membership evidence."""

import hashlib
import json
import tempfile
import unittest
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
