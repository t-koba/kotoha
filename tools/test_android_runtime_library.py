"""Synthetic APK membership tests for the Android local translation runtime."""
import contextlib
import io
import tempfile
import unittest
from pathlib import Path
from zipfile import ZipFile

from tools.check_android_runtime_library import main, runtime_library_abis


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


if __name__ == "__main__":
    unittest.main()
