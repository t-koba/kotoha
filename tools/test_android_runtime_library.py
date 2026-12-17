"""Synthetic APK membership tests for the Android evidence runtime library."""
import contextlib
import io
import tempfile
import unittest
from pathlib import Path
from zipfile import ZipFile

from tools.check_android_runtime_library import main, runtime_library_abis


class RuntimeLibraryTests(unittest.TestCase):
    def test_require_and_forbid_modes(self):
        library = "libkotoha_android_runtime.so"
        cases = (
            (
                "evidence-target",
                [f"lib/arm64-v8a/{library}", f"lib/x86_64/{library}"],
                {"arm64-v8a", "x86_64"},
                0,
                1,
            ),
            ("default", ["lib/arm64-v8a/libapp.so"], set(), 1, 0),
            ("partial", [f"lib/x86_64/{library}"], {"x86_64"}, 1, 1),
            (
                "unexpected-abi",
                [f"lib/arm64-v8a/{library}", f"lib/x86_64/{library}",
                 f"lib/armeabi-v7a/{library}"],
                {"arm64-v8a", "x86_64", "armeabi-v7a"},
                1,
                1,
            ),
        )
        with tempfile.TemporaryDirectory() as tmpdir:
            for name, entries, expected_abis, require_status, forbid_status in cases:
                with self.subTest(name=name):
                    apk = Path(tmpdir) / f"{name}.apk"
                    with ZipFile(apk, "w") as archive:
                        for entry in entries:
                            archive.writestr(entry, b"payload")
                    self.assertEqual(runtime_library_abis(apk), expected_abis)
                    stderr = io.StringIO()
                    with contextlib.redirect_stderr(stderr):
                        self.assertEqual(main([str(apk), "--require"]), require_status)
                        self.assertEqual(main([str(apk), "--forbid"]), forbid_status)

    def test_rejects_missing_or_malformed_apk(self):
        with tempfile.TemporaryDirectory() as tmpdir:
            root = Path(tmpdir)
            malformed = root / "malformed.apk"
            malformed.write_bytes(b"not-a-zip")
            stderr = io.StringIO()
            with contextlib.redirect_stderr(stderr):
                self.assertEqual(main([str(root / "missing.apk"), "--forbid"]), 1)
                self.assertEqual(main([str(malformed), "--forbid"]), 1)
            self.assertIn("FAIL missing.apk", stderr.getvalue())
            self.assertIn("FAIL malformed.apk", stderr.getvalue())


if __name__ == "__main__":
    unittest.main()
