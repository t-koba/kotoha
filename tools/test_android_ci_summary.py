"""Offline contract tests for the sanitized Android CI summary."""
import json
import re
import tempfile
import unittest
from pathlib import Path

from tools.android_ci_summary import STAGE_ENV, build_summary, write_summary

SUMMARY_FIELDS = {
    "schema_version",
    "run_id",
    "attempt",
    "sha",
    "job_status_at_capture",
    "stages",
}
ALLOWED_STATUSES = {"success", "failure", "cancelled", "skipped", "unknown"}


class AndroidCiSummaryTests(unittest.TestCase):
    def valid_env(self):
        env = {
            "KOTOHA_GITHUB_RUN_ID": "123456",
            "KOTOHA_GITHUB_RUN_ATTEMPT": "2",
            "KOTOHA_GITHUB_SHA": "a" * 40,
            "KOTOHA_ANDROID_JOB_STATUS": "failure",
        }
        env.update({name: "success" for name in STAGE_ENV.values()})
        return env

    def test_summary_has_only_the_fixed_schema_and_allowlisted_values(self):
        env = self.valid_env()
        env["KOTOHA_ANDROID_STAGE_BUILD"] = "failure"
        summary = build_summary(env)
        self.assertEqual(set(summary), SUMMARY_FIELDS)
        self.assertEqual(summary["schema_version"], 1)
        self.assertEqual(summary["run_id"], 123456)
        self.assertEqual(summary["attempt"], 2)
        self.assertEqual(summary["sha"], "a" * 40)
        self.assertEqual(summary["job_status_at_capture"], "failure")
        stages = summary["stages"]
        self.assertEqual(set(stages), set(STAGE_ENV))
        self.assertEqual(stages["build"], "failure")
        self.assertTrue(all(value in ALLOWED_STATUSES for value in stages.values()))

    def test_missing_stage_outcome_is_unknown(self):
        env = self.valid_env()
        del env["KOTOHA_ANDROID_STAGE_EMULATOR_BOOT"]
        self.assertEqual(build_summary(env)["stages"]["emulator_boot"], "unknown")

    def test_rejects_non_allowlisted_status_and_malformed_metadata(self):
        env = self.valid_env()
        env["KOTOHA_ANDROID_STAGE_BUILD"] = "failure: raw output"
        with self.assertRaises(ValueError):
            build_summary(env)
        env = self.valid_env()
        env["KOTOHA_GITHUB_RUN_ID"] = "0"
        with self.assertRaises(ValueError):
            build_summary(env)
        env = self.valid_env()
        env["KOTOHA_GITHUB_SHA"] = "not-a-commit"
        with self.assertRaises(ValueError):
            build_summary(env)

    def test_writes_only_the_sanitized_json(self):
        with tempfile.TemporaryDirectory() as directory:
            output = Path(directory) / "summary.json"
            write_summary(output, self.valid_env())
            data = json.loads(output.read_text(encoding="utf-8"))
            self.assertEqual(set(data), SUMMARY_FIELDS)
            self.assertNotIn("log", output.read_text(encoding="utf-8").lower())

    def test_ignores_unallowlisted_environment_values(self):
        env = self.valid_env()
        env["KOTOHA_GITHUB_TOKEN"] = "synthetic-secret"
        encoded = json.dumps(build_summary(env))
        self.assertNotIn("KOTOHA_GITHUB_TOKEN", encoded)
        self.assertNotIn("synthetic-secret", encoded)

    def test_workflow_maps_every_stage_to_one_step_outcome(self):
        workflow = Path(".github/workflows/ci.yml").read_text(encoding="utf-8")
        android_job = workflow.split("  android:\n", 1)[1].split("\n  ios:\n", 1)[0]
        self.assertIn("name: android-ci-stage-summary-${{ github.run_attempt }}", android_job)
        self.assertIn("retention-days: 7", android_job)
        self.assertIn(
            "uses: actions/upload-artifact@ea165f8d65b6e75b540449e92b4886f43607fa02",
            android_job,
        )
        step_ids = []
        for env_name in STAGE_ENV.values():
            pattern = re.compile(
                rf"^\s*{re.escape(env_name)}: \${{{{\s*steps\.([a-z0-9-]+)\.outcome\s*\}}}}$",
                re.MULTILINE,
            )
            match = pattern.search(workflow)
            self.assertIsNotNone(match, env_name)
            step_ids.append(match.group(1))
        self.assertEqual(len(step_ids), len(set(step_ids)))


if __name__ == "__main__":
    unittest.main()
