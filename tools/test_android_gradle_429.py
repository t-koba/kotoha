"""Essential contract tests for bounded Gradle 429 handling."""

import json
import os
import subprocess
import sys
import tempfile
import time
import unittest
from pathlib import Path

from tools.android_gradle_429 import (
    build_diagnostic_summary,
    build_instrumentation_failure_summary,
    capture_command,
    classify_build_failure,
    classify_dependency_resolution_429,
    is_dependency_resolution_429,
    run_build_command,
    run_instrumentation_with_429_retries,
)


ENV = {
    "KOTOHA_GITHUB_SHA": "a" * 40,
    "KOTOHA_GITHUB_RUN_ID": "123",
    "KOTOHA_GITHUB_RUN_ATTEMPT": "2",
}

PURE_LOG = "\n".join(
    [
        "> Task :app:assembleDebug FAILED",
        "FAILURE: Build failed with an exception.",
        "* What went wrong:",
        "Execution failed for task ':app:assembleDebug'.",
        "> Could not resolve all files for configuration ':app:debugRuntimeClasspath'.",
        "   > Could not resolve org.example:x.jar:1.0.",
        "     Required by:",
        "         project :app",
        "      > Could not get resource 'https://repo.maven.apache.org/maven2/x.jar'.",
        "         > Could not GET 'https://repo.maven.apache.org/maven2/x.jar'."
        " Received status code 429 from server: Too Many Requests",
        "* Try:",
        "> Run with --stacktrace option to get the stack trace.",
        "BUILD FAILED in 12s",
    ]
)

PLAIN_LOG = "\n".join(
    [
        "FAILURE: Build failed with an exception.",
        "BUILD FAILED in 5s",
    ]
)

COMPILE_LOG = "\n".join(
    [
        "> Task :app:compileDebugKotlin FAILED",
        "e: foo.kt: (1, 1): error",
        "BUILD FAILED in 5s",
    ]
)

def _with_ansi_and_timestamps(log: str) -> str:
    return "\n".join(f"2026-03-04T05:06:07Z \x1b[31m{line}\x1b[0m" for line in log.splitlines())


def _swapped(log: str, old: str, new: str) -> str:
    return log.replace(old, new)


KOTLIN_ERROR_LOG = PURE_LOG + "\ne: Foo.kt: (1, 1): Unresolved reference"
JAVAC_ERROR_LOG = PURE_LOG + "\nFoo.java:10: error: cannot find symbol"
EXTRA_TASK_LOG = PURE_LOG + "\n> Task :app:other FAILED"
NO_RESOLVE_LOG = _swapped(
    _swapped(
        PURE_LOG,
        "> Could not resolve all files for configuration ':app:debugRuntimeClasspath'.\n",
        "",
    ),
    "   > Could not resolve org.example:x.jar:1.0.\n",
    "",
)
NO_STATUS_LOG = _swapped(
    PURE_LOG, ". Received status code 429 from server: Too Many Requests", ""
)
NO_BUILD_FAILED_LOG = _swapped(PURE_LOG, "\nBUILD FAILED in 12s", "")
HTTP_503_LOG = _swapped(PURE_LOG, "429", "503")
HEAD_LOG = _swapped(PURE_LOG, "Could not GET", "Could not HEAD")
POST_LOG = _swapped(PURE_LOG, "Could not GET", "Could not POST")
# Two failed tasks, each with its own execution line: an independent
# failure beside the 429 must not be retried away.
TWO_TASK_LOG = _swapped(
    PURE_LOG,
    "\nBUILD FAILED in 12s",
    "\n> Task :app:other FAILED"
    "\nExecution failed for task ':app:other'.\nBUILD FAILED in 12s",
)
# The resolve cause sits before the execution line, outside that
# task's failure summary window.
RESOLVE_OUTSIDE_LOG = _swapped(
    PURE_LOG,
    "Execution failed for task ':app:assembleDebug'.\n"
    "> Could not resolve all files for configuration ':app:debugRuntimeClasspath'.",
    "> Could not resolve all files for configuration ':app:debugRuntimeClasspath'.\n"
    "Execution failed for task ':app:assembleDebug'.",
)
# Numbered multi-failure report: one 429 task plus a separate
# configuration failure must not be treated as retryable.
MIXED_NUMBERED_LOG = _swapped(
    PURE_LOG,
    "* Try:\n",
    "1: A problem occurred configuring project ':other'.\n"
    "   > Could not determine the dependencies of task ':other:compileDebug'.\n"
    "* Try:\n",
)
# A second, unrecognized cause inside the task report must not be treated as
# part of the otherwise valid dependency-resolution failure.
MIXED_SYNTAX_LOG = _swapped(
    PURE_LOG,
    "* Try:\n",
    "> Could not compile build file due to syntax error.\n* Try:\n",
)

