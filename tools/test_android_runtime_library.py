"""Synthetic APK membership tests for the Android local translation runtime."""
import contextlib
import io
import subprocess
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch
from zipfile import ZipFile

from tools.check_android_runtime_library import (
    check_manual_workspace_baseline,
    main,
    runtime_library_abis,
)


class RuntimeLibraryTests(unittest.TestCase):
    def test_requires_complete_supported_abi_set(self):
        library = "libkotoha_android_runtime.so"
        cases = (
            (
                "supported-target",
                [f"lib/arm64-v8a/{library}", f"lib/x86_64/{library}"],
                {"arm64-v8a", "x86_64"},
                0,
            ),
            ("missing", ["lib/arm64-v8a/libapp.so"], set(), 1),
            ("partial", [f"lib/x86_64/{library}"], {"x86_64"}, 1),
            (
                "unexpected-abi",
                [f"lib/arm64-v8a/{library}", f"lib/x86_64/{library}",
                 f"lib/armeabi-v7a/{library}"],
                {"arm64-v8a", "x86_64", "armeabi-v7a"},
                1,
            ),
        )
        with tempfile.TemporaryDirectory() as tmpdir:
            for name, entries, expected_abis, expected_status in cases:
                with self.subTest(name=name):
                    apk = Path(tmpdir) / f"{name}.apk"
                    with ZipFile(apk, "w") as archive:
                        for entry in entries:
                            archive.writestr(entry, b"synthetic")
                    self.assertEqual(runtime_library_abis(apk), expected_abis)
                    output = io.StringIO()
                    with (
                        contextlib.redirect_stdout(output),
                        contextlib.redirect_stderr(output),
                    ):
                        self.assertEqual(
                            main(["--require", str(apk)]),
                            expected_status,
                        )
                    if expected_status == 0:
                        self.assertIn(
                            "Verified libkotoha_android_runtime.so", output.getvalue()
                        )
                    else:
                        self.assertIn("FAIL", output.getvalue())


class ManualWorkspaceBaselineTests(unittest.TestCase):
    def setUp(self):
        self.temporary = tempfile.TemporaryDirectory()
        self.addCleanup(self.temporary.cleanup)
        self.root = Path(self.temporary.name)
        self.apk = self.root / "app.apk"
        with ZipFile(self.apk, "w") as archive:
            archive.writestr("lib/arm64-v8a/libkotoha_android_runtime.so", b"arm64")
            archive.writestr("lib/x86_64/libkotoha_android_runtime.so", b"x64")
            archive.writestr("lib/armeabi-v7a/libflutter.so", b"flutter32")
        self.apkanalyzer = self.root / "apkanalyzer"
        self.apkanalyzer.write_text("fake tool")

    def _result(self, min_sdk):
        return subprocess.CompletedProcess(
            [str(self.apkanalyzer)], 0, stdout=f"{min_sdk}\n", stderr=""
        )

    def test_keeps_manifest_baseline_and_armv7_manual_runtime(self):
        with patch(
            "tools.check_android_runtime_library.subprocess.run",
            return_value=self._result(23),
        ):
            self.assertEqual(
                check_manual_workspace_baseline(self.apk, self.apkanalyzer), 23
            )

    def test_rejects_api35_minimum_or_missing_armv7_flutter(self):
        with patch(
            "tools.check_android_runtime_library.subprocess.run",
            return_value=self._result(35),
        ):
            with self.assertRaisesRegex(ValueError, "below the API-35"):
                check_manual_workspace_baseline(self.apk, self.apkanalyzer)

        with ZipFile(self.apk, "w") as archive:
            archive.writestr("lib/arm64-v8a/libkotoha_android_runtime.so", b"arm64")
            archive.writestr("lib/x86_64/libkotoha_android_runtime.so", b"x64")
        with patch(
            "tools.check_android_runtime_library.subprocess.run",
            return_value=self._result(23),
        ):
            with self.assertRaisesRegex(ValueError, "ARMv7 Flutter library"):
                check_manual_workspace_baseline(self.apk, self.apkanalyzer)


if __name__ == "__main__":
    unittest.main()
