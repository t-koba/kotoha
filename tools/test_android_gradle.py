"""Contract tests for bounded Android Gradle capture and structured diagnostics."""

import contextlib
import io
import json
import os
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

from tools.android_gradle import (
    _extract_route_lifetime_mismatch,
    _extract_route_output_missing,
    _extract_route_stage_markers,
    build_failure_summary,
    build_route_stage_summary,
    capture_command,
    run_command,
)


ENV = {
    "KOTOHA_GITHUB_SHA": "a" * 40,
    "KOTOHA_GITHUB_RUN_ID": "123",
    "KOTOHA_GITHUB_RUN_ATTEMPT": "2",
}


class CaptureTests(unittest.TestCase):
    def test_capture_preserves_exit_status(self):
        status, output, reason = capture_command(
            [sys.executable, "-c", "print('ok'); raise SystemExit(7)"],
            max_bytes=1024,
        )
        self.assertEqual(status, 7)
        self.assertIn(b"ok", output)
        self.assertIsNone(reason)

    def test_capture_truncates_output_to_limit(self):
        status, output, reason = capture_command(
            [sys.executable, "-c", "print('x' * 100)"], max_bytes=10
        )
        self.assertEqual(status, 0)
        self.assertEqual(len(output), 10)
        self.assertEqual(reason, "log_too_large")

    def test_capture_rejects_invalid_command_or_limit(self):
        self.assertEqual(capture_command([], max_bytes=10), (2, b"", "invalid_limit"))
        self.assertEqual(
            capture_command([sys.executable, "-c", "pass"], max_bytes=0),
            (2, b"", "invalid_limit"),
        )
        status, _, reason = capture_command(["/no-such-kotoha-command"], max_bytes=10)
        self.assertEqual((status, reason), (127, "command_start_failure"))

    def test_failed_command_summary_retains_only_fixed_failure_categories(self):
        sentinel = "PRIVATE-GRADLE-OUTPUT-9F2A"
        cases = (
            (
                f"> Task :app:externalNativeBuildDebug[arm64-v8a] FAILED\n"
                f"{sentinel} /home/runner/private\n",
                4096,
                "complete",
                ":app:externalNativeBuildDebug[arm64-v8a]",
                None,
            ),
            (
                f"Execution failed for task ':app:compileDebugKotlin'.\n"
                f"{sentinel}\n",
                4096,
                "complete",
                ":app:compileDebugKotlin",
                None,
            ),
            (f"{sentinel} /home/runner/private\n", 4096, "complete", None, None),
            (
                "Execution failed for task ':app:compileDebugKotlin'.\n" + "x" * 100,
                8,
                "truncated",
                None,
                None,
            ),
            (
                f"/home/runner/private/kotoha_runtime.cpp:12:4: error: "
                f"authentication failed for api_key={sentinel}\n",
                4096,
                "complete",
                None,
                "compiler_error",
            ),
            (
                f"error: failed to fetch https://host/package?api_key={sentinel}\n",
                4096,
                "complete",
                None,
                "other_error",
            ),
            (
                f"CMake Error: authorization: Bearer {sentinel}\n",
                4096,
                "complete",
                None,
                "cmake_error",
            ),
            (
                "CMake Error at /home/runner/project/CMakeLists.txt:44 (message):\n"
                f"  CMake cannot find required target api_key={sentinel}\n",
                4096,
                "complete",
                None,
                "cmake_error",
            ),
            (
                f"ld.lld: error: undefined symbol: {sentinel}\n",
                4096,
                "complete",
                None,
                "linker_error",
            ),
            (
                f"ninja: error: authentication failed for api_key={sentinel}\n",
                4096,
                "complete",
                None,
                "build_tool_error",
            ),
        )
        for output, max_bytes, capture, expected_task, expected_category in cases:
            with (
                self.subTest(capture=capture, expected_category=expected_category),
                tempfile.TemporaryDirectory() as tmpdir,
            ):
                summary_path = Path(tmpdir) / "failure.json"
                code = f"import sys; sys.stdout.write({output!r}); raise SystemExit(6)"
                stderr = io.StringIO()
                with contextlib.redirect_stderr(stderr):
                    status = run_command(
                        ENV,
                        [sys.executable, "-c", code],
                        suite="android-existing",
                        summary_output=summary_path,
                        max_log_bytes=max_bytes,
                    )
                self.assertEqual(status, 6)
                self.assertIn("raw output was not retained", stderr.getvalue())
                payload = summary_path.read_text(encoding="utf-8")
                summary = json.loads(payload)
                self.assertEqual(
                    set(summary),
                    {
                        "schema_version", "run_id", "attempt", "sha", "suite",
                        "exit_status", "output_capture", "failed_task",
                        "failure_category", "source_locations",
                        "route_output_missing", "route_lifetime_mismatch",
                    },
                )
                self.assertEqual(summary["schema_version"], 11)
                self.assertEqual(summary["suite"], "android-existing")
                self.assertEqual(summary["exit_status"], 6)
                self.assertEqual(summary["output_capture"], capture)
                self.assertEqual(summary["failed_task"], expected_task)
                self.assertEqual(summary["failure_category"], expected_category)
                self.assertEqual(summary["source_locations"], [])
                self.assertIsNone(summary["route_output_missing"])
                self.assertIsNone(summary["route_lifetime_mismatch"])
                self.assertNotIn(sentinel, payload)
                self.assertNotIn("api_key", payload)
                self.assertNotIn("https://host", payload)
                self.assertNotIn("/home/runner", payload)

    def test_route_output_missing_keeps_counts_and_lifecycle_state(self):
        marker = (
            "I/flutter (123): KOTOHA_TRANSLATION_ROUTE_STAGE en-ja handler_entered\n"
            "I/flutter (123): KOTOHA_TRANSLATION_ROUTE_STAGE en-ja request_ready\n"
            "I/flutter (123): KOTOHA_TRANSLATION_ROUTE_STAGE en-ja reservation_created\n"
            "I/flutter (123): KOTOHA_ROUTE_OUTPUT_MISSING en-ja 2 1 2 1 "
            "1 1 1 1 active inactive absent enabled resource_exhausted paused\n"
            "generated text api_key=PRIVATE_MODEL_TEXT\n"
        )
        with tempfile.TemporaryDirectory() as tmpdir:
            summary_path = Path(tmpdir) / "failure.json"
            code = f"import sys; sys.stdout.write({marker!r}); raise SystemExit(1)"
            status = run_command(
                ENV,
                [sys.executable, "-c", code],
                suite="android-evidence-runtime-plamo",
                summary_output=summary_path,
                max_log_bytes=4096,
            )
            self.assertEqual(status, 1)
            payload = summary_path.read_text(encoding="utf-8")
            summary = json.loads(payload)
        self.assertIsNone(summary["route_lifetime_mismatch"])
        self.assertEqual(
            summary["route_output_missing"],
            {
                "direction": "en-ja",
                "models_acquired": 2,
                "models_released": 1,
                "contexts_acquired": 2,
                "contexts_released": 1,
                "models_acquired_delta": 1,
                "models_released_delta": 1,
                "contexts_acquired_delta": 1,
                "contexts_released_delta": 1,
                "active_after_tap": "active",
                "translation_active": "inactive",
                "confirmation_dialog": "absent",
                "button_enabled": "enabled",
                "failure_notice": "resource_exhausted",
                "lifecycle_state": "paused",
                "stages": ["handler_entered", "request_ready", "reservation_created"],
            },
        )
        for private_value in ("generated text", "PRIVATE_MODEL_TEXT", "api_key"):
            self.assertNotIn(private_value, payload)

    def test_route_output_missing_keeps_only_failure_direction_stages(self):
        output = (
            b"KOTOHA_TRANSLATION_ROUTE_STAGE en-ja handler_entered\n"
            b"KOTOHA_TRANSLATION_ROUTE_STAGE ja-en handler_entered\n"
            b"KOTOHA_TRANSLATION_ROUTE_STAGE ja-en request_unavailable\n"
            b"KOTOHA_TRANSLATION_ROUTE_STAGE ja-en private_text\n"
            b"KOTOHA_ROUTE_OUTPUT_MISSING ja-en 1 1 1 1 0 0 0 0 "
            b"inactive inactive absent enabled none resumed\n"
        )
        diagnostic = _extract_route_output_missing(output, None)
        self.assertIsNotNone(diagnostic)
        self.assertEqual(
            diagnostic["stages"],
            ["handler_entered", "request_unavailable"],
        )
        self.assertNotIn("private_text", repr(diagnostic))

    def test_route_stage_summary_keeps_only_fixed_markers_on_success(self):
        marker = (
            b"KOTOHA_TRANSLATION_ROUTE_STAGE en-ja handler_entered\n"
            b"KOTOHA_TRANSLATION_ROUTE_STAGE en-ja request_ready\n"
            b"KOTOHA_TRANSLATION_ROUTE_STAGE ja-en handler_entered\n"
            b"KOTOHA_TRANSLATION_ROUTE_STAGE ja-en output_applied\n"
            b"private generated text api_key=MODEL_TEXT\n"
        )
        with tempfile.TemporaryDirectory() as tmpdir:
            summary_path = Path(tmpdir) / "route-stages.json"
            code = f"import sys; sys.stdout.buffer.write({marker!r})"
            status = run_command(
                ENV,
                [sys.executable, "-c", code],
                suite="android-evidence-runtime-plamo",
                route_stage_output=summary_path,
                max_log_bytes=4096,
            )
            self.assertEqual(status, 0)
            payload = summary_path.read_text(encoding="utf-8")
            summary = json.loads(payload)
        self.assertEqual(
            summary,
            {
                "schema_version": 1,
                "run_id": 123,
                "attempt": 2,
                "sha": "a" * 40,
                "suite": "android-evidence-runtime-plamo",
                "available": True,
                "markers": [
                    {"direction": "en-ja", "stage": "handler_entered"},
                    {"direction": "en-ja", "stage": "request_ready"},
                    {"direction": "ja-en", "stage": "handler_entered"},
                    {"direction": "ja-en", "stage": "output_applied"},
                ],
            },
        )
        self.assertNotIn("private generated text", payload)
        self.assertNotIn("api_key", payload)
        self.assertNotIn("MODEL_TEXT", payload)

    def test_route_stage_summary_fails_closed_on_incomplete_capture(self):
        marker = b"KOTOHA_TRANSLATION_ROUTE_STAGE en-ja handler_entered\n"
        with tempfile.TemporaryDirectory() as tmpdir:
            summary_path = Path(tmpdir) / "route-stages.json"
            code = f"import sys; sys.stdout.buffer.write({marker!r} + b'x' * 256)"
            status = run_command(
                ENV,
                [sys.executable, "-c", code],
                suite="android-evidence-runtime-plamo",
                route_stage_output=summary_path,
                max_log_bytes=64,
            )
            self.assertEqual(status, 2)
            summary = json.loads(summary_path.read_text(encoding="utf-8"))
        self.assertEqual(summary["available"], False)
        self.assertEqual(summary["markers"], [])
        self.assertIsNone(_extract_route_stage_markers(marker, "log_too_large"))

    def test_route_stage_summary_requires_configured_handler_entry_counts(self):
        marker = b"KOTOHA_TRANSLATION_ROUTE_STAGE en-ja handler_entered\n"
        with tempfile.TemporaryDirectory() as tmpdir:
            summary_path = Path(tmpdir) / "route-stages.json"
            stderr = io.StringIO()
            code = f"import sys; sys.stdout.buffer.write({marker!r})"
            with contextlib.redirect_stderr(stderr):
                status = run_command(
                    ENV,
                    [sys.executable, "-c", code],
                    suite="android-evidence-runtime-plamo",
                    route_stage_output=summary_path,
                    max_log_bytes=4096,
                )
            summary = json.loads(summary_path.read_text(encoding="utf-8"))
        self.assertEqual(status, 2)
        self.assertEqual(summary["available"], True)
        self.assertEqual(
            summary["markers"],
            [{"direction": "en-ja", "stage": "handler_entered"}],
        )
        self.assertIn(
            "android_gradle: route_handler_entry_count_mismatch\n",
            stderr.getvalue(),
        )
        self.assertIn("android-evidence-runtime-plamo failed (exit 2)", stderr.getvalue())

    def test_route_stage_summary_accepts_retained_model_lifecycle_route(self):
        stages = (
            "handler_entered",
            "request_ready",
            "reservation_created",
            "admitted",
            "dispatch_started",
            "result_returned",
            "job_finished",
        )
        directions = ("en-ja", "ja-en", "en-ja", "en-ja", "en-ja")
        marker = "".join(
            f"I/flutter (123): KOTOHA_TRANSLATION_ROUTE_STAGE {direction} {stage}\n"
            for direction in directions
            for stage in stages
        ).encode("ascii")
        with tempfile.TemporaryDirectory() as tmpdir:
            summary_path = Path(tmpdir) / "route-stages.json"
            code = f"import sys; sys.stdout.buffer.write({marker!r})"
            status = run_command(
                ENV,
                [sys.executable, "-c", code],
                suite="android-evidence-runtime-plamo",
                route_stage_output=summary_path,
                expected_route_handlers=(4, 1),
                max_log_bytes=4096,
            )
            summary = json.loads(summary_path.read_text(encoding="utf-8"))
        self.assertEqual(status, 0)
        self.assertEqual(len(summary["markers"]), 35)
        self.assertEqual(summary["available"], True)

    def test_route_stage_summary_rejects_unlisted_stage_values(self):
        with self.assertRaises(ValueError):
            build_route_stage_summary(
                ENV,
                markers=[{"direction": "en-ja", "stage": "private_text"}],
            )

    def test_route_lifetime_mismatch_keeps_only_expected_and_actual_counts(self):
        marker = (
            "I/flutter (123): KOTOHA_ROUTE_LIFETIME_MISMATCH en-ja "
            "1 1 1 1 1 0 1 1 1\n"
            "generated text api_key=PRIVATE_MODEL_TEXT\n"
        )
        with tempfile.TemporaryDirectory() as tmpdir:
            summary_path = Path(tmpdir) / "failure.json"
            code = f"import sys; sys.stdout.write({marker!r}); raise SystemExit(1)"
            status = run_command(
                ENV,
                [sys.executable, "-c", code],
                suite="android-evidence-runtime-plamo",
                summary_output=summary_path,
                max_log_bytes=4096,
            )
            self.assertEqual(status, 1)
            payload = summary_path.read_text(encoding="utf-8")
            summary = json.loads(payload)
        self.assertEqual(
            summary["route_lifetime_mismatch"],
            {
                "direction": "en-ja",
                "expected_models_acquired_delta": 1,
                "expected_models_released_delta": 1,
                "expected_contexts_acquired_delta": 1,
                "expected_contexts_released_delta": 1,
                "models_acquired_delta": 1,
                "models_released_delta": 0,
                "contexts_acquired_delta": 1,
                "contexts_released_delta": 1,
                "models_live_after": 1,
            },
        )
        self.assertIsNone(summary["route_output_missing"])
        for private_value in ("generated text", "PRIVATE_MODEL_TEXT", "api_key"):
            self.assertNotIn(private_value, payload)

    def test_route_lifetime_mismatch_rejects_malformed_and_incomplete_capture(self):
        marker = b"KOTOHA_ROUTE_LIFETIME_MISMATCH en-ja 1 1 1 1 1 0 1 1 1\n"
        self.assertIsNone(_extract_route_lifetime_mismatch(marker, "log_too_large"))
        self.assertIsNone(_extract_route_lifetime_mismatch(marker + marker, None))
        self.assertIsNone(
            _extract_route_lifetime_mismatch(
                b"KOTOHA_ROUTE_LIFETIME_MISMATCH en-ja 1 1 1 1 1 private 1 1 1\n",
                None,
            )
        )
        self.assertIsNone(
            _extract_route_lifetime_mismatch(
                b"KOTOHA_ROUTE_LIFETIME_MISMATCH en-ja 1 1 1 1 1 0 1 1 1000000001\n",
                None,
            )
        )

    def test_route_output_missing_rejects_malformed_and_incomplete_capture(self):
        self.assertIsNone(
            _extract_route_output_missing(
                b"KOTOHA_ROUTE_OUTPUT_MISSING en-ja x 1 1 1\n", None
            )
        )
        self.assertIsNone(
            _extract_route_output_missing(
                b"KOTOHA_ROUTE_OUTPUT_MISSING en-ja 2 1 2 1\n", "log_too_large"
            )
        )
        self.assertIsNone(
            _extract_route_output_missing(
                b"KOTOHA_ROUTE_OUTPUT_MISSING en-ja 2 1 2 1 1 1 1 1 "
                b"active inactive absent enabled none paused private_text\n",
                None,
            )
        )
        self.assertIsNone(
            _extract_route_output_missing(
                b"KOTOHA_ROUTE_OUTPUT_MISSING en-ja 2 1 2 1 1 1 1 1 "
                b"active inactive maybe enabled none paused\n",
                None,
            )
        )

    def test_route_output_missing_rejects_unlisted_lifecycle_state(self):
        marker = (
            b"KOTOHA_ROUTE_OUTPUT_MISSING en-ja 2 1 2 1 1 1 1 1 "
            b"inactive inactive absent enabled none background\n"
        )
        self.assertIsNone(_extract_route_output_missing(marker, None))

    def test_tracked_compiler_and_cmake_locations_keep_only_path_and_numbers(self):
        root = Path(__file__).resolve().parents[1]
        relative = "android/app/src/main/cpp/CMakeLists.txt"
        absolute = str(root / relative)
        cases = (
            (
                f"{absolute}:52:9: error: api_key=PRIVATE https://host/secret "
                "/home/runner/private\n",
                "compiler_error",
                [{"file": relative, "line": 52, "column": 9}],
            ),
            (
                f"CMake Error at {absolute}:44 (message):\n"
                "  missing header; api_key=PRIVATE https://host/secret\n",
                "cmake_error",
                [{"file": relative, "line": 44, "column": None}],
            ),
        )
        for output, category, expected_locations in cases:
            with (
                self.subTest(category=category),
                tempfile.TemporaryDirectory() as tmpdir,
            ):
                summary_path = Path(tmpdir) / "failure.json"
                code = f"import sys; sys.stdout.write({output!r}); raise SystemExit(6)"
                status = run_command(
                    ENV,
                    [sys.executable, "-c", code],
                    suite="android-evidence-runtime-build",
                    summary_output=summary_path,
                    max_log_bytes=4096,
                )
                self.assertEqual(status, 6)
                payload = summary_path.read_text(encoding="utf-8")
                summary = json.loads(payload)
                self.assertEqual(summary["failure_category"], category)
                self.assertEqual(summary["source_locations"], expected_locations)
                for private_value in (
                    "api_key", "PRIVATE", "https://host/secret", "/home/runner/private"
                ):
                    self.assertNotIn(private_value, payload)

    def test_android_working_directory_resolves_relative_tracked_paths(self):
        root = Path(__file__).resolve().parents[1]
        previous = Path.cwd()
        with tempfile.TemporaryDirectory() as tmpdir:
            summary_path = Path(tmpdir) / "failure.json"
            output = "app/src/main/cpp/CMakeLists.txt:31:6: error: api_key=PRIVATE\n"
            code = f"import sys; sys.stdout.write({output!r}); raise SystemExit(3)"
            try:
                os.chdir(root / "android")
                status = run_command(
                    ENV,
                    [sys.executable, "-c", code],
                    suite="android-evidence-runtime",
                    summary_output=summary_path,
                    max_log_bytes=4096,
                )
            finally:
                os.chdir(previous)
            summary = json.loads(summary_path.read_text(encoding="utf-8"))
        self.assertEqual(status, 3)
        self.assertEqual(
            summary["source_locations"],
            [
                {
                    "file": "android/app/src/main/cpp/CMakeLists.txt",
                    "line": 31,
                    "column": 6,
                }
            ],
        )

    def test_dart_stack_locations_keep_only_tracked_path_and_numbers(self):
        root = Path(__file__).resolve().parents[1]
        relative = "integration_test/plamo_import_handoff_test.dart"
        absolute = root / relative
        output = (
            f"#0      main.<anonymous closure> (file://{absolute}:52:9)\n"
            "#1      privateFailure (file:///home/runner/private.dart:90:4)\n"
            "error: PRIVATE_MODEL_TEXT api_key=SECRET\n"
        )
        with tempfile.TemporaryDirectory() as tmpdir:
            summary_path = Path(tmpdir) / "failure.json"
            code = f"import sys; sys.stdout.write({output!r}); raise SystemExit(1)"
            status = run_command(
                ENV,
                [sys.executable, "-c", code],
                suite="android-evidence-runtime-plamo",
                summary_output=summary_path,
                max_log_bytes=4096,
            )
            summary = json.loads(summary_path.read_text(encoding="utf-8"))
        self.assertEqual(status, 1)
        self.assertEqual(
            summary["source_locations"],
            [{"file": relative, "line": 52, "column": 9}],
        )
        self.assertEqual(summary["failure_category"], "other_error")
        payload = json.dumps(summary)
        for private_value in (
            "PRIVATE_MODEL_TEXT", "api_key", "SECRET", "file://", "/home/runner"
        ):
            self.assertNotIn(private_value, payload)

    def test_source_location_results_are_bounded_and_incomplete_capture_is_omitted(self):
        root = Path(__file__).resolve().parents[1]
        location = str(root / "android/app/src/main/cpp/CMakeLists.txt")
        output = "\n".join(
            f"CMake Error at {location}:{line} (message): api_key=PRIVATE"
            for line in range(10, 15)
        )
        with tempfile.TemporaryDirectory() as tmpdir:
            complete_path = Path(tmpdir) / "complete.json"
            code = f"import sys; sys.stdout.write({output!r}); raise SystemExit(2)"
            run_command(
                ENV,
                [sys.executable, "-c", code],
                suite="android-evidence-runtime-build",
                summary_output=complete_path,
                max_log_bytes=8192,
            )
            complete = json.loads(complete_path.read_text(encoding="utf-8"))
            self.assertEqual(len(complete["source_locations"]), 4)

            incomplete_path = Path(tmpdir) / "incomplete.json"
            run_command(
                ENV,
                [sys.executable, "-c", code],
                suite="android-evidence-runtime-build",
                summary_output=incomplete_path,
                max_log_bytes=32,
            )
            incomplete = json.loads(incomplete_path.read_text(encoding="utf-8"))
            self.assertEqual(incomplete["output_capture"], "truncated")
            self.assertIsNone(incomplete["failure_category"])
            self.assertEqual(incomplete["source_locations"], [])

    def test_source_locations_reject_absolute_or_traversal_paths(self):
        for path in ("/home/runner/private.h", "../private.h", "android/../private.h"):
            with self.subTest(path=path), self.assertRaises(ValueError):
                build_failure_summary(
                    ENV,
                    suite="android-existing",
                    exit_status=1,
                    capture_reason=None,
                    failed_task=None,
                    failure_category="compiler_error",
                    source_locations=[{"file": path, "line": 12, "column": 4}],
                )

    def test_failure_category_rejects_free_form_text(self):
        with self.assertRaises(ValueError):
            build_failure_summary(
                ENV,
                suite="android-existing",
                exit_status=1,
                capture_reason=None,
                failed_task=None,
                failure_category="api_key=PRIVATE",
            )

    def test_evidence_runtime_commands_use_distinct_suite_labels(self):
        for suite in (
            "android-evidence-runtime-build",
            "android-evidence-runtime",
            "android-evidence-runtime-plamo",
        ):
            with self.subTest(suite=suite), tempfile.TemporaryDirectory() as tmpdir:
                summary_path = Path(tmpdir) / "failure.json"
                status = run_command(
                    ENV,
                    [sys.executable, "-c", "raise SystemExit(4)"],
                    suite=suite,
                    summary_output=summary_path,
                    max_log_bytes=1024,
                )
                self.assertEqual(status, 4)
                summary = json.loads(summary_path.read_text(encoding="utf-8"))
                self.assertEqual(summary["suite"], suite)
                self.assertEqual(summary["exit_status"], 4)

    def test_success_does_not_create_failure_summary(self):
        with tempfile.TemporaryDirectory() as tmpdir:
            summary_path = Path(tmpdir) / "failure.json"
            status = run_command(
                ENV,
                [sys.executable, "-c", "print('ok')"],
                suite="android-debug-build",
                summary_output=summary_path,
                max_log_bytes=1024,
            )
            self.assertEqual(status, 0)
            self.assertFalse(summary_path.exists())

    def test_cli_invokes_failed_command_once_and_preserves_status(self):
        with tempfile.TemporaryDirectory() as tmpdir:
            counter = Path(tmpdir) / "count"
            counter.write_text("0", encoding="utf-8")
            summary_path = Path(tmpdir) / "failure.json"
            child = Path(tmpdir) / "child.py"
            child.write_text(
                "from pathlib import Path\n"
                f"path = Path({str(counter)!r})\n"
                "path.write_text(str(int(path.read_text()) + 1))\n"
                "print('PRIVATE-CLI-OUTPUT')\n"
                "raise SystemExit(5)\n",
                encoding="utf-8",
            )
            result = subprocess.run(
                [
                    sys.executable,
                    "tools/android_gradle.py",
                    "run",
                    "--suite",
                    "android-protected-key",
                    "--summary-output",
                    str(summary_path),
                    "--",
                    sys.executable,
                    str(child),
                ],
                check=False,
                capture_output=True,
                text=True,
                env={**os.environ, **ENV},
            )
            self.assertEqual(result.returncode, 5)
            self.assertEqual(counter.read_text(encoding="utf-8"), "1")
            self.assertNotIn("PRIVATE-CLI-OUTPUT", result.stdout + result.stderr)
            self.assertEqual(json.loads(summary_path.read_text())["exit_status"], 5)


if __name__ == "__main__":
    unittest.main()
