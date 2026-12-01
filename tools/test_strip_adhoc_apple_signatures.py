import subprocess
import sys
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

from tools.strip_adhoc_apple_signatures import strip_adhoc_signatures


class StripAdHocAppleSignaturesTest(unittest.TestCase):
    def test_module_entry_point_is_runnable(self):
        result = subprocess.run(
            [sys.executable, "-m", "tools.strip_adhoc_apple_signatures", "--help"],
            check=False,
            capture_output=True,
            text=True,
        )
        self.assertEqual(result.returncode, 0, result.stderr)

    def _make_bundle(self, root: Path) -> tuple[Path, Path]:
        bundle = root / "Runner.app"
        framework = bundle / "Frameworks" / "App.framework"
        framework.mkdir(parents=True)
        return bundle, framework

    @staticmethod
    def _result(returncode: int, stdout: str) -> subprocess.CompletedProcess:
        return subprocess.CompletedProcess(args=["codesign"], returncode=returncode, stdout=stdout)

    def test_unsigned_bundle_is_unchanged_and_verified(self):
        with tempfile.TemporaryDirectory() as temporary:
            bundle, _ = self._make_bundle(Path(temporary))
            unsigned = self._result(1, "code object is not signed at all")
            with patch("tools.check_unsigned_apple_bundle.subprocess.run", return_value=unsigned) as run:
                self.assertEqual(strip_adhoc_signatures(bundle), 0)
            self.assertGreater(run.call_count, 0)
            self.assertTrue(
                all("--remove-signature" not in call.args[0] for call in run.call_args_list)
            )

    def test_removes_only_confirmed_adhoc_signature_then_rechecks(self):
        with tempfile.TemporaryDirectory() as temporary:
            bundle, framework = self._make_bundle(Path(temporary))
            signed_paths = {framework}
            removed_paths: list[Path] = []
            adhoc = self._result(
                0,
                "Identifier=org.example.App\nFormat=bundle with Mach-O\n"
                "Signature=adhoc\nTeamIdentifier=not set\n",
            )
            unsigned = self._result(1, "code object is not signed at all")

            def codesign(command, **_kwargs):
                if "--remove-signature" in command:
                    path = Path(command[-1])
                    removed_paths.append(path)
                    signed_paths.remove(path)
                    return self._result(0, "")
                return adhoc if Path(command[-1]) in signed_paths else unsigned

            with patch("tools.check_unsigned_apple_bundle.subprocess.run", side_effect=codesign):
                self.assertEqual(strip_adhoc_signatures(bundle), 1)
            self.assertEqual(removed_paths, [framework])

    def test_refuses_identified_signature_without_removing_it(self):
        with tempfile.TemporaryDirectory() as temporary:
            bundle, _ = self._make_bundle(Path(temporary))
            identified = {"Signature": ("adhoc",), "TeamIdentifier": ("TEAMID",)}
            with (
                patch("tools.strip_adhoc_apple_signatures.code_objects", return_value=[bundle]),
                patch(
                    "tools.strip_adhoc_apple_signatures.inspect_signature",
                    return_value=identified,
                ),
                patch("tools.strip_adhoc_apple_signatures.subprocess.run") as remove,
            ):
                with self.assertRaisesRegex(
                    ValueError, "team identity is not explicitly absent"
                ):
                    strip_adhoc_signatures(bundle)
            remove.assert_not_called()

    def test_refuses_signature_not_explicitly_adhoc_without_identity_leak(self):
        with tempfile.TemporaryDirectory() as temporary:
            bundle, _ = self._make_bundle(Path(temporary))
            identified = {
                "Signature": ("cms",),
                "Signature size": ("123",),
                "TeamIdentifier": ("PRIVATE-TEAM-ID",),
                "Authority": ("Developer ID Application: Example",),
            }
            with (
                patch("tools.strip_adhoc_apple_signatures.code_objects", return_value=[bundle]),
                patch(
                    "tools.strip_adhoc_apple_signatures.inspect_signature",
                    return_value=identified,
                ),
                patch("tools.strip_adhoc_apple_signatures.subprocess.run") as remove,
            ):
                with self.assertRaisesRegex(
                    ValueError, "signature is not explicitly ad hoc"
                ) as error:
                    strip_adhoc_signatures(bundle)
            message = str(error.exception)
            self.assertNotIn("PRIVATE-TEAM-ID", message)
            self.assertNotIn("Developer ID Application", message)
            self.assertIn("signature_field=other", message)
            self.assertIn("signature_size=reported", message)
            self.assertIn("team_identity=present", message)
            self.assertIn("authority_metadata=present", message)
            remove.assert_not_called()

    def test_reports_unreported_signature_fields_without_values(self):
        with tempfile.TemporaryDirectory() as temporary:
            bundle, _ = self._make_bundle(Path(temporary))
            ambiguous = {
                "Signature size": ("123",),
                "TeamIdentifier": ("not set",),
            }
            with (
                patch("tools.strip_adhoc_apple_signatures.code_objects", return_value=[bundle]),
                patch(
                    "tools.strip_adhoc_apple_signatures.inspect_signature",
                    return_value=ambiguous,
                ),
                patch("tools.strip_adhoc_apple_signatures.subprocess.run") as remove,
            ):
                with self.assertRaisesRegex(
                    ValueError, "signature is not explicitly ad hoc"
                ) as error:
                    strip_adhoc_signatures(bundle)
            message = str(error.exception)
            self.assertIn("signature_field=unreported", message)
            self.assertIn("signature_size=reported", message)
            self.assertIn("team_identity=explicitly_absent", message)
            self.assertIn("authority_metadata=unreported", message)
            remove.assert_not_called()

    def test_refuses_unknown_codesign_state(self):
        with tempfile.TemporaryDirectory() as temporary:
            bundle, _ = self._make_bundle(Path(temporary))
            unknown = self._result(1, "codesign: resource unavailable")
            with patch(
                "tools.check_unsigned_apple_bundle.subprocess.run", return_value=unknown
            ):
                with self.assertRaisesRegex(ValueError, "could not establish signature state"):
                    strip_adhoc_signatures(bundle)

    def test_refuses_authority_metadata_even_without_team_identifier(self):
        with tempfile.TemporaryDirectory() as temporary:
            bundle, _ = self._make_bundle(Path(temporary))
            identified = {
                "Signature": ("adhoc",),
                "TeamIdentifier": ("not set",),
                "Authority": ("Developer ID Application: Example",),
            }
            with (
                patch("tools.strip_adhoc_apple_signatures.code_objects", return_value=[bundle]),
                patch("tools.strip_adhoc_apple_signatures.inspect_signature", return_value=identified),
                patch("tools.strip_adhoc_apple_signatures.subprocess.run") as remove,
            ):
                with self.assertRaisesRegex(
                    ValueError, "authority metadata is present"
                ):
                    strip_adhoc_signatures(bundle)
            remove.assert_not_called()

    def test_requires_explicit_identity_absence_before_removal(self):
        with tempfile.TemporaryDirectory() as temporary:
            bundle, _ = self._make_bundle(Path(temporary))
            ambiguous = {"Signature": ("adhoc",)}
            with (
                patch("tools.strip_adhoc_apple_signatures.code_objects", return_value=[bundle]),
                patch(
                    "tools.strip_adhoc_apple_signatures.inspect_signature",
                    return_value=ambiguous,
                ),
                patch("tools.strip_adhoc_apple_signatures.subprocess.run") as remove,
            ):
                with self.assertRaisesRegex(
                    ValueError, "team identity is not explicitly absent"
                ):
                    strip_adhoc_signatures(bundle)
            remove.assert_not_called()


if __name__ == "__main__":
    unittest.main()