DIAGNOSTIC_SUMMARY_KEYS = frozenset(
    {
        "schema_version", "run_id", "attempt", "sha", "build_attempt",
        "input_limit_bytes", "normalized_exit_status", "availability",
        "reason", "failure_class", "retryable_http_429",
    }
)


CLASSIFIER_CASES = [
    ("pure", PURE_LOG, True, "dependency_resolution_http_429"),
    (
        "ansi_timestamp", _with_ansi_and_timestamps(PURE_LOG),
        True, "dependency_resolution_http_429",
    ),
    ("head_request", HEAD_LOG, True, "dependency_resolution_http_429"),
    ("unsupported_request_method", POST_LOG, False, "independent_failure_marker"),
    ("http_503", HTTP_503_LOG, False, "http_status_not_429"),
    ("missing_resolve_marker", NO_RESOLVE_LOG, False, "missing_dependency_resolution"),
    ("missing_status", NO_STATUS_LOG, False, "missing_http_status"),
    ("kotlin_error", KOTLIN_ERROR_LOG, False, "independent_failure_marker"),
    ("javac_error", JAVAC_ERROR_LOG, False, "independent_failure_marker"),
    ("extra_failed_task", EXTRA_TASK_LOG, False, "independent_failure_marker"),
    ("two_failed_tasks", TWO_TASK_LOG, False, "independent_failure_marker"),
    ("resolve_outside_report", RESOLVE_OUTSIDE_LOG, False, "independent_failure_marker"),
    (
        "mixed_numbered_report", MIXED_NUMBERED_LOG, False,
        "independent_failure_marker",
    ),
    (
        "mixed_unrecognized_syntax_cause", MIXED_SYNTAX_LOG, False,
        "independent_failure_marker",
    ),
    ("missing_build_failed", NO_BUILD_FAILED_LOG, False, "missing_build_failure"),
]


class ClassifierTests(unittest.TestCase):
    def test_classifier_table(self):
        for name, log, expected_ok, expected_reason in CLASSIFIER_CASES:
            with self.subTest(name=name):
                self.assertEqual(
                    classify_dependency_resolution_429(log), (expected_ok, expected_reason)
                )
                self.assertEqual(is_dependency_resolution_429(log), expected_ok)

    def test_build_failure_classes(self):
        rows = [
            (PURE_LOG, ("dependency_resolution", "dependency_resolution_http_429")),
            (COMPILE_LOG, ("compile", "compile_marker")),
            (PLAIN_LOG, ("gradle_invocation", "build_failure_marker")),
            ("hello", ("unknown", "no_failure_marker")),
        ]
        for name, (log, expected) in zip(["pure", "compile", "gradle", "unknown"], rows):
            with self.subTest(name=name):
                self.assertEqual(classify_build_failure(log), expected)

    def test_summary_shapes(self):
        summary = build_diagnostic_summary(ENV, log=PURE_LOG, build_attempt=1, max_log_bytes=64)
        self.assertEqual(summary["schema_version"], 9)
        self.assertEqual(summary["availability"], "available")
        self.assertIsNone(summary["reason"])
        self.assertEqual(summary["failure_class"], "dependency_resolution")
        self.assertTrue(summary["retryable_http_429"])
        self.assertEqual(set(summary), DIAGNOSTIC_SUMMARY_KEYS)
        plain_summary = build_diagnostic_summary(
            ENV, log=PLAIN_LOG, build_attempt=1, max_log_bytes=64
        )
        self.assertFalse(plain_summary["retryable_http_429"])
        self.assertIsNotNone(plain_summary["reason"])
        unavailable_summary = build_diagnostic_summary(
            ENV, log=None, build_attempt=1, max_log_bytes=64,
            unavailable_reason="log_too_large", normalized_exit_status=7,
        )
        self.assertEqual(unavailable_summary["availability"], "unavailable")
        self.assertEqual(unavailable_summary["reason"], "log_too_large")
        self.assertEqual(unavailable_summary["failure_class"], "unknown")
        self.assertFalse(unavailable_summary["retryable_http_429"])
        self.assertEqual(unavailable_summary["normalized_exit_status"], 7)
        with self.assertRaises(ValueError):
            build_diagnostic_summary(ENV, log=PURE_LOG, build_attempt=0, max_log_bytes=64)
        with self.assertRaises(ValueError):
            build_diagnostic_summary(ENV, log=PURE_LOG, build_attempt=1, max_log_bytes=0)
        with self.assertRaises(ValueError):
            build_diagnostic_summary(
                ENV, log=None, build_attempt=1, max_log_bytes=64, unavailable_reason="nope"
            )
        with self.assertRaises(ValueError):
            build_instrumentation_failure_summary(ENV, suite="nope")
        with self.assertRaises(ValueError):
            build_instrumentation_failure_summary(
                ENV, suite="android-existing", unavailable_reason="nope"
            )
        instrumentation = build_instrumentation_failure_summary(
            ENV, suite="android-existing", log=PURE_LOG
        )
        self.assertEqual(instrumentation["schema_version"], 3)
        self.assertEqual(instrumentation["category"], "dependency_resolution_http_429")
        unknown_instrumentation = build_instrumentation_failure_summary(
            ENV, suite="android-existing", log="hello"
        )
        self.assertEqual(unknown_instrumentation["category"], "unknown")
        self.assertEqual(
            set(instrumentation),
            {"schema_version", "run_id", "attempt", "sha", "suite", "category"},
        )


