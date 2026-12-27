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

    def _assert_check(self, category=None, component_role=None, *, signature_states=None):
        diagnostics = self.bundle.parent / "verification.json"
        diagnostics.unlink(missing_ok=True)
        argv = ["check", str(self.bundle), "--diagnostics", str(diagnostics)]
        with (
            patch.object(sys, "argv", argv),
            redirect_stderr(io.StringIO()) as stderr,
            redirect_stdout(io.StringIO()),
        ):
            self.assertEqual(main(), int(category is not None))
        expected = {"outcome": "success"}
        if category is not None:
            expected = {"category": category, "outcome": "failure"}
            if component_role is not None:
                expected["component_role"] = component_role
            expected.update(signature_states or {})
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

    def test_explicit_identity_free_adhoc_and_unsigned_nested_code_are_accepted(self):
        adhoc = self._codesign_result(
            0, "Signature=adhoc\nSignature size=1234\nTeamIdentifier=not set\n"
        )
        unsigned = self._codesign_result(1, "code object is not signed at all")
        with patch("subprocess.run", side_effect=[adhoc, unsigned]) as run:
            self._assert_check()
        self.assertEqual(run.call_count, 2)
        self.assertTrue(all("--display" in call.args[0] for call in run.call_args_list))
        self.assertFalse(any("--remove-signature" in call.args[0] for call in run.call_args_list))

    def test_ad_hoc_requires_both_absent_team_and_authority(self):
        invalid_states = (
            (
                "Signature=adhoc\nTeamIdentifier=PRIVATE-TEAM-ID\n",
                "team_not_explicitly_absent",
                {"team_identity": "present", "authority_metadata": "unreported"},
            ),
            (
                "Signature=adhoc\nTeamIdentifier=not set\nAuthority=Publisher\n",
                "authority_present",
                {"team_identity": "explicitly_absent", "authority_metadata": "present"},
            ),
        )
        for metadata, category, states in invalid_states:
            with self.subTest(states=states), patch(
                "subprocess.run", return_value=self._codesign_result(0, metadata)
            ):
                self._assert_check(
                    category,
                    "app_bundle",
                    signature_states={
                        "signature_field": "adhoc",
                        "signature_size": "unreported",
                        **states,
                    },
                )

    def test_adhoc_without_explicit_absent_team_is_rejected(self):
        adhoc_without_team_state = self._codesign_result(0, "Signature=adhoc\n")
        states = {
            "signature_field": "adhoc",
            "signature_size": "unreported",
            "team_identity": "unreported",
            "authority_metadata": "unreported",
        }
        with patch("subprocess.run", return_value=adhoc_without_team_state):
            self._assert_check(
                "team_not_explicitly_absent", "app_bundle", signature_states=states
            )

    def test_non_adhoc_signature_is_rejected_without_leaking_metadata(self):
        signed = self._codesign_result(
            0,
            "Identifier=org.example.App\nSignature=cms\nSignature size=1234\n"
            "TeamIdentifier=PRIVATE-TEAM-ID\nAuthority=Developer ID Application: Example\n",
        )
        states = {
            "signature_field": "other",
            "signature_size": "reported",
            "team_identity": "present",
            "authority_metadata": "present",
        }
        with patch("subprocess.run", return_value=signed):
            stderr = self._assert_check(
                "not_explicitly_adhoc", "app_bundle", signature_states=states
            )
        self.assertIn(
            "signature is not explicitly ad hoc (component_role=app_bundle)", stderr
        )
        self.assertNotIn("PRIVATE-TEAM-ID", stderr)
        self.assertNotIn("Developer ID Application", stderr)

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
        states = {
            "signature_field": "adhoc",
            "signature_size": "reported",
            "team_identity": "present",
            "authority_metadata": "present",
        }
        with patch("subprocess.run", side_effect=[unsigned, signed]):
            stderr = self._assert_check(
                "team_not_explicitly_absent", "framework", signature_states=states
            )
        self.assertIn(
            "team identity is not explicitly absent (component_role=framework)",
            stderr,
        )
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

    def test_ci_apple_packaging_uses_one_non_mutating_checker(self):
        workflow = (Path(__file__).resolve().parents[1] / ".github/workflows/ci.yml").read_text(
            encoding="utf-8"
        )
        self.assertNotIn("strip_adhoc_apple_signatures", workflow)
        self.assertNotIn("--allow-adhoc-signatures", workflow)
        for platform in ("iOS", "macOS"):
            step = workflow.split(f"- name: Package unsigned {platform} app", 1)[1].split(
                "- name:", 1
            )[0]
            self.assertIn("tools/check_unsigned_apple_bundle.py", step)
        macos_build = workflow.split("- name: Build unsigned macOS app", 1)[1].split(
            "- name:", 1
        )[0]
        self.assertIn("FLUTTER_XCODE_CODE_SIGNING_ALLOWED: 'YES'", macos_build)
        self.assertIn("FLUTTER_XCODE_CODE_SIGNING_REQUIRED: 'YES'", macos_build)
        self.assertIn("FLUTTER_XCODE_CODE_SIGN_IDENTITY: '-'", macos_build)

    def test_unexpected_errors_fail_closed_without_serializing_exception_text(self):
        for error, category in (
            (OSError("/private/codesign"), "io_error"),
            (UnicodeDecodeError("utf-8", b"\xff", 0, 1, "private output"), "unexpected_error"),
        ):
            with self.subTest(category=category), patch("subprocess.run", side_effect=error):
                self._assert_check(category)


if __name__ == "__main__":
    unittest.main()
