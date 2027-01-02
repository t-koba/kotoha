"""Contract tests for the shared sanitized CI stage summary writer."""
import json
import os
import re
import subprocess
import sys
import tempfile
import unittest
from contextlib import redirect_stderr
from io import StringIO
from pathlib import Path
from unittest.mock import patch

from tools.ci_summary import build_summary, main

ROOT = Path(__file__).resolve().parents[1]
WORKFLOW = ROOT / ".github/workflows/ci.yml"
VALID_ENV = {
    "KOTOHA_GITHUB_RUN_ID": "123456",
    "KOTOHA_GITHUB_RUN_ATTEMPT": "2",
    "KOTOHA_GITHUB_SHA": "a" * 40,
}
CONFIG = {
    "stages": ("native_build", "checkout"),
    "stage_prefix": "SAMPLE_STAGE_",
    "job_status_env": "SAMPLE_JOB_STATUS",
}
REQUIRED_VALIDATION_STEP_KEYS = {
    "android": ("build", "existing_instrumentation", "protected_key_instrumentation"),
    "ios": ("debug_build", "native_tests"),
    "ios_xcui": ("debug_build", "xcui_runtime"),
    "macos": ("validation_build", "native_export_compile", "native_export_ui_test", "native_keychain_test"),
    "macos_permissions": ("permissions_test", "backup_primitives_test"),
    "windows": (
        "dpapi_test", "key_initializer_test", "draft_and_backup_crypto_test",
        "draft_file_backend_test", "text_export_test", "import_summary_test",
        "debug_build", "image_text_test", "release_build",
    ),
    "flutter": (
        "flutter_setup", "dependencies", "format", "analyze", "profile_watchdog_test",
        "linux_portal_summary_tests", "ci_summary_tests", "flutter_tests", "replace_all_budget",
    ),
}


def _step_block_by_id(workflow, step_id):
    lines = workflow.splitlines()
    id_line = f"        id: {step_id}"
    for index, line in enumerate(lines):
        if line == id_line:
            start = index
            while start and not lines[start].startswith("      - name: "):
                start -= 1
            if not lines[start].startswith("      - name: "):
                break
            end = next(
                (position for position in range(index + 1, len(lines))
                 if lines[position].startswith("      - name: ")),
                len(lines),
            )
            return "\n".join(lines[start:end])
    raise AssertionError(f"workflow step {step_id!r} not found")


def run_platform_summary(platform, env):
    """Run a platform wrapper by file path, as the workflow does."""
    system_root = os.environ.get("SystemRoot")
    system_env = {"SystemRoot": system_root} if system_root else {}
    with tempfile.TemporaryDirectory() as directory:
        output = Path(directory) / "summary.json"
        subprocess.run(
            [
                sys.executable, "-B", str(ROOT / "tools" / f"{platform}_ci_summary.py"),
                "--output", str(output),
            ],
            env=system_env | VALID_ENV | env,
            check=True,
        )
        return json.loads(output.read_bytes())


def assert_summary_steps(test, platform, stage_steps, writer, uploader, command):
    prefix = f"KOTOHA_{platform.upper()}"
    sources = {
        "KOTOHA_GITHUB_RUN_ID": "github.run_id",
        "KOTOHA_GITHUB_RUN_ATTEMPT": "github.run_attempt",
        "KOTOHA_GITHUB_SHA": "github.sha",
        f"{prefix}_JOB_STATUS": "job.status",
    } | {
        f"{prefix}_STAGE_{stage.upper()}": f"steps.{step}.outcome"
        for stage, step in stage_steps.items()
    }
    env = re.search(r"^        env:\n((?:^ {10}.+\n)+)", writer, re.M)
    test.assertIsNotNone(env)
    test.assertCountEqual(
        env[1].splitlines(),
        [f"          {key}: ${{{{ {source} }}}}" for key, source in sources.items()],
    )
    checkout = stage_steps["checkout"]
    guard = f"${{{{ always() && steps.{checkout}.outcome == 'success' }}}}"
    for step in (writer, uploader):
        test.assertEqual(re.findall(r"^        if: (.+)$", step, re.M), [guard])
        test.assertEqual(
            re.findall(r"^        continue-on-error: (.+)$", step, re.M), ["true"],
        )
    workflow_text = WORKFLOW.read_text(encoding="utf-8")
    for key in REQUIRED_VALIDATION_STEP_KEYS[platform]:
        validation_step = _step_block_by_id(workflow_text, stage_steps[key])
        test.assertNotRegex(validation_step, r"(?m)^        continue-on-error: true$")
    test.assertIn(f"run: {command}", writer)
    test.assertIn(
        "uses: actions/upload-artifact@cf430e030ddbb5b0abf93d22962f4752f3646cd9",
        uploader,
    )
    slug = platform.replace("_", "-")
    if platform == "macos_permissions":
        test.assertIn(
            f"name: {slug}-ci-stage-summary-${{{{ matrix.arch }}}}-${{{{ github.run_attempt }}}}", uploader,
        )
        test.assertIn(
            f"path: ${{{{ runner.temp }}}}/{slug}-ci-stage-summary-${{{{ matrix.arch }}}}.json", uploader,
        )
    else:
        test.assertIn(f"name: {slug}-ci-stage-summary-${{{{ github.run_attempt }}}}", uploader)
        test.assertIn(f"path: ${{{{ runner.temp }}}}/{slug}-ci-stage-summary.json", uploader)
    test.assertIn("if-no-files-found: error", uploader)
    test.assertIn("retention-days: 7", uploader)


