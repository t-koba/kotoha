"""Platform mapping and workflow contract tests for Flutter CI evidence."""
import re
import unittest

from tools.test_ci_summary import WORKFLOW, assert_summary_steps, run_platform_summary

STAGE_STEPS = {
    "checkout": "flutter-checkout",
    "flutter_setup": "flutter-setup",
    "dependencies": "flutter-dependencies",
    "format": "flutter-format",
    "analyze": "flutter-analyze",
    "profile_watchdog_test": "flutter-profile-watchdog-test",
    "linux_portal_summary_tests": "flutter-linux-portal-tests",
    "ci_summary_tests": "flutter-ci-summary-tests",
    "flutter_tests": "flutter-tests",
    "replace_all_budget": "flutter-replace-all-budget",
    "model_verification_config": "flutter-model-verification-config",
}


class FlutterCiSummaryTests(unittest.TestCase):
    def test_wrapper_captures_only_flutter_stages(self):
        summary = run_platform_summary("flutter", {
            "KOTOHA_FLUTTER_JOB_STATUS": "failure",
            "KOTOHA_FLUTTER_STAGE_FORMAT": "success",
            "KOTOHA_FLUTTER_STAGE_FLUTTER_TESTS": "failure",
            "KOTOHA_ANDROID_STAGE_BUILD": "success",
        })
        self.assertEqual(summary["job_status_at_capture"], "failure")
        self.assertEqual(summary["stages"], dict.fromkeys(STAGE_STEPS, "unknown") | {
            "format": "success", "flutter_tests": "failure",
        })

    def test_workflow_maps_every_stage_to_one_step_outcome(self):
        workflow = WORKFLOW.read_text(encoding="utf-8")
        job = workflow.split("\n  flutter-tests:\n", 1)[1].split("\n  android:\n", 1)[0]
        recorded, writer, uploader = re.split(
            r"^      - name: (?:Write|Retain) sanitized Flutter CI stage summary\n",
            job, flags=re.M,
        )
        self.assertCountEqual(
            re.findall(r"^        id: ([\w-]+)$", recorded, re.M), STAGE_STEPS.values()
        )
        assert_summary_steps(
            self, "flutter", STAGE_STEPS, writer, uploader,
            'python3 tools/flutter_ci_summary.py --output "$RUNNER_TEMP/flutter-ci-stage-summary.json"',
        )
