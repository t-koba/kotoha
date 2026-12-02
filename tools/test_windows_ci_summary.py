"""Offline schema and workflow contract tests for Windows CI evidence."""
import json
import re
import tempfile
import unittest
from pathlib import Path

from tools.windows_ci_summary import build_summary, write_summary

WORKFLOW = Path(__file__).resolve().parents[1] / ".github/workflows/ci.yml"
STAGE_STEPS = {
    "checkout": "Check out source",
    "flutter_setup": "Set up Flutter",
    "enable_desktop": "Enable Windows desktop target",
    "dependencies": "Resolve locked dependencies",
    "dpapi_test": "Test Windows DPAPI key preservation",
    "key_initializer_test": "Test protected-key initializer outcomes",
    "draft_aead_test": "Test Windows CNG draft AEAD",
    "draft_file_backend_test": "Test Windows encrypted-draft file backend",
    "text_export_test": "Test Windows text export permissions",
    "disk_read_decode_profile": "Profile desktop disk read and strict decode",
    "import_summary_test": "Test Windows import summary parser",
    "debug_build": "Build Windows debug app",
    "release_build": "Build Windows Release app",
    "import_capture": "Capture sanitized Release runner imports",
    "import_upload": "Retain sanitized Release runner import summary",
    "runtime_provider_capture": "Capture sanitized Release runtime providers before entrypoint",
    "runtime_provider_upload": "Retain sanitized Release runtime provider evidence",
}
METADATA_SOURCES = {
    "KOTOHA_GITHUB_RUN_ID": "github.run_id",
    "KOTOHA_GITHUB_RUN_ATTEMPT": "github.run_attempt",
    "KOTOHA_GITHUB_SHA": "github.sha",
    "KOTOHA_WINDOWS_JOB_STATUS": "job.status",
}
VALID_ENV = {
    "KOTOHA_GITHUB_RUN_ID": "123456",
    "KOTOHA_GITHUB_RUN_ATTEMPT": "2",
    "KOTOHA_GITHUB_SHA": "0123456789abcdef" * 4,
    "KOTOHA_WINDOWS_JOB_STATUS": "failure",
}


class WindowsCiSummaryTests(unittest.TestCase):
    def test_writes_only_fixed_fields_and_allowlisted_outcomes(self):
        env = VALID_ENV | {
            "KOTOHA_WINDOWS_STAGE_CHECKOUT": "success",
            "KOTOHA_WINDOWS_STAGE_DPAPI_TEST": "failure",
            "KOTOHA_WINDOWS_STAGE_TEXT_EXPORT_TEST": "",
            "KOTOHA_WINDOWS_STAGE_DISK_READ_DECODE_PROFILE": "skipped",
            "KOTOHA_WINDOWS_STAGE_RELEASE_BUILD": "cancelled",
            "KOTOHA_WINDOWS_STAGE_RUNTIME_PROVIDER_CAPTURE": "unknown",
            "KOTOHA_WINDOWS_STAGE_UNLISTED": "unlisted stage content",
            "UNRELATED_ENV": "unlisted environment content",
        }
        stages = dict.fromkeys(STAGE_STEPS, "unknown")
        stages.update(
            checkout="success",
            dpapi_test="failure",
            disk_read_decode_profile="skipped",
            release_build="cancelled",
        )
        with tempfile.TemporaryDirectory() as directory:
            output = Path(directory) / "summary.json"
            write_summary(output, env)
            self.assertEqual(json.loads(output.read_text(encoding="utf-8")), {
                "schema_version": 1,
                "run_id": 123456,
                "attempt": 2,
                "sha": VALID_ENV["KOTOHA_GITHUB_SHA"],
                "job_status_at_capture": "failure",
                "stages": stages,
            })

    def test_accepts_40_digit_sha(self):
        sha = "0123456789abcdef" * 2 + "01234567"
        self.assertEqual(build_summary(VALID_ENV | {"KOTOHA_GITHUB_SHA": sha})["sha"], sha)

    def test_rejects_missing_or_malformed_metadata(self):
        for key in METADATA_SOURCES:
            with self.subTest(missing=key), self.assertRaises(ValueError):
                build_summary({k: v for k, v in VALID_ENV.items() if k != key})
        for key in ("KOTOHA_GITHUB_RUN_ID", "KOTOHA_GITHUB_RUN_ATTEMPT"):
            for value in ("0", "-1", "+1", "01", "1\n", "１", "1" * 21):
                with self.subTest(key=key, value=value), self.assertRaises(ValueError):
                    build_summary(VALID_ENV | {key: value})
        for sha in ("a" * 39, "a" * 41, "A" * 40, "g" * 64, "a" * 40 + "\n"):
            with self.subTest(sha=sha), self.assertRaises(ValueError):
                build_summary(VALID_ENV | {"KOTOHA_GITHUB_SHA": sha})

    def test_rejects_non_enum_statuses(self):
        for key in ("KOTOHA_WINDOWS_JOB_STATUS", "KOTOHA_WINDOWS_STAGE_CHECKOUT"):
            for value in ("neutral", "Success", "success ", "failure: raw output"):
                with self.subTest(key=key, value=value), self.assertRaises(ValueError):
                    build_summary(VALID_ENV | {key: value})

    def test_workflow_maps_each_stage_to_a_unique_step_outcome(self):
        workflow = WORKFLOW.read_text(encoding="utf-8")
        after_windows_header = workflow.split("\n  windows:\n", 1)[1]
        job = re.split(r"\n  [\w-]+:\n", after_windows_header, maxsplit=1)[0]
        *recorded, writer, uploader = re.split(r"^      - name: ", job, flags=re.M)[1:]
        self.assertCountEqual([step.splitlines()[0] for step in recorded], STAGE_STEPS.values())
        step_ids = {}
        for step in recorded:
            ids = re.findall(r"^        id: ([\w-]+)$", step, re.M)
            self.assertEqual(len(ids), 1, step.splitlines()[0])
            step_ids[step.splitlines()[0]] = ids[0]
        self.assertEqual(len(set(step_ids.values())), len(STAGE_STEPS))
        sources = METADATA_SOURCES | {
            f"KOTOHA_WINDOWS_STAGE_{stage.upper()}": f"steps.{step_ids[name]}.outcome"
            for stage, name in STAGE_STEPS.items()
        }
        env = re.search(r"^        env:\n((?:^ {10}.+\n)+)", writer, re.M)
        self.assertIsNotNone(env)
        self.assertCountEqual(
            env[1].splitlines(),
            [f"          {key}: ${{{{ {source} }}}}" for key, source in sources.items()],
        )
        checkout = step_ids[STAGE_STEPS["checkout"]]
        guard = f"${{{{ always() && steps.{checkout}.outcome == 'success' }}}}"
        for step in (writer, uploader):
            self.assertEqual(re.findall(r"^        if: (.+)$", step, re.M), [guard])
        self.assertIn(
            'run: python tools/windows_ci_summary.py --output '
            '"$env:RUNNER_TEMP/windows-ci-stage-summary.json"',
            writer,
        )
        self.assertIn("uses: actions/upload-artifact@", uploader)
        self.assertIn("name: windows-ci-stage-summary-${{ github.run_attempt }}", uploader)
        self.assertIn("path: ${{ runner.temp }}/windows-ci-stage-summary.json", uploader)
        self.assertIn("if-no-files-found: error", uploader)
        self.assertIn("retention-days: 7", uploader)


if __name__ == "__main__":
    unittest.main()