class CaptureTests(unittest.TestCase):
    def test_capture_success(self):
        status, output, reason = capture_command(
            [sys.executable, "-c", "print('hi')"], max_bytes=1000
        )
        self.assertEqual((status, reason), (0, None))
        self.assertIn(b"hi", output)

    def test_capture_exit_status(self):
        status, _, reason = capture_command(
            [sys.executable, "-c", "import sys; sys.exit(7)"], max_bytes=1000
        )
        self.assertEqual((status, reason), (7, None))

    def test_capture_overflow_truncates(self):
        status, output, reason = capture_command(
            [sys.executable, "-c", "import sys; sys.stdout.write('x' * 100)"], max_bytes=10
        )
        self.assertEqual(reason, "log_too_large")
        self.assertEqual(len(output), 10)

    def test_capture_invalid_limit(self):
        self.assertEqual(
            capture_command([sys.executable, "-c", "pass"], max_bytes=0),
            (2, b"", "invalid_limit"),
        )

    def test_capture_start_failure(self):
        status, _, reason = capture_command(["/nonexistent-kotoha-bin-xyz"], max_bytes=100)
        self.assertEqual((status, reason), (127, "command_start_failure"))


class RunBuildTests(unittest.TestCase):
    def test_success_writes_no_summary(self):
        with tempfile.TemporaryDirectory() as tmpdir:
            summary_path = Path(tmpdir) / "summary.json"
            status = run_build_command(
                ENV, [sys.executable, "-c", "print('ok')"],
                summary_output=summary_path, build_attempt=1, max_log_bytes=1000,
            )
            self.assertEqual(status, 0)
            self.assertFalse(summary_path.exists())

    def test_429_summary_holds_no_secrets(self):
        sentinel = "SENTINEL-SECRET-ABC-123"
        code = f"import sys; print({PURE_LOG!r}); print({sentinel!r}); sys.exit(3)"
        with tempfile.TemporaryDirectory() as tmpdir:
            summary_path = Path(tmpdir) / "summary.json"
            status = run_build_command(
                ENV, [sys.executable, "-c", code],
                summary_output=summary_path, build_attempt=2, max_log_bytes=1 << 20,
            )
            self.assertEqual(status, 3)
            report = json.loads(summary_path.read_text())
            self.assertEqual(report["schema_version"], 9)
            self.assertTrue(report["retryable_http_429"])
            self.assertEqual(report["availability"], "available")
            self.assertNotIn(sentinel, summary_path.read_bytes().decode())
            self.assertEqual(report["failure_class"], "dependency_resolution")

    def test_non429_failure_not_retryable(self):
        code = f"import sys; print({PLAIN_LOG!r}); sys.exit(5)"
        with tempfile.TemporaryDirectory() as tmpdir:
            summary_path = Path(tmpdir) / "summary.json"
            status = run_build_command(
                ENV, [sys.executable, "-c", code],
                summary_output=summary_path, build_attempt=1, max_log_bytes=1 << 20,
            )
            self.assertEqual(status, 5)
            report = json.loads(summary_path.read_text())
            self.assertFalse(report["retryable_http_429"])


