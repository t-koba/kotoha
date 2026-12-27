from contextlib import redirect_stderr, redirect_stdout
import io
import json
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import patch

from tools.strip_adhoc_apple_signatures import main


class StripAdHocAppleSignaturesTest(unittest.TestCase):
    def setUp(self):
        temporary = self.enterContext(tempfile.TemporaryDirectory())
        self.bundle = Path(temporary) / "Runner.app"
        self.framework = self.bundle / "Frameworks" / "App.framework"
        self.framework.mkdir(parents=True)
        self.unsigned = self._result(1, "code object is not signed at all")
        self.adhoc = self._result(0, "Signature=adhoc\nTeamIdentifier=not set\n")

    def test_module_entry_point_is_runnable(self):
        result = subprocess.run(
            [sys.executable, "-m", "tools.strip_adhoc_apple_signatures", "--help"],
            check=False,
            capture_output=True,
            text=True,
        )
        self.assertEqual(result.returncode, 0, result.stderr)

    def test_macos_ci_artifact_build_does_not_sign_or_strip(self):
        workflow = (Path(__file__).resolve().parents[1] / ".github/workflows/ci.yml").read_text(
            encoding="utf-8"
        )
        build_start = workflow.index("      - name: Build unsigned macOS app\n")
        build_end = workflow.index("\n      - name:", build_start + 1)
        build_step = workflow[build_start:build_end]
        self.assertIn("FLUTTER_XCODE_CODE_SIGNING_ALLOWED: 'NO'", build_step)
        self.assertIn("FLUTTER_XCODE_CODE_SIGNING_REQUIRED: 'NO'", build_step)

        package_start = workflow.index("      - name: Package unsigned macOS app")
        package_end = workflow.index("\n      - name:", package_start + 1)
        package_step = workflow[package_start:package_end]
        self.assertNotIn("tools.strip_adhoc_apple_signatures", package_step)
        self.assertIn("tools/check_unsigned_apple_bundle.py", package_step)
        self.assertIn("--allow-adhoc-signatures", package_step)

    @staticmethod
    def _result(returncode: int, stdout: str) -> subprocess.CompletedProcess:
        return subprocess.CompletedProcess(args=["codesign"], returncode=returncode, stdout=stdout)

    def _assert_cleanup(self, *, category=None, removed=0, signature_states=None, component_role=None):
        diagnostics = self.bundle.parent / "cleanup.json"
        diagnostics.unlink(missing_ok=True)
        with (
            patch.object(sys, "argv", ["strip", str(self.bundle), "--diagnostics", str(diagnostics)]),
            redirect_stderr(io.StringIO()) as stderr,
            redirect_stdout(io.StringIO()),
        ):
            self.assertEqual(main(), int(category is not None))
        expected = {"outcome": "success", "removed": removed}
        if category is not None:
            # Match the entire report so paths, identities, and raw codesign text cannot leak.
            expected = {"category": category, "outcome": "failure", **(signature_states or {})}
            if component_role is not None:
                expected["component_role"] = component_role
        self.assertEqual(diagnostics.read_text(encoding="utf-8"), json.dumps(expected, sort_keys=True) + "\n")
        return stderr.getvalue()

    def test_unsigned_bundle_is_unchanged_and_verified(self):
        with patch("subprocess.run", return_value=self.unsigned) as run:
            self._assert_cleanup(removed=0)
        self.assertEqual(run.call_count, 4)
        self.assertTrue(all("--display" in call.args[0] for call in run.call_args_list))

    def test_removes_only_confirmed_adhoc_signature_then_rechecks(self):
        responses = [
            self.unsigned, self.adhoc, self._result(0, ""), self.unsigned,
            self.unsigned, self.unsigned,
        ]
        with patch("subprocess.run", side_effect=responses) as run:
            self._assert_cleanup(removed=1)
        self.assertEqual(
            [(call.args[0][1], Path(call.args[0][-1])) for call in run.call_args_list],
            [
                ("--display", self.bundle), ("--display", self.framework),
                ("--remove-signature", self.framework), ("--display", self.framework),
                ("--display", self.bundle), ("--display", self.framework),
            ],
        )

    def test_disallowed_or_ambiguous_signatures_are_not_removed(self):
        fields = ("signature_field", "signature_size", "team_identity", "authority_metadata")
        for metadata, category, reason, states in (
            (
                "Signature=adhoc\nSignature=cms\nSignature size=123\nTeamIdentifier=PRIVATE-TEAM-ID\n"
                "Authority=Developer ID Application: Example\n",
                "not_explicitly_adhoc", "signature is not explicitly ad hoc",
                ("other", "reported", "present", "present"),
            ),
            (
                "Signature size=123\nTeamIdentifier=not set\n",
                "not_explicitly_adhoc", "signature is not explicitly ad hoc",
                ("unreported", "reported", "explicitly_absent", "unreported"),
            ),
            (
                "Signature=adhoc\nTeamIdentifier=PRIVATE-TEAM-ID\n",
                "team_not_explicitly_absent", "team identity is not explicitly absent",
                ("adhoc", "unreported", "present", "unreported"),
            ),
            (
                "Signature=adhoc\n",
                "team_not_explicitly_absent", "team identity is not explicitly absent",
                ("adhoc", "unreported", "unreported", "unreported"),
            ),
            (
                "Signature=adhoc\nTeamIdentifier=not set\nAuthority=Developer ID Application: Example\n",
                "authority_present", "authority metadata is present",
                ("adhoc", "unreported", "explicitly_absent", "present"),
            ),
        ):
            signed = self._result(0, "Executable=/private/Runner\nIdentifier=org.example.App\n" + metadata)
            with self.subTest(metadata=metadata), patch("subprocess.run", return_value=signed) as run:
                expected_states = dict(zip(fields, states, strict=True))
                stderr = self._assert_cleanup(
                    category=category, signature_states=expected_states, component_role="app_bundle"
                )
                run.assert_called_once()
                self.assertIn("--display", run.call_args.args[0])
                self.assertIn(reason, stderr)
                self.assertIn("component_role=app_bundle", stderr)
                for field, state in expected_states.items():
                    self.assertIn(f"{field}={state}", stderr)
                self.assertNotIn("Runner.app", stderr)
                self.assertNotIn("PRIVATE-TEAM-ID", stderr)
                self.assertNotIn("Developer ID Application", stderr)

    def test_later_rejection_prevents_all_signature_removal(self):
        framework_signed = self._result(
            0, "Signature=cms\nTeamIdentifier=PRIVATE-TEAM-ID\n"
        )

        def codesign(args, **kwargs):
            if "--display" in args:
                code = Path(args[-1])
                if code == self.bundle:
                    return self.adhoc
                if code == self.framework:
                    return framework_signed
            if "--remove-signature" in args:
                self.fail("must preflight every code object before removal")
            raise AssertionError("unexpected codesign invocation")

        with patch("subprocess.run", side_effect=codesign) as run:
            stderr = self._assert_cleanup(
                category="not_explicitly_adhoc",
                signature_states={
                    "signature_field": "other",
                    "signature_size": "unreported",
                    "team_identity": "present",
                    "authority_metadata": "unreported",
                },
                component_role="framework",
            )
        self.assertIn("component_role=framework", stderr)
        self.assertEqual(run.call_count, 2)

    def test_nested_rejection_reports_only_fixed_component_role(self):
        signed = self._result(0, "Signature=cms\nTeamIdentifier=PRIVATE-TEAM-ID\n")
        expected_states = {
            "signature_field": "other",
            "signature_size": "unreported",
            "team_identity": "present",
            "authority_metadata": "unreported",
        }
        with patch("subprocess.run", side_effect=[self.unsigned, signed]):
            stderr = self._assert_cleanup(
                category="not_explicitly_adhoc",
                signature_states=expected_states,
                component_role="framework",
            )
        self.assertIn("component_role=framework", stderr)
        self.assertNotIn("App.framework", stderr)
        self.assertNotIn("PRIVATE-TEAM-ID", stderr)

    def test_codesign_failures_and_post_removal_signatures_fail_closed(self):
        unknown = self._result(1, "codesign: resource unavailable: /private/Runner")
        removed = self._result(0, "")
        for responses, category, role in (
            ([unknown], "inspection_failed", "app_bundle"),
            ([self.adhoc, self.unsigned, unknown], "removal_failed", "app_bundle"),
            ([self.adhoc, self.unsigned, removed, self.adhoc], "signature_remains", "app_bundle"),
            ([self.adhoc, self.unsigned, removed, self.unsigned, self.adhoc], "unexpected_signature", "app_bundle"),
        ):
            states = None
            if category == "unexpected_signature":
                states = {
                    "signature_field": "adhoc",
                    "signature_size": "unreported",
                    "team_identity": "explicitly_absent",
                    "authority_metadata": "unreported",
                }
            with self.subTest(category=category), patch("subprocess.run", side_effect=responses) as run:
                self._assert_cleanup(
                    category=category, component_role=role, signature_states=states
                )
                self.assertEqual(run.call_count, len(responses))

    def test_reported_removal_count_is_bounded(self):
        with patch("tools.strip_adhoc_apple_signatures.strip_adhoc_signatures", return_value=2**40):
            self._assert_cleanup(removed=2**31 - 1)


if __name__ == "__main__":
    unittest.main()