def run_writer(output, env):
    with patch.object(sys, "argv", ["ci-summary", "--output", str(output)]):
        with patch.dict(os.environ, env, clear=True):
            return main(**CONFIG)


class CiSummaryTests(unittest.TestCase):
    def test_writes_only_fixed_fields_in_sorted_compact_json(self):
        env = VALID_ENV | {
            "SAMPLE_JOB_STATUS": "failure",
            "SAMPLE_STAGE_NATIVE_BUILD": "skipped",
            "SAMPLE_STAGE_CHECKOUT": "success",
            "SAMPLE_STAGE_UNLISTED": "unlisted stage content",
            "UNRELATED_ENV": "unlisted environment content",
        }
        with tempfile.TemporaryDirectory() as directory:
            output = Path(directory) / "summary.json"
            self.assertEqual(run_writer(output, env), 0)
            self.assertEqual(
                output.read_bytes(),
                b'{"attempt":2,"job_status_at_capture":"failure","run_id":123456,'
                b'"schema_version":1,"sha":"' + b"a" * 40 + b'",'
                b'"stages":{"checkout":"success","native_build":"skipped"}}\n',
            )

    def test_accepts_64_digit_sha_and_20_digit_ids(self):
        sha = "0123456789abcdef" * 4
        digits = "12345678901234567890"
        summary = build_summary(VALID_ENV | {
            "KOTOHA_GITHUB_SHA": sha,
            "KOTOHA_GITHUB_RUN_ID": digits,
            "KOTOHA_GITHUB_RUN_ATTEMPT": digits,
        }, **CONFIG)
        self.assertEqual(summary["sha"], sha)
        self.assertEqual(summary["run_id"], int(digits))
        self.assertEqual(summary["attempt"], int(digits))

    def test_rejects_missing_or_malformed_metadata(self):
        for key in VALID_ENV:
            with self.subTest(missing=key), self.assertRaises(ValueError):
                build_summary({k: v for k, v in VALID_ENV.items() if k != key}, **CONFIG)
        for key in ("KOTOHA_GITHUB_RUN_ID", "KOTOHA_GITHUB_RUN_ATTEMPT"):
            for value in ("", "0", "-1", "+1", "01", "1\n", "１", "1" * 21):
                with self.subTest(key=key, value=value), self.assertRaises(ValueError):
                    build_summary(VALID_ENV | {key: value}, **CONFIG)
        for sha in ("", "a" * 39, "a" * 41, "A" * 40, "g" * 64, "a" * 40 + "\n"):
            with self.subTest(sha=sha), self.assertRaises(ValueError):
                build_summary(VALID_ENV | {"KOTOHA_GITHUB_SHA": sha}, **CONFIG)

    def test_only_missing_and_empty_statuses_default_to_unknown(self):
        for capture in ({}, {"SAMPLE_JOB_STATUS": "", "SAMPLE_STAGE_NATIVE_BUILD": ""}):
            with self.subTest(capture=capture):
                summary = build_summary(VALID_ENV | capture, **CONFIG)
                self.assertEqual(summary["job_status_at_capture"], "unknown")
                self.assertEqual(summary["stages"], {"native_build": "unknown", "checkout": "unknown"})
        for status in ("success", "failure", "cancelled", "skipped", "unknown"):
            with self.subTest(status=status):
                summary = build_summary(VALID_ENV | {
                    "SAMPLE_JOB_STATUS": status, "SAMPLE_STAGE_NATIVE_BUILD": status,
                }, **CONFIG)
                self.assertEqual(summary["job_status_at_capture"], status)
                self.assertEqual(summary["stages"]["native_build"], status)
        for key in ("SAMPLE_JOB_STATUS", "SAMPLE_STAGE_NATIVE_BUILD"):
            for status in ("neutral", "Success", "success ", "failure: unlisted content"):
                with self.subTest(key=key, status=status), self.assertRaises(ValueError):
                    build_summary(VALID_ENV | {key: status}, **CONFIG)

    def test_cli_errors_do_not_echo_inputs_or_write_invalid_summary(self):
        with tempfile.TemporaryDirectory() as directory:
            output = Path(directory) / "summary.json"
            for path, env in (
                (output, VALID_ENV | {"SAMPLE_JOB_STATUS": "unlisted content"}),
                (output / "missing-parent.json", VALID_ENV),
            ):
                with self.subTest(path=path):
                    stderr = StringIO()
                    with redirect_stderr(stderr), self.assertRaises(SystemExit) as failure:
                        run_writer(path, env)
                    self.assertEqual(failure.exception.code, 2)
                    self.assertEqual(stderr.getvalue(), "Unable to write sanitized CI stage summary\n")
                    self.assertFalse(output.exists())


class PlatformWrapperImportTests(unittest.TestCase):
    def test_platform_wrappers_importable_as_tools_package(self):
        import tools.android_ci_summary as android_summary
        import tools.flutter_ci_summary as flutter_summary
        import tools.windows_ci_summary as windows_summary
        from tools import ci_summary
        self.assertIs(android_summary.main, ci_summary.main)
        self.assertIs(flutter_summary.main, ci_summary.main)
        self.assertIs(windows_summary.main, ci_summary.main)
        self.assertTrue(android_summary.STAGES)
        self.assertTrue(flutter_summary.STAGES)
        self.assertTrue(windows_summary.STAGES)
