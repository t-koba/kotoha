from contextlib import redirect_stderr, redirect_stdout
import io
import json
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import patch

from tools.check_unsigned_apple_bundle import main


class UnsignedAppleBundleTest(unittest.TestCase):
    def setUp(self):
        temporary = self.enterContext(tempfile.TemporaryDirectory())
        self.bundle = Path(temporary) / "Runner.app"
        self.framework = self.bundle / "Frameworks" / "App.framework"
        self.framework.mkdir(parents=True)

    @staticmethod
    def _codesign_result(returncode: int, stdout: str) -> subprocess.CompletedProcess:
        return subprocess.CompletedProcess(args=["codesign"], returncode=returncode, stdout=stdout)

    def _assert_check(self, category=None, component_role=None):
        diagnostics = self.bundle.parent / "verification.json"
        diagnostics.unlink(missing_ok=True)
        with (
            patch.object(sys, "argv", ["check", str(self.bundle), "--diagnostics", str(diagnostics)]),
            redirect_stderr(io.StringIO()) as stderr,
            redirect_stdout(io.StringIO()),
        ):
            self.assertEqual(main(), int(category is not None))
        expected = {"outcome": "success"}
        if category is not None:
            expected = {"category": category, "outcome": "failure"}
            if component_role is not None:
                expected["component_role"] = component_role
        self.assertEqual(diagnostics.read_text(encoding="utf-8"), json.dumps(expected, sort_keys=True) + "\n")
        return stderr.getvalue()

    def test_unsigned_bundle_and_nested_framework_are_accepted(self):
        unsigned = self._codesign_result(1, "code object is not signed at all")
        with patch("subprocess.run", side_effect=[unsigned, unsigned]) as run:
            self._assert_check()
        self.assertEqual(
            [call.args[0][-1] for call in run.call_args_list],
            [str(self.bundle), str(self.framework)],
        )

    def test_nested_signature_is_rejected_and_diagnostic_contains_no_metadata(self):
        unsigned = self._codesign_result(1, "code object is not signed at all")
        signed = self._codesign_result(
            0,
            "Executable=/private/runner/build/App.framework/App\n"
            "Identifier=org.example.App\n"
            "Format=bundle with Mach-O\n"
            "Signature=adhoc\n"
            "Signature size=1234\n"
            "TeamIdentifier=PRIVATE-TEAM-ID\n"
            "Authority=Developer ID Application: Example\n",
        )
        with patch("subprocess.run", side_effect=[unsigned, signed]):
            stderr = self._assert_check("unexpected_signature", "framework")
        self.assertIn("unexpected code signature found (component_role=framework)", stderr)
        self.assertNotIn("Runner.app", stderr)
        self.assertNotIn("App.framework", stderr)
        self.assertNotIn("Identifier=", stderr)
        self.assertNotIn("Signature=", stderr)
        self.assertNotIn("PRIVATE-TEAM-ID", stderr)
        self.assertNotIn("Developer ID Application", stderr)
        self.assertNotIn("/private/runner", stderr)

    def test_unrecognized_codesign_failure_fails_closed(self):
        unknown = self._codesign_result(1, "codesign: resource could not be found: /private/app")
        with patch("subprocess.run", return_value=unknown):
            stderr = self._assert_check("inspection_failed", "app_bundle")
        self.assertIn("could not establish signature state (component_role=app_bundle)", stderr)
        self.assertNotIn("Runner.app", stderr)
        self.assertNotIn("/private/app", stderr)

    def test_invalid_bundle_fails_before_codesign(self):
        self.bundle = self.bundle.with_suffix(".invalid")
        with patch("subprocess.run") as run:
            self._assert_check("invalid_bundle")
        run.assert_not_called()

    def test_unexpected_errors_fail_closed_without_serializing_exception_text(self):
        for error, category in (
            (OSError("/private/codesign"), "io_error"),
            (UnicodeDecodeError("utf-8", b"\xff", 0, 1, "private output"), "unexpected_error"),
        ):
            with self.subTest(category=category), patch("subprocess.run", side_effect=error):
                self._assert_check(category)


if __name__ == "__main__":
    unittest.main()
