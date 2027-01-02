"""Platform mapping and workflow contract tests for Windows CI evidence."""
import re
import unittest

from tools.test_ci_summary import WORKFLOW, assert_summary_steps, run_platform_summary

STAGE_STEPS = {
    "checkout": "Check out source",
    "unzip_install": "Install unzip for Flutter setup",
    "flutter_setup": "Set up Flutter",
    "enable_desktop": "Enable Windows desktop target",
    "dependencies": "Resolve locked dependencies",
    "dpapi_test": "Test Windows DPAPI key preservation",
    "key_initializer_test": "Test protected-key initializer outcomes",
    "draft_and_backup_crypto_test": "Test Windows CNG draft AEAD and portable backup primitives",
    "draft_file_backend_test": "Test Windows encrypted-draft file backend",
    "text_export_test": "Test Windows text export permissions",
    "disk_read_decode_profile": "Profile desktop disk read and strict decode",
    "import_summary_test": "Test Windows import summary parser",
    "debug_build": "Build Windows debug app",
    "image_text_test": "Test Windows native image text recognition",
    "release_build": "Build Windows Release app",
    "import_capture": "Capture sanitized Release runner imports",
    "import_upload": "Retain sanitized Release runner import summary",
    "runtime_provider_capture": "Capture sanitized Release runtime providers before entrypoint",
    "runtime_provider_upload": "Retain sanitized Release runtime provider evidence",
    "package": "Check signatures and bind Windows ZIP to both Release probes",
    "transfer": "Transfer probed Windows ZIP for unsigned evidence",
}


class WindowsCiSummaryTests(unittest.TestCase):
    def test_wrapper_captures_only_windows_stages(self):
        summary = run_platform_summary("windows", {
            "KOTOHA_WINDOWS_JOB_STATUS": "failure",
            "KOTOHA_WINDOWS_STAGE_DPAPI_TEST": "failure",
            "KOTOHA_WINDOWS_STAGE_RUNTIME_PROVIDER_CAPTURE": "success",
            "KOTOHA_ANDROID_STAGE_CHECKOUT": "success",
        })
        self.assertEqual(summary["job_status_at_capture"], "failure")
        self.assertEqual(summary["stages"], dict.fromkeys(STAGE_STEPS, "unknown") | {
            "dpapi_test": "failure", "runtime_provider_capture": "success",
        })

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
        assert_summary_steps(
            self, "windows", {stage: step_ids[name] for stage, name in STAGE_STEPS.items()},
            writer, uploader,
            'python tools/windows_ci_summary.py --output "$env:RUNNER_TEMP/windows-ci-stage-summary.json"',
        )