class CliTests(unittest.TestCase):
    def _env(self) -> dict[str, str]:
        return {"PATH": os.environ.get("PATH", ""), **ENV}

    def _run_tool(self, *args: str) -> int:
        return subprocess.run(
            [sys.executable, "tools/android_gradle_429.py", *args],
            env=self._env(), capture_output=True, text=True,
        ).returncode

    def test_cli_default_exit_codes(self):
        with tempfile.TemporaryDirectory() as tmpdir:
            pure_log = Path(tmpdir) / "pure.log"
            pure_log.write_text(PURE_LOG)
            plain_log = Path(tmpdir) / "plain.log"
            plain_log.write_text(PLAIN_LOG)
            missing_log = Path(tmpdir) / "missing.log"
            self.assertEqual(self._run_tool(str(pure_log)), 0)
            self.assertEqual(self._run_tool(str(plain_log)), 1)
            self.assertEqual(self._run_tool(str(missing_log)), 2)

    def test_cli_retryable_summaries(self):
        with tempfile.TemporaryDirectory() as tmpdir:
            summary_path = Path(tmpdir) / "summary.json"
            summary_path.write_text(
                json.dumps(
                    build_diagnostic_summary(ENV, log=PURE_LOG, build_attempt=1, max_log_bytes=64)
                )
            )
            fresh = ("retryable", "--build-attempt", "1", str(summary_path))
            self.assertEqual(self._run_tool(*fresh), 0)
            stale = (
                "retryable", "--build-attempt", "1", "--min-mtime",
                str(int(time.time()) + 9999), str(summary_path),
            )
            self.assertEqual(self._run_tool(*stale), 1)
            wrong_attempt = ("retryable", "--build-attempt", "2", str(summary_path))
            self.assertEqual(self._run_tool(*wrong_attempt), 1)
            summary_path.write_text(
                json.dumps(
                    build_diagnostic_summary(
                        ENV, log=None, build_attempt=1, max_log_bytes=64,
                        unavailable_reason="log_too_large",
                    )
                )
            )
            self.assertEqual(self._run_tool(*fresh), 1)


class InstrumentationTests(unittest.TestCase):
    def _write_child_script(self, tmpdir: str, body: str) -> list[str]:
        script = Path(tmpdir) / "child.py"
        script.write_text(body)
        return [sys.executable, str(script)]

    def test_instrumentation_429_then_success(self):
        with tempfile.TemporaryDirectory() as tmpdir:
            counter = Path(tmpdir) / "counter.txt"
            counter.write_text("0")
            summary_path = Path(tmpdir) / "instrumentation.json"
            body = "\n".join(
                [
                    "from pathlib import Path",
                    f"attempt = int(Path({str(counter)!r}).read_text())",
                    f"Path({str(counter)!r}).write_text(str(attempt + 1))",
                    "import sys",
                    "if attempt == 0:",
                    f"    print({PURE_LOG!r})",
                    "    sys.exit(1)",
                    "sys.exit(0)",
                ]
            )
            status = run_instrumentation_with_429_retries(
                self._write_child_script(tmpdir, body), max_attempts=3,
                retry_backoff_seconds=0, max_log_bytes=1 << 20, env=ENV,
                suite="android-existing", summary_output=summary_path,
            )
            self.assertEqual(status, 0)
            self.assertEqual(counter.read_text(), "2")

    def test_instrumentation_plain_failure_runs_once(self):
        with tempfile.TemporaryDirectory() as tmpdir:
            counter = Path(tmpdir) / "counter.txt"
            counter.write_text("0")
            summary_path = Path(tmpdir) / "instrumentation.json"
            body = "\n".join(
                [
                    "from pathlib import Path",
                    f"attempt = int(Path({str(counter)!r}).read_text())",
                    f"Path({str(counter)!r}).write_text(str(attempt + 1))",
                    "import sys",
                    f"print({PLAIN_LOG!r})",
                    "sys.exit(4)",
                ]
            )
            status = run_instrumentation_with_429_retries(
                self._write_child_script(tmpdir, body), max_attempts=3,
                retry_backoff_seconds=0, max_log_bytes=1 << 20, env=ENV,
                suite="android-existing", summary_output=summary_path,
            )
            self.assertEqual(status, 4)
            self.assertEqual(counter.read_text(), "1")
            report = json.loads(summary_path.read_text())
            self.assertEqual(report["category"], "gradle_invocation_failed")

    def test_instrumentation_compile_category(self):
        with tempfile.TemporaryDirectory() as tmpdir:
            summary_path = Path(tmpdir) / "instrumentation.json"
            body = "\n".join(["import sys", f"print({COMPILE_LOG!r})", "sys.exit(1)"])
            status = run_instrumentation_with_429_retries(
                self._write_child_script(tmpdir, body), max_attempts=2,
                retry_backoff_seconds=0, max_log_bytes=1 << 20, env=ENV,
                suite="android-existing", summary_output=summary_path,
            )
            self.assertEqual(status, 1)
            report = json.loads(summary_path.read_text())
            self.assertEqual(report["category"], "compile_failed")

    def test_instrumentation_bad_config(self):
        self.assertEqual(
            run_instrumentation_with_429_retries(
                [], max_attempts=1, retry_backoff_seconds=0, max_log_bytes=10
            ),
            2,
        )
        self.assertEqual(
            run_instrumentation_with_429_retries(
                [sys.executable, "-c", "pass"], max_attempts=0,
                retry_backoff_seconds=0, max_log_bytes=10,
            ),
            2,
        )


if __name__ == "__main__":
    unittest.main()
