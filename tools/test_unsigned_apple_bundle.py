import subprocess
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

from tools.check_unsigned_apple_bundle import check_unsigned


class UnsignedAppleBundleTest(unittest.TestCase):
    def _make_bundle(self, root: Path) -> Path:
        bundle = root / "Runner.app"
        (bundle / "Frameworks" / "App.framework").mkdir(parents=True)
        return bundle

    def _codesign_result(self, returncode: int, stdout: str) -> subprocess.CompletedProcess:
        return subprocess.CompletedProcess(args=["codesign"], returncode=returncode, stdout=stdout)

    def test_unsigned_bundle_and_nested_framework_are_accepted(self):
        with tempfile.TemporaryDirectory() as temporary:
            bundle = self._make_bundle(Path(temporary))
            unsigned = self._codesign_result(1, "code object is not signed at all")
            with patch(
                "tools.check_unsigned_apple_bundle.subprocess.run", side_effect=[unsigned, unsigned]
            ):
                check_unsigned(bundle)

    def test_nested_signature_is_rejected_with_safe_metadata(self):
        with tempfile.TemporaryDirectory() as temporary:
            bundle = self._make_bundle(Path(temporary))
            unsigned = self._codesign_result(1, "code object is not signed at all")
            signed = self._codesign_result(
                0,
                "Executable=/private/runner/build/App.framework/App\n"
                "Identifier=org.example.App\n"
                "Format=bundle with Mach-O\n"
                "Signature=adhoc\n"
                "Signature size=1234\n"
                "TeamIdentifier=not set\n",
            )
            with patch(
                "tools.check_unsigned_apple_bundle.subprocess.run", side_effect=[unsigned, signed]
            ):
                with self.assertRaisesRegex(
                    ValueError, "unexpected code signature found: Runner.app/Frameworks/App.framework"
                ) as error:
                    check_unsigned(bundle)

            self.assertIn("Identifier=org.example.App", str(error.exception))
            self.assertIn("Signature=adhoc", str(error.exception))
            self.assertNotIn("/private/runner", str(error.exception))

    def test_unrecognized_codesign_failure_fails_closed(self):
        with tempfile.TemporaryDirectory() as temporary:
            bundle = self._make_bundle(Path(temporary))
            unknown = self._codesign_result(1, "codesign: resource could not be found")
            with patch("tools.check_unsigned_apple_bundle.subprocess.run", return_value=unknown):
                with self.assertRaisesRegex(
                    ValueError, "could not establish signature state: Runner.app"
                ):
                    check_unsigned(bundle)


if __name__ == "__main__":
    unittest.main()
