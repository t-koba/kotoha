"""Platform mapping and workflow contract tests for Android CI evidence."""
import re
import unittest

from tools.test_ci_summary import WORKFLOW, assert_summary_steps, run_platform_summary

STAGE_STEPS = {
    "checkout": "android-checkout",
    "flutter_setup": "android-flutter-setup",
    "java_setup": "android-java-setup",
    "gradle_dependency_cache_restore": "gradle-deps-cache",
    "gradle_wrapper_cache_restore": "gradle-wrapper-cache",
    "dependencies": "resolve-dependencies",
    "build": "android-build",
    "gradle_dependency_cache_save": "save-gradle-deps-cache",
    "gradle_dependency_cache_partial_save": "save-gradle-deps-cache-partial",
    "gradle_wrapper_cache_save": "save-gradle-wrapper-cache",
    "gradle_wrapper_cache_partial_save": "save-gradle-wrapper-cache-partial",
    "emulator_boot": "android-emulator",
    "existing_instrumentation": "android-existing-instrumentation",
    "protected_key_instrumentation": "android-protected-key-test",
    "emulator_stop_step": "android-emulator-stop",
}


class AndroidCiSummaryTests(unittest.TestCase):
    def test_wrapper_captures_only_android_stages(self):
        summary = run_platform_summary("android", {
            "KOTOHA_ANDROID_JOB_STATUS": "failure",
            "KOTOHA_ANDROID_STAGE_BUILD": "failure",
            "KOTOHA_ANDROID_STAGE_PROTECTED_KEY_INSTRUMENTATION": "success",
            "KOTOHA_WINDOWS_STAGE_CHECKOUT": "success",
        })
        self.assertEqual(summary["job_status_at_capture"], "failure")
        self.assertEqual(summary["stages"], dict.fromkeys(STAGE_STEPS, "unknown") | {
            "build": "failure", "protected_key_instrumentation": "success",
        })

    def test_workflow_maps_every_stage_to_one_step_outcome(self):
        workflow = WORKFLOW.read_text(encoding="utf-8")
        job = workflow.split("\n  android:\n", 1)[1].split("\n  ios:\n", 1)[0]
        recorded, writer, uploader = re.split(
            r"^      - name: (?:Write|Retain) sanitized Android CI stage summary\n",
            job, flags=re.M,
        )
        self.assertCountEqual(re.findall(r"^        id: ([\w-]+)$", recorded, re.M), STAGE_STEPS.values())
        assert_summary_steps(
            self, "android", STAGE_STEPS, writer, uploader,
            'python3 tools/android_ci_summary.py --output "$RUNNER_TEMP/android-ci-stage-summary.json"',
        )
