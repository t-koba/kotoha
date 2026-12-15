import json
import os
import subprocess
import sys
import unittest
from contextlib import redirect_stderr, redirect_stdout
from io import StringIO
from pathlib import Path
from tempfile import TemporaryDirectory
from textwrap import dedent
from unittest.mock import patch

from tools.android_gradle_429 import (
    _DIAGNOSTIC_REFERENCE_KINDS_ALLOWED,
    _INSTRUMENTATION_CATEGORIES,
    _INSTRUMENTATION_SUITES,
    _classify_instrumentation_category,
    _read_bounded_log,
    build_diagnostic_summary,
    build_instrumentation_failure_summary,
    capture_command,
    classify_build_failure,
    _retryable_main,
    classify_dependency_resolution_429,
    is_dependency_resolution_429,
    main,
    run_build_command,
    run_instrumentation_with_429_retries,
)
from tools.test_ci_summary import ROOT, VALID_ENV, WORKFLOW, _step_block_by_id


PURE_429 = """> Task :app:connectedDebugAndroidTest FAILED
FAILURE: Build failed with an exception.

* What went wrong:
Execution failed for task ':app:connectedDebugAndroidTest'.
> Could not resolve all files for configuration ':app:_internal-unified-test-platform-android-test-plugin-host-additional-test-output'.
   > Could not resolve com.google.protobuf:protobuf-java:4.28.3.
     Required by:
         project ':app' > com.android.tools.utp:android-test-plugin-host-additional-test-output:32.1.0
       > Could not resolve com.google.protobuf:protobuf-java:4.28.3.
         > Could not get resource 'https://repo.maven.apache.org/maven2/com/google/protobuf/protobuf-java/4.28.3/protobuf-java-4.28.3.pom'.
            > Could not GET 'https://repo.maven.apache.org/maven2/com/google/protobuf/protobuf-java/4.28.3/protobuf-java-4.28.3.pom'. Received status code 429 from server: Too Many Requests
> There are 8 more failures with identical causes.
BUILD FAILED in 37s
"""


GRADLE_TRY_FOOTER = """* Try:
> Run with --stacktrace option to get the stack trace.
> Run with --info or --debug option to get more log output.
> Run with --scan to get full insights.
> Get more help at https://help.gradle.org.
"""


class AndroidGradle429Tests(unittest.TestCase):
    def test_pure_dependency_resolution_429_is_retryable(self):
        self.assertTrue(is_dependency_resolution_429(PURE_429))
        self.assertEqual(
            classify_dependency_resolution_429(PURE_429),
            (True, "dependency_resolution_http_429"),
        )

    def test_cli_reports_only_a_fixed_reason_for_refusal(self):
        mixed = PURE_429 + "\nERROR: unrelated diagnostic\n"
        with TemporaryDirectory() as directory:
            path = Path(directory) / "gradle.log"
            path.write_text(mixed, encoding="utf-8")
            output = StringIO()
            with redirect_stdout(output):
                result = main(["android_gradle_429.py", str(path)])
        self.assertEqual(result, 1)
        self.assertEqual(
            output.getvalue(), "android_gradle_429: independent_failure_marker\n"
        )
        self.assertNotIn("unrelated diagnostic", output.getvalue())

    def test_cli_reports_fixed_log_read_failure_without_path(self):
        with TemporaryDirectory() as directory:
            path = Path(directory) / "missing.log"
            output = StringIO()
            error = StringIO()
            with redirect_stdout(output), redirect_stderr(error):
                result = main(["android_gradle_429.py", str(path)])
        self.assertEqual(result, 2)
        self.assertEqual(output.getvalue(), "")
        self.assertEqual(error.getvalue(), "android_gradle_429: log_read_failure\n")

    def test_truncated_429_leaf_without_build_failure_summary_is_not_retryable(self):
        leaf = "Received status code 429 from server: Too Many Requests"
        truncated = PURE_429[: PURE_429.index(leaf) + len(leaf)]
        self.assertTrue(truncated.endswith(leaf))
        self.assertFalse(is_dependency_resolution_429(truncated))

    def test_incomplete_build_failure_summary_is_not_retryable(self):
        for summary in ("BUILD FAILED", "BUILD FAILED in 37", "BUILD SUCCESSFUL in 37s"):
            with self.subTest(summary=summary):
                log = PURE_429.replace("BUILD FAILED in 37s", summary)
                self.assertFalse(is_dependency_resolution_429(log))

    def test_standard_gradle_try_footer_is_not_mistaken_for_a_failure(self):
        log = PURE_429.replace(
            "BUILD FAILED in 37s", GRADLE_TRY_FOOTER + "BUILD FAILED in 37s"
        )
        self.assertTrue(is_dependency_resolution_429(log))

    def test_gradle_9_3_1_deprecation_notice_requires_an_exact_trailing_footer(self):
        notice = (
            "Deprecated Gradle features were used in this build, making it incompatible with Gradle 10.",
            "You can use '--warning-mode all' to show the individual deprecation warnings "
            "and determine if they come from your own scripts or plugins.",
            "For more on this, please refer to https://docs.gradle.org/9.3.1/userguide/"
            "command_line_interface.html#sec:command_line_warnings in the Gradle documentation.",
        )
        summary = "BUILD FAILED in 37s"
        suggestions = GRADLE_TRY_FOOTER.splitlines()
        try_header, run, *_, help_suggestion = suggestions

        def log(lines, build_failure=summary):
            return PURE_429.replace(summary, "\n".join([*lines, build_failure]))

        footer = [*suggestions, "", "\n\n".join(notice), ""]
        self.assertTrue(is_dependency_resolution_429(log(footer)))
        for name, lines in (
            ("partial", [*suggestions, *notice[:-1]]),
            ("altered", [*suggestions, *notice[:-1], notice[-1].replace("9.3.1", "9.3.2")]),
            ("reordered", [*suggestions, *reversed(notice)]),
            ("duplicated", [*suggestions, *notice, *notice]),
            ("interleaved suggestion", [*suggestions, notice[0], run, *notice[1:]]),
            ("suggestion after notice", [*footer, run]),
            ("unknown line before notice", [*suggestions, "Unrecognized notice.", *notice]),
            ("unknown line after notice", [*footer, "Unrecognized notice."]),
            ("no Try section", notice),
            ("notice before Try section", [*notice, *suggestions]),
            ("no Run suggestion", [try_header, help_suggestion, *notice]),
        ):
            with self.subTest(name=name):
                self.assertFalse(is_dependency_resolution_429(log(lines)))
        self.assertFalse(is_dependency_resolution_429(log(footer, "BUILD FAILED")))

    def test_gradle_welcome_error_highlight_is_informational(self):
        banner = """Welcome to Gradle 9.3.1!
Here are the highlights of this release:
 - Test reporting improvements
 - Error and warning improvements
 - Build authoring improvements
"""
        self.assertTrue(is_dependency_resolution_429(banner + PURE_429))

    def test_independent_error_marker_still_blocks_retry(self):
        mixed = PURE_429.replace(
            "BUILD FAILED in 37s", "ERROR: unrelated diagnostic\n"
            "BUILD FAILED in 37s",
        )
        self.assertFalse(is_dependency_resolution_429(mixed))

    def test_varying_gradle_suggestion_is_accepted(self):
        footer = """* Try:
> Run with --full-stacktrace option to get the complete stack trace.
"""
        log = PURE_429.replace("BUILD FAILED in 37s", footer + "BUILD FAILED in 37s")
        self.assertTrue(is_dependency_resolution_429(log))

    def test_unrecognized_try_footer_fails_closed(self):
        footer = """* Try:
> Run with --stacktrace option to get the stack trace.
> See unsupported diagnostic output.
"""
        log = PURE_429.replace("BUILD FAILED in 37s", footer + "BUILD FAILED in 37s")
        self.assertFalse(is_dependency_resolution_429(log))

    def test_pure_apk_build_dependency_429_is_retryable(self):
        build_failure = PURE_429.replace("connectedDebugAndroidTest", "assembleDebug")
        self.assertTrue(is_dependency_resolution_429(build_failure))

    def test_mixed_instrumentation_failure_is_not_retryable(self):
        mixed = PURE_429.replace(
            "BUILD FAILED in 37s",
            "MainActivityPrivacyTest > secureFlag FAILED\nBUILD FAILED in 37s",
        )
        self.assertFalse(is_dependency_resolution_429(mixed))

    def test_mixed_instrumentation_failure_before_try_footer_is_not_retryable(self):
        mixed = PURE_429.replace(
            "BUILD FAILED in 37s",
            "MainActivityPrivacyTest > secureFlag FAILED\n"
            + GRADLE_TRY_FOOTER
            + "BUILD FAILED in 37s",
        )
        self.assertFalse(is_dependency_resolution_429(mixed))

    def test_non_rate_limit_task_failure_is_not_retryable(self):
        mixed = PURE_429.replace(
            "BUILD FAILED in 37s",
            "e: MainActivity.kt:10: unresolved reference\n"
            "> Task :app:compileDebugKotlin FAILED\nBUILD FAILED in 37s",
        )
        self.assertFalse(is_dependency_resolution_429(mixed))

    def test_other_http_status_is_not_retryable(self):
        mixed = PURE_429.replace(
            "Received status code 429 from server: Too Many Requests",
            "Received status code 404 from server: Not Found",
        )
        self.assertFalse(is_dependency_resolution_429(mixed))

    def test_assertion_error_marker_is_not_retryable(self):
        mixed = PURE_429 + "\njava.lang.AssertionError: secure flag was not asserted\n"
        self.assertFalse(is_dependency_resolution_429(mixed))

    def test_ordinary_gradle_failure_is_not_retryable(self):
        ordinary = """\
> Task :app:connectedDebugAndroidTest FAILED
FAILURE: Build failed with an exception.

* What went wrong:
Execution failed for task ':app:connectedDebugAndroidTest'.
> Instrumentation test failed.
BUILD FAILED in 1s
"""
        self.assertFalse(is_dependency_resolution_429(ordinary))

    def test_unclassified_gradle_cause_is_not_retryable(self):
        mixed = PURE_429.replace(
            "> There are 8 more failures with identical causes.",
            "> Could not find unrelated-module:1.0.\n"
            "> There are 8 more failures with identical causes.",
        )
        self.assertFalse(is_dependency_resolution_429(mixed))

    def test_duplicate_failure_summary_is_not_retryable(self):
        self.assertFalse(is_dependency_resolution_429(PURE_429 + "* What went wrong:\n"))

    def test_summary_banner_and_task_marker_order_is_strict(self):
        marker = "> Task :app:connectedDebugAndroidTest FAILED\n"
        banner = "FAILURE: Build failed with an exception.\n"
        malformed = {
            "duplicate banner": PURE_429 + banner,
            "banner after build footer": PURE_429.replace(banner, "") + banner,
            "task marker after banner": PURE_429.replace(marker + banner, banner + marker),
        }
        for name, log in malformed.items():
            with self.subTest(name=name):
                self.assertEqual(
                    classify_dependency_resolution_429(log),
                    (False, "invalid_failure_summary"),
                )
                self.assertEqual(
                    classify_build_failure(log),
                    ("unknown", "task_summary_malformed"),
                )

    def test_valid_429_without_generic_banner_remains_retryable(self):
        banner = "FAILURE: Build failed with an exception.\n"
        log = PURE_429.replace(banner, "", 1)
        self.assertTrue(is_dependency_resolution_429(log))
        self.assertEqual(
            classify_build_failure(log),
            ("dependency_resolution", "dependency_error_tree"),
        )

    def test_retryable_rejects_stale_sidecar_from_before_attempt(self):
        # A valid retryable report written before this attempt started must
        # not authorize a retry for the current attempt (stale evidence).
        report = build_diagnostic_summary(VALID_ENV, log=PURE_429, build_attempt=1)
        self.assertTrue(report["retryable_http_429"])
        with TemporaryDirectory() as directory:
            summary = Path(directory) / "attempt-1.json"
            summary.write_text(json.dumps(report, sort_keys=True), encoding="utf-8")
            stale = int(summary.stat().st_mtime) - 10
            os.utime(summary, (stale, stale))
            with patch.dict(os.environ, VALID_ENV, clear=True):
                self.assertEqual(
                    _retryable_main(
                        ["--build-attempt", "1", "--min-mtime", str(stale + 5), str(summary)]
                    ),
                    1,
                )
                self.assertEqual(
                    _retryable_main(
                        ["--build-attempt", "1", "--min-mtime", str(stale), str(summary)]
                    ),
                    0,
                )

    def test_timestamped_gradle_output_is_retryable(self):
        timestamped = "\n".join(
            f"2026-12-01T05:19:15.7566758Z {line}" for line in PURE_429.splitlines()
        )
        self.assertTrue(is_dependency_resolution_429(timestamped))


    def test_known_build_failure_classes_keep_their_bases(self):
        for task, failure_class in (
            (":app:compileDebugKotlin", "compile_task"),
            (":app:processDebugResources", "resource_task"),
            (":app:packageDebug", "packaging_task"),
        ):
            with self.subTest(failure_class=failure_class):
                log = (
                    f"> Task {task} FAILED\n"
                    "* What went wrong:\n"
                    f"Execution failed for task '{task}'.\n"
                    "> Compilation or build step failed.\n"
                    "BUILD FAILED in 5s\n"
                )
                self.assertEqual(classify_build_failure(log), (failure_class, "failed_task_family"))

    def test_project_configuration_failures_have_fixed_classification(self):
        private_project = "SYNTHETIC_PRIVATE_PATH"
        private_detail = "SECRET_SENTINEL"
        accepted_causes = (
            f"A problem occurred configuring project '{private_project}'.",
            f"A problem occurred configuring root project '{private_project}'.",
            f"A problem occurred evaluating project '{private_project}'.",
            f"A problem occurred evaluating root project '{private_project}'.",
        )
        banner = "FAILURE: Build failed with an exception.\n"
        header = "* What went wrong:\n"
        footer = "BUILD FAILED in 5s\n"
        try_footer = (
            "* Try:\n"
            "> Run with --stacktrace option to get the stack trace.\n"
        )
        for cause in accepted_causes:
            with self.subTest(cause=cause):
                variants = (
                    banner + "\n" + header + cause + "\n" + footer,
                    header + cause + "\n" + footer,
                    banner + "\n" + header + cause + "\n" + try_footer + footer,
                    header + cause + "\n" + f"> detail {private_detail}\n" + footer,
                )
                for log in variants:
                    with self.subTest(log=log):
                        self.assertEqual(
                            classify_build_failure(log),
                            ("project_configuration", "configuration_error_tree"),
                        )
                        # Taskless configuration output never retries as a 429.
                        self.assertFalse(is_dependency_resolution_429(log))
                        self.assertFalse(classify_dependency_resolution_429(log)[0])
                        summary = build_diagnostic_summary(
                            VALID_ENV, log=log, build_attempt=1
                        )
                        encoded = json.dumps(summary, sort_keys=True)
                        self.assertEqual(summary["failure_class"], "project_configuration")
                        self.assertEqual(
                            summary["classification_basis"], "configuration_error_tree"
                        )
                        self.assertEqual(summary["availability"], "available")
                        self.assertIsNone(summary["reason"])
                        self.assertIs(summary["retryable_http_429"], False)
                        for value in (private_project, private_detail, cause, "A problem occurred"):
                            self.assertNotIn(value, encoded)

    def test_project_configuration_where_block_and_nested_cause_are_accepted_and_redacted(self):
        private_project = "SYNTHETIC_PRIVATE_PATH"
        private_location = "SYNTHETIC_PRIVATE_PATH/build.gradle"
        private_detail = "SECRET_SENTINEL_DETAIL"
        canonical = f"A problem occurred configuring project '{private_project}'."
        banner = "FAILURE: Build failed with an exception.\n"
        header = "* What went wrong:\n"
        footer = "BUILD FAILED in 5s\n"
        where_details = (
            "Build file '/SYNTHETIC_PRIVATE_PATH/build.gradle' line: 7",
            "Settings file '/SYNTHETIC_PRIVATE_PATH/settings.gradle' line: 8",
            "Script '/SYNTHETIC_PRIVATE_PATH/script.gradle' line: 9, column: 3",
            "Init script '/SYNTHETIC_PRIVATE_PATH/init.gradle' line: 1",
            "Initialization script '/SYNTHETIC_PRIVATE_PATH/init.gradle' line: 2",
        )
        where = "* Where:\n" + where_details[0] + "\n"
        try_footer = (
            "* Try:\n"
            "> Run with --stacktrace option to get the stack trace.\n"
        )
        nested = f"> detail {private_detail}\n"
        second_nested = "> further synthetic context\n"
        accepted = (
            banner + "\n" + header + canonical + "\n" + footer,
            header + canonical + "\n" + footer,
            banner + "\n" + where + header + canonical + "\n" + footer,
            where + header + canonical + "\n" + footer,
            banner + "\n" + where + header + canonical + "\n" + nested + footer,
            header + canonical + "\n" + nested + footer,
            header + canonical + "\n" + nested + second_nested + footer,
            banner + "\n" + where + header + canonical + "\n" + nested + try_footer + footer,
            banner + "\n" + where + header + canonical + "\n" + try_footer + footer,
        ) + tuple(
            banner
            + "\n* Where:\n"
            + detail
            + "\n"
            + header
            + canonical
            + "\n"
            + footer
            for detail in where_details[1:]
        )
        for log in accepted:
            with self.subTest(log=log):
                self.assertEqual(
                    classify_build_failure(log),
                    ("project_configuration", "configuration_error_tree"),
                )
                self.assertFalse(is_dependency_resolution_429(log))
                self.assertFalse(classify_dependency_resolution_429(log)[0])
                summary = build_diagnostic_summary(
                    VALID_ENV, log=log, build_attempt=1
                )
                encoded = json.dumps(summary, sort_keys=True)
                self.assertEqual(summary["failure_class"], "project_configuration")
                self.assertEqual(
                    summary["classification_basis"], "configuration_error_tree"
                )
                self.assertEqual(summary["availability"], "available")
                self.assertIsNone(summary["reason"])
                self.assertIs(summary["retryable_http_429"], False)
                for value in (
                    private_project,
                    private_location,
                    private_detail,
                    canonical,
                    "A problem occurred",
                    "Build file",
                    "* Where:",
                    *where_details,
                ):
                    self.assertNotIn(value, encoded)

    def test_project_configuration_malformed_where_and_bare_causes_remain_unknown(self):
        header = "* What went wrong:\n"
        footer = "BUILD FAILED in 5s\n"
        canonical = "A problem occurred configuring project ':app'.\n"
        banner = "FAILURE: Build failed with an exception.\n"
        where = "* Where:\nBuild file '/tmp/build.gradle' line: 1\n"
        cases = (
            (
                "duplicate where",
                banner + where + where + header + canonical + footer,
            ),
            (
                "empty where details",
                banner + "* Where:\n\n" + header + canonical + footer,
            ),
            (
                "unrelated compiler failure in where",
                banner
                + "* Where:\nCompilation failed; see the compiler error output for details.\n"
                + header
                + canonical
                + footer,
            ),
            (
                "location plus unrelated text in where",
                banner
                + where
                + "Compilation failed; see the compiler error output for details.\n"
                + header
                + canonical
                + footer,
            ),
            (
                "empty where details without banner",
                "* Where:\n\n" + header + canonical + footer,
            ),
            (
                "malformed where header",
                banner + "* Where\nBuild file '/tmp/build.gradle' line: 1\n"
                + header
                + canonical
                + footer,
            ),
            (
                "where after cause",
                banner + header + canonical + where + footer,
            ),
            (
                "where after build",
                banner + header + canonical + footer + where,
            ),
            (
                "where before banner",
                where + banner + header + canonical + footer,
            ),
            (
                "duplicate where without banner",
                where + where + header + canonical + footer,
            ),
            (
                "unrelated bare line after canonical",
                header + canonical + "unrelated bare line\n" + footer,
            ),
            ("empty Try", header + canonical + "* Try:\n\n" + footer),
            (
                "conflicting second canonical after Try suggestions",
                header
                + canonical
                + GRADLE_TRY_FOOTER
                + "A problem occurred evaluating project ':other'.\n"
                + footer,
            ),
            (
                "conflicting second canonical",
                header
                + canonical
                + "A problem occurred evaluating project ':other'.\n"
                + footer,
            ),
            (
                "empty nested detail",
                header + canonical + "> \n" + footer,
            ),
            (
                "bare greater without space",
                header + canonical + ">bare detail\n" + footer,
            ),
            (
                "required by without nesting",
                header + canonical + "Required by:\n" + footer,
            ),
            (
                "unrelated first line with where",
                banner + where + header + "> Unrelated synthetic cause.\n" + footer,
            ),
        )
        for name, log in cases:
            with self.subTest(case=name):
                self.assertEqual(
                    classify_build_failure(log), ("unknown", "no_failed_task_marker")
                )
                self.assertFalse(is_dependency_resolution_429(log))
                summary = build_diagnostic_summary(
                    VALID_ENV, log=log, build_attempt=1
                )
                encoded = json.dumps(summary, sort_keys=True)
                self.assertEqual(summary["failure_class"], "unknown")
                self.assertEqual(
                    summary["classification_basis"], "no_failed_task_marker"
                )
                self.assertEqual(summary["reason"], "unclassified_failure")
                self.assertIs(summary["retryable_http_429"], False)
                for value in (
                    ":app",
                    ":other",
                    "A problem occurred",
                    "SYNTHETIC",
                    "Build file",
                    "Settings file",
                    "Script",
                    "Init script",
                    "Initialization script",
                    "Compilation failed",
                    "compiler error output",
                ):
                    self.assertNotIn(value, encoded)

    def test_taskless_unrelated_and_malformed_output_remains_unknown(self):
        header = "* What went wrong:\n"
        footer = "BUILD FAILED in 5s\n"
        canonical = "A problem occurred configuring project ':app'.\n"
        banner = "FAILURE: Build failed with an exception.\n"
        cases = (
            ("empty", "", "no_failure_summary"),
            ("banner only", banner, "no_failed_task_marker"),
            (
                "truncated missing build",
                header + canonical,
                "no_failed_task_marker",
            ),
            (
                "duplicate section",
                header + header + canonical + footer,
                "no_failed_task_marker",
            ),
            (
                "duplicate build",
                header + canonical + footer + footer,
                "no_failed_task_marker",
            ),
            (
                "unrecognized cause",
                header + "> Unrecognized synthetic cause.\n" + footer,
                "no_failed_task_marker",
            ),
            (
                "execution without task marker",
                header + "Execution failed for task ':app:foo'.\n> Detail.\n" + footer,
                "no_failed_task_marker",
            ),
            (
                "banner after section",
                header + canonical + banner + footer,
                "no_failed_task_marker",
            ),
            (
                "duplicate failure banner",
                banner + banner + header + canonical + footer,
                "no_failed_task_marker",
            ),
            (
                "duplicate try footer",
                header + canonical + "* Try:\n* Try:\n" + footer,
                "no_failed_task_marker",
            ),
            (
                "try after build",
                header + canonical + footer + "* Try:\n",
                "no_failed_task_marker",
            ),
        )
        for name, log, basis in cases:
            with self.subTest(case=name):
                self.assertEqual(classify_build_failure(log), ("unknown", basis))
                self.assertFalse(is_dependency_resolution_429(log))
                summary = build_diagnostic_summary(
                    VALID_ENV, log=log, build_attempt=1
                )
                encoded = json.dumps(summary, sort_keys=True)
                self.assertEqual(summary["failure_class"], "unknown")
                self.assertEqual(summary["classification_basis"], basis)
                self.assertEqual(summary["reason"], "unclassified_failure")
                self.assertIs(summary["retryable_http_429"], False)
                for value in (":app", "A problem occurred", "SYNTHETIC"):
                    self.assertNotIn(value, encoded)
        # A canonical configuration cause with a failed-task marker is not taskless.
        tasked = (
            "> Task :app:compileDebugKotlin FAILED\n"
            + header
            + canonical
            + footer
        )
        self.assertEqual(
            classify_build_failure(tasked), ("unknown", "task_summary_malformed")
        )
        self.assertFalse(is_dependency_resolution_429(tasked))

    def test_diagnostic_family_distinguishes_structures_without_leakage(self):
        private_task = ":app:SYNTHETIC_PRIVATE_TASK_SENTINEL"
        private_project = "SYNTHETIC_PRIVATE_PROJECT_SENTINEL"
        private_path = "SYNTHETIC_PRIVATE_PATH_SENTINEL/build.gradle"
        private_url = "https://example.invalid/SYNTHETIC_PRIVATE_URL_SENTINEL"
        private_detail = "SECRET_SENTINEL_DETAIL"
        header = "* What went wrong:\n"
        footer = "BUILD FAILED in 5s\n"
        banner = "FAILURE: Build failed with an exception.\n"
        canonical = f"A problem occurred configuring project '{private_project}'.\n"
        execution = f"Execution failed for task '{private_task}'.\n"
        allowed = {
            "recognized_failure",
            "no_failure_marker",
            "taskless_configuration_like",
            "taskless_execution_marker",
            "taskless_generic_summary",
            "unrecognized_taskful_summary",
            "unavailable_capture",
            "taskless_kotlin_compile_hint",
            "taskless_java_compile_hint",
            "taskless_flutter_compile_hint",
            "taskless_resource_hint",
            "taskless_packaging_hint",
        }
        recognized = (
            PURE_429,
            (
                f"> Task :app:compileDebugKotlin FAILED\n"
                f"{banner}* What went wrong:\n"
                f"Execution failed for task ':app:compileDebugKotlin'.\n"
                f"> e: {private_detail}\n{footer}"
            ),
            f"{banner}{header}{canonical}{footer}",
        )
        for log in recognized:
            with self.subTest(log=log[:40]):
                summary = build_diagnostic_summary(VALID_ENV, log=log, build_attempt=1)
                self.assertEqual(summary["schema_version"], 8)
                self.assertEqual(summary["diagnostic_family"], "recognized_failure")
                self.assertNotEqual(summary["failure_class"], "unknown")
                self.assertIsNone(summary["reason"])
                encoded = json.dumps(summary, sort_keys=True)
                for value in (private_task, private_project, private_path, private_url, private_detail):
                    self.assertNotIn(value, encoded)
        # PURE 429 stays the only retryable recognized case.
        self.assertTrue(build_diagnostic_summary(VALID_ENV, log=PURE_429, build_attempt=1)["retryable_http_429"])
        for log in recognized[1:]:
            self.assertFalse(build_diagnostic_summary(VALID_ENV, log=log, build_attempt=1)["retryable_http_429"])
        cases = (
            ("empty", "", "no_failure_marker"),
            ("unstructured 429 detail", f"> Task {private_task} UP-TO-DATE\n> Could not GET '{private_url}'.\n", "no_failure_marker"),
            ("truncated no marker", "SYNTHETIC truncated without markers", "no_failure_marker"),
            ("taskless config malformed", f"{header}{canonical}unrelated bare line\n{footer}", "taskless_generic_summary"),
            ("truncated taskless config", f"{header}{canonical}", "taskless_configuration_like"),
            ("conflicting taskless config", f"{header}{canonical}{canonical}{footer}", "taskless_generic_summary"),
            ("conflicting config plus execution", f"{header}{canonical}{execution}{footer}", "taskless_generic_summary"),
            ("malformed taskless config", f"{banner}* Where:\n{header}{canonical}unrelated bare line\n{footer}", "taskless_generic_summary"),
            ("config text outside cause", f"{header}> Other cause.\n{canonical}{footer}", "taskless_generic_summary"),
            ("duplicate cause section", f"{header}{canonical}{header}{canonical}{footer}", "taskless_generic_summary"),
            ("taskless execution", f"{header}{execution}> detail {private_detail}\n{footer}", "taskless_execution_marker"),
            ("malformed taskless execution", f"{header}{execution.replace('.', '')}> detail\n{footer}", "taskless_execution_marker"),
            ("truncated taskless execution", f"{header}{execution}", "taskless_execution_marker"),
            ("generic banner only", banner, "taskless_generic_summary"),
            ("generic unrecognized cause", f"{header}> Unrecognized {private_detail} cause.\n{footer}", "taskless_generic_summary"),
            ("generic truncated", f"{header}> Unrecognized cause.\n", "taskless_generic_summary"),
            ("taskful truncated", PURE_429.split("BUILD FAILED in")[0], "unrecognized_taskful_summary"),
            ("taskful conflicting", f"> Task :app:compileDebugKotlin FAILED\n{PURE_429}", "unrecognized_taskful_summary"),
            ("taskful malformed marker", f"> Task FAILED\n{header}{canonical}{footer}", "unrecognized_taskful_summary"),
            ("taskful mismatch", PURE_429.replace(":app:connectedDebugAndroidTest", private_task, 1), "unrecognized_taskful_summary"),
        )
        for name, log, family in cases:
            with self.subTest(case=name):
                summary = build_diagnostic_summary(VALID_ENV, log=log, build_attempt=1)
                encoded = json.dumps(summary, sort_keys=True)
                self.assertEqual(summary["schema_version"], 8)
                self.assertEqual(summary["diagnostic_family"], family)
                self.assertIn(family, allowed)
                self.assertEqual(summary["failure_class"], "unknown")
                self.assertEqual(summary["reason"], "unclassified_failure")
                self.assertIs(summary["retryable_http_429"], False)
                self.assertFalse(is_dependency_resolution_429(log))
                for value in (private_task, private_project, private_path, private_url, private_detail, "A problem occurred", "Execution failed"):
                    self.assertNotIn(value, encoded)
        # Unavailable capture never forwards raw output or identifiers.
        summary = build_diagnostic_summary(
            VALID_ENV, log=None, build_attempt=1, unavailable_reason="log_too_large",
            normalized_exit_status=None,
        )
        self.assertEqual(summary["schema_version"], 8)
        self.assertEqual(summary["diagnostic_family"], "unavailable_capture")
        self.assertIn(summary["diagnostic_family"], allowed)
        self.assertEqual(summary["failure_class"], "unknown")
        self.assertEqual(summary["classification_basis"], "unavailable")
        self.assertIs(summary["retryable_http_429"], False)
        encoded = json.dumps(summary, sort_keys=True)
        for value in (private_task, private_project, private_path, private_url, private_detail):
            self.assertNotIn(value, encoded)


    def test_taskless_execution_hints_require_complete_allowlisted_summaries(self):
        banner = "FAILURE: Build failed with an exception.\n\n"
        header = "* What went wrong:\n"
        detail = "> Synthetic detail SECRET_SENTINEL\n"
        footer = "BUILD FAILED in 5s\n"
        try_footer = "* Try:\n> Run with --stacktrace option to get the stack trace.\n"
        cases = (
            (":app:compileDebugKotlin", "taskless_kotlin_compile_hint", False, False),
            (
                ":app:compileReleaseJavaWithJavac",
                "taskless_java_compile_hint",
                True,
                False,
            ),
            (
                ":app:compileFlutterBuildProfile",
                "taskless_flutter_compile_hint",
                False,
                True,
            ),
            (":app:processDebugResources", "taskless_resource_hint", True, True),
            (":app:packageDebug", "taskless_packaging_hint", False, True),
        )
        for task, family, with_banner, with_try in cases:
            with self.subTest(task_family=family):
                log = (
                    (banner if with_banner else "")
                    + header
                    + f"Execution failed for task '{task}'.\n"
                    + detail
                    + (try_footer if with_try else "")
                    + footer
                    + "Gradle task assembleDebug failed with exit code 1\n"
                )
                report = build_diagnostic_summary(VALID_ENV, log=log, build_attempt=1)
                encoded = json.dumps(report, sort_keys=True)
                self.assertEqual(report["schema_version"], 8)
                self.assertEqual(report["diagnostic_family"], family)
                self.assertEqual(report["failure_class"], "unknown")
                self.assertEqual(report["classification_basis"], "no_failed_task_marker")
                self.assertEqual(report["reason"], "unclassified_failure")
                self.assertIs(report["retryable_http_429"], False)
                self.assertFalse(is_dependency_resolution_429(log))
                for value in (task, "SECRET_SENTINEL", "assembleDebug", "Execution failed"):
                    self.assertNotIn(value, encoded)

        malformed_logs = (
            header + "Execution failed for task ':app:compileDebugKotlin'.\n" + detail,
            header
            + "Execution failed for task ':app:compileDebugKotlin'.\n"
            + "Execution failed for task ':app:processDebugResources'.\n"
            + detail
            + footer,
            header
            + "Execution failed for task ':app:compileDebugKotlin'\n"
            + detail
            + footer,
            header
            + "* Try:\n> Run with --stacktrace option to get the stack trace.\n"
            + "Execution failed for task ':app:compileDebugKotlin'.\n"
            + detail
            + footer,
            header
            + "Execution failed for task ':app:compileDebugKotlin'.\n"
            + detail
            + "* Try:\n> Unsupported suggestion SECRET_SENTINEL\n"
            + footer,
            "* Where:\nBuild file 'SYNTHETIC_PATH' line: 1\n"
            + header
            + "Execution failed for task ':app:compileDebugKotlin'.\n"
            + detail
            + footer,
            header
            + "Execution failed for task ':app:unrecognizedPrivateTask'.\n"
            + detail
            + footer,
            header
            + "Execution failed for task ':app:compileDebugKotlin'.\n"
            + detail
            + footer
            + "FAILURE: conflicting summary\n",
        )
        for log in malformed_logs:
            with self.subTest(log=log[:80]):
                report = build_diagnostic_summary(VALID_ENV, log=log, build_attempt=1)
                encoded = json.dumps(report, sort_keys=True)
                self.assertNotIn(
                    report["diagnostic_family"],
                    {
                        "taskless_kotlin_compile_hint",
                        "taskless_java_compile_hint",
                        "taskless_flutter_compile_hint",
                        "taskless_resource_hint",
                        "taskless_packaging_hint",
                    },
                )
                self.assertEqual(report["failure_class"], "unknown")
                self.assertIs(report["retryable_http_429"], False)
                self.assertFalse(is_dependency_resolution_429(log))
                self.assertNotIn("SECRET_SENTINEL", encoded)
                self.assertNotIn("SYNTHETIC_PATH", encoded)

        taskful_conflict = (
            "> Task :app:compileDebugKotlin FAILED\n"
            + header
            + "Execution failed for task ':app:processDebugResources'.\n"
            + detail
            + footer
        )
        report = build_diagnostic_summary(VALID_ENV, log=taskful_conflict, build_attempt=1)
        self.assertEqual(report["diagnostic_family"], "unrecognized_taskful_summary")
        self.assertEqual(report["failure_class"], "unknown")
        self.assertIs(report["retryable_http_429"], False)

    def test_structural_unknowns_have_only_fixed_diagnostic_fields(self):
        task = ":app:syntheticPrivateTask"
        failed_task = f"> Task {task} FAILED\n"
        header = "* What went wrong:\n"
        execution = f"Execution failed for task '{task}'.\n"
        detail = (
            "> Could not GET 'https://example.invalid/SYNTHETIC_PRIVATE_PATH/SECRET_SENTINEL'. "
            "Received status code 429 from server: Too Many Requests\n"
        )
        footer = "BUILD FAILED in 5s\n"
        summary = failed_task + header + execution + detail + footer
        no_summary = "no_failure_summary"
        no_task = "no_failed_task_marker"
        malformed_task = "malformed_task_marker"
        conflicting_tasks = "conflicting_task_markers"
        bad_task_marker = "> Task FAILED\n"
        malformed = "task_summary_malformed"
        mismatch = "failed_task_marker_mismatch"
        bad_execution = execution.replace(".\n", "\n")
        try_header = "* Try:\n"
        dependency_marker = PURE_429.splitlines(keepends=True)[0]
        dependency_summary = PURE_429.removeprefix(dependency_marker)
        dependency_footer = "BUILD FAILED in 37s\n"
        no_marker = "no_failure_marker"
        taskless_generic = "taskless_generic_summary"
        taskless_execution = "taskless_execution_marker"
        taskful_unknown = "unrecognized_taskful_summary"
        for case, log, basis, family in (
            ("empty", "", no_summary, no_marker),
            ("unstructured output with 429", f"> Task {task} UP-TO-DATE\n{detail}", no_summary, no_marker),
            ("banner only", "FAILURE: Build failed with an exception.\n", no_task, taskless_generic),
            ("failed task only", f"2026-12-01T00:00:00Z \x1b[31m{failed_task.rstrip()}\x1b[0m\n", malformed, taskful_unknown),
            ("malformed task marker only", bad_task_marker, malformed_task, taskful_unknown),
            ("malformed header only", "* What went wrong\n", no_task, taskless_generic),
            ("malformed build footer only", "BUILD FAILED in 5\n", no_task, taskless_generic),
            ("missing build footer with 429", PURE_429.split("BUILD FAILED in")[0], malformed, taskful_unknown),
            ("missing section header", summary.replace(header, ""), malformed, taskful_unknown),
            ("missing execution", summary.replace(execution, ""), malformed, taskful_unknown),
            ("malformed execution", summary.replace(execution, bad_execution), malformed, taskful_unknown),
            ("extra malformed execution", summary.replace(execution, execution + bad_execution), malformed, taskful_unknown),
            ("duplicate execution", summary.replace(execution, execution * 2), malformed, taskful_unknown),
            ("execution after build footer", summary + execution, malformed, taskful_unknown),
            ("execution before header", failed_task + execution + header + detail + footer, malformed, taskful_unknown),
            ("detail before execution", failed_task + header + detail + execution + footer, malformed, taskful_unknown),
            ("build footer before header", footer + summary.removesuffix(footer), malformed, taskful_unknown),
            ("duplicate header", header + summary, malformed, taskful_unknown),
            ("duplicate build footer", summary + footer, malformed, taskful_unknown),
            ("duplicate Try header", summary.replace(footer, try_header * 2 + footer), malformed, taskful_unknown),
            ("malformed Try header", summary.replace(footer, "* Try\n" + footer), malformed, taskful_unknown),
            ("Try header after build footer", summary + try_header, malformed, taskful_unknown),
            ("absent task marker", dependency_summary, no_task, taskless_execution),
            ("different task marker", PURE_429.replace(":app:connectedDebugAndroidTest", task, 1), mismatch, taskful_unknown),
            ("extra task marker", failed_task + PURE_429, conflicting_tasks, taskful_unknown),
            ("duplicate task marker", dependency_marker + PURE_429, conflicting_tasks, taskful_unknown),
            ("malformed task marker", bad_task_marker + dependency_summary, malformed_task, taskful_unknown),
            ("duplicate malformed task markers", bad_task_marker * 2 + dependency_summary, conflicting_tasks, taskful_unknown),
            ("malformed before valid task marker", bad_task_marker + PURE_429, conflicting_tasks, taskful_unknown),
            ("malformed after valid task marker", PURE_429 + bad_task_marker, conflicting_tasks, taskful_unknown),
            ("task marker before execution", dependency_summary.replace(header, header + dependency_marker),
             malformed, taskful_unknown),
            ("task marker after cause tree", dependency_summary.replace(
                dependency_footer, dependency_marker + dependency_footer), malformed, taskful_unknown),
            ("task marker in Try footer", dependency_summary.replace(
                dependency_footer, GRADLE_TRY_FOOTER + dependency_marker + dependency_footer), malformed, taskful_unknown),
            ("matching task marker after build footer", dependency_summary + dependency_marker, malformed, taskful_unknown),
            ("different task marker after build footer", dependency_summary + failed_task, malformed, taskful_unknown),
            ("unsupported task with 429", summary, "unsupported_task_family", taskful_unknown),
            ("unsupported task with Try footer", summary.replace(footer, GRADLE_TRY_FOOTER + footer),
             "unsupported_task_family", taskful_unknown),
        ):
            with self.subTest(case=case):
                # Exact schema and values exclude all task names, paths, and failure text.
                summary = build_diagnostic_summary(VALID_ENV, log=log, build_attempt=2)
                expected = {
                    "schema_version": 8,
                    "run_id": 123456,
                    "attempt": 2,
                    "sha": "a" * 40,
                    "build_attempt": 2,
                    "input_limit_bytes": 4 * 1024 * 1024,
                    "normalized_exit_status": None,
                    "availability": "available",
                    "reason": "unclassified_failure",
                    "failure_class": "unknown",
                    "classification_basis": basis,
                    "diagnostic_family": family,
                    "diagnostic_signals": [],
                    "diagnostic_source_scopes": [],
                    "diagnostic_source_sites": [],
                    "diagnostic_reference_kinds": [],
                    "retryable_http_429": False,
                }
                shape_keys = {
                    "what_went_wrong_present",
                    "cause_detail_lines",
                    "cause_shape",
                    "cause_contains_path",
                    "nested_cause_present",
                }
                self.assertEqual(set(summary) - shape_keys, set(expected))
                self.assertEqual(
                    {key: value for key, value in summary.items() if key not in shape_keys},
                    expected,
                )
                self.assertIs(type(summary["what_went_wrong_present"]), bool)
                self.assertIs(type(summary["cause_detail_lines"]), int)
                self.assertIs(type(summary["cause_contains_path"]), bool)
                self.assertIs(type(summary["nested_cause_present"]), bool)
                self.assertIn(
                    summary["cause_shape"],
                    {
                        "none",
                        "empty",
                        "execution_failed_for_task",
                        "could_not_resolve",
                        "failed",
                        "problem_evaluating",
                        "other",
                    },
                )
                self.assertGreaterEqual(summary["cause_detail_lines"], 0)

    def test_failure_summary_shape_canonical_failed_task(self):
        summary = build_diagnostic_summary(VALID_ENV, log=PURE_429, build_attempt=1)
        self.assertTrue(summary["what_went_wrong_present"])
        self.assertEqual(summary["cause_shape"], "execution_failed_for_task")
        self.assertGreaterEqual(summary["cause_detail_lines"], 1)
        self.assertIs(type(summary["cause_contains_path"]), bool)
        self.assertIs(type(summary["nested_cause_present"]), bool)
        encoded = json.dumps(summary, sort_keys=True)
        self.assertNotIn("connectedDebugAndroidTest", encoded)

    def test_failure_summary_shape_could_not_resolve_with_path_is_redacted(self):
        raw_path = "/home/runner/work/SYNTHETIC_PRIVATE_PATH_429XYZ/app/build/tmp/private.txt"
        log = (
            "FAILURE: Build failed with an exception.\n"
            "\n"
            "* What went wrong:\n"
            "Could not resolve all files for configuration ':app:debugRuntimeClasspath'.\n"
            f"> Could not resolve com.example:synthetic:1.0.\n"
            f"  {raw_path}\n"
            "BUILD FAILED in 10s\n"
        )
        summary = build_diagnostic_summary(VALID_ENV, log=log, build_attempt=1)
        self.assertTrue(summary["what_went_wrong_present"])
        self.assertEqual(summary["cause_shape"], "could_not_resolve")
        self.assertTrue(summary["cause_contains_path"])
        self.assertGreaterEqual(summary["cause_detail_lines"], 2)
        self.assertNotIn(raw_path, repr(summary))
        self.assertNotIn(raw_path, json.dumps(summary, sort_keys=True))

    def test_failure_summary_shape_workspace_absolute_path_is_detected(self):
        log = (
            "FAILURE: Build failed with an exception.\n"
            "\n"
            "* What went wrong:\n"
            "Could not resolve /workspace/app/build.gradle.\n"
            "BUILD FAILED in 10s\n"
        )
        summary = build_diagnostic_summary(VALID_ENV, log=log, build_attempt=1)
        self.assertTrue(summary["what_went_wrong_present"])
        self.assertTrue(summary["cause_contains_path"])
        self.assertNotIn("/workspace/app/build.gradle", json.dumps(summary, sort_keys=True))

    def test_failure_summary_shape_tmp_absolute_path_is_detected(self):
        log = (
            "FAILURE: Build failed with an exception.\n"
            "\n"
            "* What went wrong:\n"
            "Could not resolve all files for configuration ':app:debugRuntimeClasspath'.\n"
            "> Could not resolve com.example:synthetic:1.0.\n"
            "  /tmp/report.txt\n"
            "BUILD FAILED in 10s\n"
        )
        summary = build_diagnostic_summary(VALID_ENV, log=log, build_attempt=1)
        self.assertTrue(summary["what_went_wrong_present"])
        self.assertTrue(summary["cause_contains_path"])
        self.assertNotIn("/tmp/report.txt", json.dumps(summary, sort_keys=True))

    def test_failure_summary_shape_quoted_absolute_path_with_spaces_is_detected(self):
        single_log = (
            "FAILURE: Build failed with an exception.\n"
            "\n"
            "* What went wrong:\n"
            "Cannot read '/Shared Projects/app/build.gradle'\n"
            "BUILD FAILED in 10s\n"
        )
        single_summary = build_diagnostic_summary(VALID_ENV, log=single_log, build_attempt=1)
        self.assertTrue(single_summary["what_went_wrong_present"])
        self.assertTrue(single_summary["cause_contains_path"])
        self.assertIs(type(single_summary["cause_contains_path"]), bool)
        self.assertNotIn(
            "/Shared Projects/app/build.gradle", json.dumps(single_summary, sort_keys=True)
        )
        double_log = (
            "FAILURE: Build failed with an exception.\n"
            "\n"
            "* What went wrong:\n"
            'Cannot read "/Shared Projects/app/build.gradle"\n'
            "BUILD FAILED in 10s\n"
        )
        double_summary = build_diagnostic_summary(VALID_ENV, log=double_log, build_attempt=1)
        self.assertTrue(double_summary["what_went_wrong_present"])
        self.assertTrue(double_summary["cause_contains_path"])
        self.assertIs(type(double_summary["cause_contains_path"]), bool)
        self.assertNotIn(
            "/Shared Projects/app/build.gradle", json.dumps(double_summary, sort_keys=True)
        )
        unquoted_log = (
            "FAILURE: Build failed with an exception.\n"
            "\n"
            "* What went wrong:\n"
            "Could not resolve all files for configuration ':app:debugRuntimeClasspath'.\n"
            "> Could not resolve com.example:synthetic:1.0.\n"
            "  /tmp/report.txt\n"
            "BUILD FAILED in 10s\n"
        )
        unquoted_summary = build_diagnostic_summary(VALID_ENV, log=unquoted_log, build_attempt=1)
        self.assertTrue(unquoted_summary["cause_contains_path"])
        self.assertIs(type(unquoted_summary["cause_contains_path"]), bool)
        plain_log = (
            "FAILURE: Build failed with an exception.\n"
            "\n"
            "* What went wrong:\n"
            "Execution failed for task ':app:assembleDebug'.\n"
            "> Some failure without a path.\n"
            "BUILD FAILED in 10s\n"
        )
        plain_summary = build_diagnostic_summary(VALID_ENV, log=plain_log, build_attempt=1)
        self.assertFalse(plain_summary["cause_contains_path"])
        self.assertIs(type(plain_summary["cause_contains_path"]), bool)

    def test_failure_summary_shape_task_path_and_relative_path_are_not_paths(self):
        log = (
            "FAILURE: Build failed with an exception.\n"
            "\n"
            "* What went wrong:\n"
            "Execution failed for task ':app:assembleDebug'.\n"
            "> Some failure without a path.\n"
            "BUILD FAILED in 10s\n"
        )
        summary = build_diagnostic_summary(VALID_ENV, log=log, build_attempt=1)
        self.assertTrue(summary["what_went_wrong_present"])
        self.assertFalse(summary["cause_contains_path"])
        relative_log = (
            "FAILURE: Build failed with an exception.\n"
            "\n"
            "* What went wrong:\n"
            "Could not resolve all files for configuration ':app:debugRuntimeClasspath'.\n"
            "> See docs/guide.md for details.\n"
            "BUILD FAILED in 10s\n"
        )
        relative_summary = build_diagnostic_summary(VALID_ENV, log=relative_log, build_attempt=1)
        self.assertFalse(relative_summary["cause_contains_path"])
        plain_log = "* What went wrong:\nSomething went wrong.\nBUILD FAILED in 5s\n"
        plain_summary = build_diagnostic_summary(VALID_ENV, log=plain_log, build_attempt=1)
        self.assertFalse(plain_summary["cause_contains_path"])
        slash_log = (
            "* What went wrong:\nSee a/b for details.\nBUILD FAILED in 5s\n"
        )
        slash_summary = build_diagnostic_summary(VALID_ENV, log=slash_log, build_attempt=1)
        self.assertFalse(slash_summary["cause_contains_path"])

    def test_failure_summary_shape_windows_drive_path_is_detected(self):
        raw_path = "C:\\work\\app\\build.gradle"
        log = (
            "FAILURE: Build failed with an exception.\n"
            "\n"
            "* What went wrong:\n"
            "Could not resolve all files for configuration ':app:debugRuntimeClasspath'.\n"
            "> Could not resolve com.example:synthetic:1.0.\n"
            f"  {raw_path}\n"
            "BUILD FAILED in 10s\n"
        )
        summary = build_diagnostic_summary(VALID_ENV, log=log, build_attempt=1)
        self.assertTrue(summary["what_went_wrong_present"])
        self.assertTrue(summary["cause_contains_path"])
        self.assertNotIn(raw_path, json.dumps(summary, sort_keys=True))

    def test_failure_summary_shape_no_summary(self):
        summary = build_diagnostic_summary(VALID_ENV, log="unrelated output\n", build_attempt=1)
        self.assertFalse(summary["what_went_wrong_present"])
        self.assertEqual(summary["cause_detail_lines"], 0)
        self.assertEqual(summary["cause_shape"], "none")
        self.assertFalse(summary["cause_contains_path"])
        self.assertFalse(summary["nested_cause_present"])

    def test_failure_summary_shape_empty_cause(self):
        log = "* What went wrong:\nBUILD FAILED in 5s\n"
        summary = build_diagnostic_summary(VALID_ENV, log=log, build_attempt=1)
        self.assertTrue(summary["what_went_wrong_present"])
        self.assertEqual(summary["cause_detail_lines"], 0)
        self.assertEqual(summary["cause_shape"], "empty")
        self.assertFalse(summary["cause_contains_path"])
        self.assertFalse(summary["nested_cause_present"])

    def test_malformed_failure_banner_closes_the_retry_gate(self):
        banner = "FAILURE: Build failed with an exception.\n"
        log = PURE_429.replace(banner, "") + banner
        summary = build_diagnostic_summary(VALID_ENV, log=log, build_attempt=1)
        self.assertEqual(summary["failure_class"], "unknown")
        self.assertEqual(summary["classification_basis"], "task_summary_malformed")
        self.assertFalse(summary["retryable_http_429"])
        self.assertEqual(
            classify_dependency_resolution_429(log),
            (False, "invalid_failure_summary"),
        )

    def test_diagnostic_summary_exposes_no_task_path_or_failure_text(self):
        private_detail = "SYNTHETIC_PRIVATE_PATH/SECRET_SENTINEL"
        log = (
            "> Task :app:compileDebugKotlin FAILED\n"
            "FAILURE: Build failed with an exception.\n* What went wrong:\n"
            "Execution failed for task ':app:compileDebugKotlin'.\n"
            f"> e: {private_detail}\nBUILD FAILED in 5s\n"
        )
        summary = build_diagnostic_summary(VALID_ENV, log=log, build_attempt=2)
        encoded = json.dumps(summary, sort_keys=True)
        self.assertEqual(summary["schema_version"], 8)
        self.assertEqual(summary["availability"], "available")
        self.assertEqual(summary["failure_class"], "compile_task")
        self.assertEqual(summary["classification_basis"], "failed_task_family")
        self.assertEqual(summary["diagnostic_family"], "recognized_failure")
        self.assertEqual(summary["build_attempt"], 2)
        self.assertEqual(summary["input_limit_bytes"], 4 * 1024 * 1024)
        for value in (private_detail, "compileDebugKotlin", "Execution failed", "SECRET_SENTINEL"):
            self.assertNotIn(value, encoded)

    def test_bounded_reader_returns_only_fixed_unavailable_reasons(self):
        with TemporaryDirectory() as directory:
            path = Path(directory) / "synthetic.log"
            path.write_bytes(b"x" * 16)
            self.assertEqual(_read_bounded_log(path, max_bytes=16), ("x" * 16, None))
            path.write_bytes(b"x" * 17)
            self.assertEqual(_read_bounded_log(path, max_bytes=16), (None, "log_too_large"))
            path.write_bytes(b"\xff")
            self.assertEqual(_read_bounded_log(path, max_bytes=16), (None, "invalid_encoding"))
            self.assertEqual(_read_bounded_log(path.with_name("missing.log"), max_bytes=16),
                             (None, "log_read_failure"))

    def test_capture_failure_summary_distinguishes_child_exit_2_from_wrapper_kill(self):
        with TemporaryDirectory() as directory:
            output_path = Path(directory) / "diagnostic.json"
            for child_status, reason in ((2, "capture_failure"), (None, "wrapper_terminated")):
                with self.subTest(child_status=child_status):
                    stdout, stderr = StringIO(), StringIO()
                    with (
                        patch("tools.android_gradle_429.subprocess.Popen") as popen,
                        redirect_stdout(stdout),
                        redirect_stderr(stderr),
                    ):
                        process = popen.return_value
                        process.poll.return_value = child_status
                        process.wait.return_value = -9
                        process.stdout.read.side_effect = [
                            b"OUTPUT_SENTINEL", OSError("READ_ERROR_SENTINEL")
                        ]
                        result = run_build_command(
                            VALID_ENV,
                            ["COMMAND_SENTINEL"],
                            summary_output=output_path,
                            build_attempt=1,
                            max_log_bytes=16,
                        )

                    if child_status is None:
                        process.kill.assert_called_once_with()
                        process.wait.assert_called_once_with()
                    else:
                        process.kill.assert_not_called()
                        process.wait.assert_not_called()
                    self.assertEqual(result, 2)
                    self.assertEqual(stdout.getvalue(), "")
                    self.assertEqual(stderr.getvalue(), "")
                    encoded = output_path.read_text(encoding="utf-8")
                    report = json.loads(encoded)
                    self.assertEqual(report["availability"], "unavailable")
                    self.assertEqual(report["reason"], reason)
                    self.assertIsNone(report["normalized_exit_status"])
                    self.assertEqual(report["failure_class"], "unknown")
                    self.assertEqual(report["classification_basis"], "unavailable")
                    self.assertIs(report["retryable_http_429"], False)
                    self.assertNotIn("SENTINEL", encoded)

    def test_cli_writes_bounded_summary_and_preserves_build_failure(self):
        private_detail = "SYNTHETIC_PRIVATE_PATH/SECRET_SENTINEL"
        log = (
            "> Task :app:compileDebugKotlin FAILED\n"
            "FAILURE: Build failed with an exception.\n* What went wrong:\n"
            "Execution failed for task ':app:compileDebugKotlin'.\n"
            f"> e: {private_detail}\nBUILD FAILED in 5s\n"
        )
        with TemporaryDirectory() as directory:
            root = Path(directory)
            input_path = root / "synthetic.log"
            output_path = root / "diagnostic.json"
            input_path.write_text(log, encoding="utf-8")
            stdout = StringIO()
            with patch.dict(os.environ, VALID_ENV, clear=True), redirect_stdout(stdout):
                result = main([
                    "android_gradle_429.py", str(input_path), "--summary-output", str(output_path),
                    "--build-attempt", "1",
                ])
            self.assertEqual(result, 1)
            self.assertTrue(stdout.getvalue().startswith("android_gradle_429: "))
            encoded = output_path.read_text(encoding="utf-8")
            report = json.loads(encoded)
            self.assertEqual(report["failure_class"], "compile_task")
            self.assertIsNone(report["normalized_exit_status"])
            self.assertEqual(report["build_attempt"], 1)
            self.assertNotIn(private_detail, encoded)
            self.assertNotIn(str(input_path), encoded)

    def test_dependency_summary_is_retryable_but_exposes_no_coordinates_or_url(self):
        summary = build_diagnostic_summary(VALID_ENV, log=PURE_429, build_attempt=1)
        encoded = json.dumps(summary, sort_keys=True)
        self.assertEqual(summary["failure_class"], "dependency_resolution")
        self.assertEqual(summary["classification_basis"], "dependency_error_tree")
        self.assertTrue(summary["retryable_http_429"])
        for value in ("protobuf-java", "repo.maven.apache.org", "https://", "4.28.3"):
            self.assertNotIn(value, encoded)

    def test_oversized_cli_input_writes_unavailable_summary_without_leakage(self):
        with TemporaryDirectory() as directory:
            root = Path(directory)
            input_path = root / "synthetic.log"
            output_path = root / "diagnostic.json"
            input_path.write_bytes(b"x" * 17)
            stdout, stderr = StringIO(), StringIO()
            with patch.dict(os.environ, VALID_ENV, clear=True), redirect_stdout(stdout), redirect_stderr(stderr):
                result = main([
                    "android_gradle_429.py", str(input_path), "--summary-output", str(output_path),
                    "--build-attempt", "1", "--max-log-bytes", "16",
                ])
            self.assertEqual(result, 2)
            self.assertEqual(stdout.getvalue(), "")
            self.assertEqual(stderr.getvalue(), "android_gradle_429: log_too_large\n")
            encoded = output_path.read_text(encoding="utf-8")
            report = json.loads(encoded)
            self.assertEqual(report["availability"], "unavailable")
            self.assertEqual(report["failure_class"], "unknown")
            self.assertEqual(report["reason"], "log_too_large")
            self.assertEqual(report["input_limit_bytes"], 16)
            self.assertIsNone(report["normalized_exit_status"])
            self.assertNotIn(str(input_path), encoded)


    def test_capture_command_keeps_exact_bound_and_drains_overflow(self):
        exact = "import sys; sys.stdout.buffer.write(b'x' * 16)"
        status, captured, unavailable = capture_command(
            [sys.executable, "-c", exact], max_bytes=16
        )
        self.assertEqual((status, captured, unavailable), (0, b"x" * 16, None))

        oversized = (
            "import sys; sys.stdout.buffer.write(b'SENTINEL' + b'x' * 9); "
            "sys.exit(17)"
        )
        status, captured, unavailable = capture_command(
            [sys.executable, "-c", oversized], max_bytes=16
        )
        self.assertEqual(status, 17)
        self.assertEqual(len(captured), 16)
        self.assertEqual(unavailable, "log_too_large")

    def test_capture_command_read_error_preserves_only_observed_child_failure(self):
        for child_status, expected_status in ((17, 17), (0, 2), (-15, 143)):
            with self.subTest(child_status=child_status), patch(
                "tools.android_gradle_429.subprocess.Popen"
            ) as popen:
                process = popen.return_value
                process.poll.return_value = child_status
                process.stdout.read.side_effect = [b"SENTINEL", OSError("read failed")]

                result = capture_command(["synthetic-build"], max_bytes=16)

                self.assertEqual(result, (expected_status, b"", "capture_failure"))
                process.kill.assert_not_called()

        with patch("tools.android_gradle_429.subprocess.Popen") as popen:
            process = popen.return_value
            process.poll.return_value = None
            process.kill.side_effect = ProcessLookupError
            process.wait.return_value = 17
            process.stdout.read.side_effect = [b"SENTINEL", OSError("read failed")]

            result = capture_command(["synthetic-build"], max_bytes=16)

        self.assertEqual(result, (17, b"", "capture_failure"))
        process.kill.assert_called_once_with()
        process.wait.assert_called_once_with()

        with patch("tools.android_gradle_429.subprocess.Popen") as popen:
            process = popen.return_value
            process.poll.return_value = None
            process.wait.return_value = 17
            process.stdout.read.side_effect = [b"SENTINEL", OSError("read failed")]

            result = capture_command(["synthetic-build"], max_bytes=16)

        self.assertEqual(result, (17, b"", "capture_failure"))
        process.kill.assert_called_once_with()
        process.wait.assert_called_once_with()

    def test_run_cli_suppresses_raw_output_and_preserves_build_status(self):
        log = b"FAILURE: Build failed with an exception.\nSYNTHETIC_OUTPUT_SENTINEL"
        env = {**VALID_ENV, "SYNTHETIC_ENV": "ENV_SENTINEL"}
        for data, limit, availability, reason, basis in (
            (log, 128, "available", "unclassified_failure", "no_failed_task_marker"),
            (log, 8, "unavailable", "log_too_large", "unavailable"),
            (log + b"\xff", 128, "unavailable", "invalid_encoding", "unavailable"),
        ):
            with self.subTest(reason=reason), TemporaryDirectory() as directory:
                command = f"import sys; sys.stdout.buffer.write({data!r}); sys.exit(17)"
                output_path = Path(directory) / "diagnostic.json"
                stdout, stderr = StringIO(), StringIO()
                with (
                    patch.dict(os.environ, env, clear=True),
                    redirect_stdout(stdout),
                    redirect_stderr(stderr),
                ):
                    result = main([
                        "android_gradle_429.py", "run",
                        "--summary-output", str(output_path),
                        "--build-attempt", "2",
                        "--max-log-bytes", str(limit),
                        "--", sys.executable, "-c", command, "ARG_SENTINEL",
                    ])
                self.assertEqual(result, 17)
                self.assertEqual(stdout.getvalue(), "")
                self.assertEqual(stderr.getvalue(), "")
                encoded = output_path.read_text(encoding="utf-8")
                report = json.loads(encoded)
                self.assertEqual(report["schema_version"], 8)
                self.assertEqual(report["normalized_exit_status"], 17)
                self.assertEqual(report["availability"], availability)
                self.assertEqual(report["reason"], reason)
                self.assertEqual(report["failure_class"], "unknown")
                self.assertEqual(report["classification_basis"], basis)
                self.assertEqual(
                    report["diagnostic_family"],
                    "unavailable_capture" if availability == "unavailable" else "taskless_generic_summary",
                )
                self.assertFalse(report["retryable_http_429"])
                for value in ("SENTINEL", "Build failed with an exception", sys.executable, directory):
                    self.assertNotIn(value, encoded)

    def test_command_start_failure_does_not_report_fallback_status(self):
        with TemporaryDirectory() as directory:
            output_path = Path(directory) / "diagnostic.json"
            command = str(Path(directory) / "MISSING_COMMAND_SENTINEL")
            result = run_build_command(
                VALID_ENV, [command], summary_output=output_path, build_attempt=1,
            )
            self.assertEqual(result, 127)
            encoded = output_path.read_text(encoding="utf-8")
            report = json.loads(encoded)
            self.assertEqual(report["reason"], "command_start_failure")
            self.assertIsNone(report["normalized_exit_status"])
            self.assertNotIn("SENTINEL", encoded)
            self.assertNotIn(directory, encoded)

    def test_provider_uses_only_confirmed_get_leaves_without_summary(self):
        leaf = next(line for line in PURE_429.splitlines() if "Could not GET" in line)
        def causes(*hosts):
            leaves = [leaf.replace("repo.maven.apache.org", host) for host in hosts]
            return PURE_429.replace(leaf, "\n".join(leaves))

        for log, expected in (
            (causes("dl.google.com", "maven.google.com"), "google_maven"),
            (causes("plugins.gradle.org"), "gradle_plugin_portal"),
            (causes("storage.googleapis.com"), "google_storage"),
            (causes("repo1.maven.org", "dl.google.com"), "multiple"),
            (causes("dl.google.com", "sentinel.invalid"), "multiple"),
            (causes("dl.google.com.sentinel.invalid"), "unknown"),
            (causes("sentinel@dl.google.com"), "unknown"),
            (causes("dl.google.com:bad"), "unknown"),
            (causes("[broken"), "unknown"),
            (causes("dl.google.com/%zz"), "unknown"),
            (PURE_429 + "error: SENTINEL\n", None),
            (PURE_429 + "Received status code 503 from server: unavailable\n", None),
        ):
            stderr = StringIO()
            with (
                patch("tools.android_gradle_429.capture_command", return_value=(17, log.encode(), None)),
                redirect_stderr(stderr),
            ):
                self.assertEqual(run_build_command({}, ["gradle"], build_attempt=1), 17)
            self.assertEqual(stderr.getvalue(),
                             f"android_gradle_429: HTTP 429 provider={expected}\n" if expected else "")

    def test_run_cli_preserves_retryable_429_without_forwarding_log(self):
        command = "import sys; sys.stdout.write(" + repr(PURE_429) + "); sys.exit(17)"
        with TemporaryDirectory() as directory:
            output_path = Path(directory) / "diagnostic.json"
            stdout, stderr = StringIO(), StringIO()
            with (
                patch.dict(os.environ, VALID_ENV, clear=True),
                redirect_stdout(stdout),
                redirect_stderr(stderr),
            ):
                result = main([
                    "android_gradle_429.py", "run",
                    "--summary-output", str(output_path),
                    "--build-attempt", "1",
                    "--max-log-bytes", str(len(PURE_429.encode("utf-8"))),
                    "--", sys.executable, "-c", command,
                ])
            self.assertEqual(result, 17)
            self.assertEqual(stdout.getvalue(), "")
            self.assertEqual(stderr.getvalue(), "android_gradle_429: HTTP 429 provider=maven_central\n")
            report = json.loads(output_path.read_text(encoding="utf-8"))
            self.assertEqual(report["availability"], "available")
            self.assertEqual(report["failure_class"], "dependency_resolution")
            self.assertTrue(report["retryable_http_429"])
            self.assertEqual(report["normalized_exit_status"], 17)
            with patch.dict(os.environ, VALID_ENV, clear=True):
                argv = ["android_gradle_429.py", "retryable", "--build-attempt", "1", str(output_path)]
                self.assertEqual(main(argv), 0)
                for overrides, expected in (
                    ({"schema_version": 1}, 1),
                    ({"schema_version": 2}, 1),
                    ({"schema_version": 3}, 1),
                    ({"schema_version": 4}, 1),
                    ({"schema_version": 5}, 1),
                    ({"schema_version": 6}, 1),
                    ({"schema_version": 7}, 1),
                    ({"schema_version": None}, 1),
                    ({"build_attempt": 2}, 1),
                    ({"run_id": report["run_id"] + 1}, 1),
                    ({"availability": "unavailable"}, 1),
                    ({"retryable_http_429": 1}, 1),
                    ({"normalized_exit_status": None}, 0),
                ):
                    with self.subTest(overrides=overrides):
                        output_path.write_text(json.dumps({**report, **overrides}), encoding="utf-8")
                        self.assertEqual(main(argv), expected)

    def test_build_workflow_never_uses_stale_429_when_diagnostics_fail(self):
        step = _step_block_by_id(WORKFLOW.read_text(encoding="utf-8"), "android-build")
        script = dedent(step.split("\n        run: |\n", 1)[1])
        # Inject filesystem permission failures without replacing the real child process.
        fixtures = dedent(r"""
            mktemp() {
              if [ "$FAIL_MKTEMP" = 1 ]; then return 1; fi
              command mktemp "$@"
            }
            python3() {
              if [ "$1" = tools/android_ndk.py ]; then return 0; fi
              if [ "$2" = retryable ]; then
                printf '%s\n' "$7" >> "$RETRY_PATHS"
              fi
              "$PYTHON" -c '
            import sys
            from pathlib import Path
            from unittest.mock import patch
            from tools.android_gradle_429 import main

            with (patch.object(Path, "write_bytes", side_effect=PermissionError),
                  patch.object(Path, "unlink", side_effect=PermissionError)):
                sys.exit(main(sys.argv[1:]))
            ' "$@"
            }
            sleep() { return 0; }
        """)
        for fail_mktemp in (False, True):
            with self.subTest(fail_mktemp=fail_mktemp), TemporaryDirectory() as directory:
                root = Path(directory)
                runner_temp = root / "runner temp"
                runner_temp.mkdir()
                stale = runner_temp / "android-build-diagnostic-123456-2-1.json"
                encoded = json.dumps(build_diagnostic_summary(VALID_ENV, log=PURE_429, build_attempt=1))
                stale.write_text(encoded, encoding="utf-8")
                with patch.dict(os.environ, VALID_ENV, clear=True):
                    self.assertEqual(main([
                        "android_gradle_429.py", "retryable", "--build-attempt", "1", str(stale),
                    ]), 0)

                log = root / "child-log"
                log.write_text("synthetic unrelated build failure\n", encoding="utf-8")
                child = root / "flutter"
                child.write_text(
                    '#!/bin/sh\nprintf "ran\\n" >> "$MARKER"\ncat "$CHILD_LOG"\nexit 17\n',
                    encoding="utf-8",
                )
                child.chmod(0o700)
                output, marker, retry_paths = (root / name for name in ("output", "marker", "retry-paths"))
                output.touch()
                retry_paths.touch()
                result = subprocess.run(
                    ["bash", "-eo", "pipefail", "-c", fixtures + script], cwd=ROOT,
                    capture_output=True, text=True, timeout=10,
                    env=VALID_ENV | {
                        "PATH": f"{root}{os.pathsep}{os.environ.get('PATH', os.defpath)}",
                        "PYTHON": sys.executable,
                        "FAIL_MKTEMP": str(int(fail_mktemp)),
                        "RUNNER_TEMP": str(runner_temp),
                        "GITHUB_OUTPUT": str(output),
                        "CHILD_LOG": str(log),
                        "MARKER": str(marker),
                        "RETRY_PATHS": str(retry_paths),
                        "KOTOHA_ANDROID_GRADLE_LOG_MAX_BYTES": "4096",
                    },
                )
                self.assertEqual(result.returncode, 17, result.stderr)
                self.assertEqual(result.stdout, "")
                self.assertNotIn("Received status code 429", result.stderr)
                self.assertEqual(marker.read_text(encoding="utf-8"), "ran\n")
                self.assertEqual(stale.read_text(encoding="utf-8"), encoded)
                outputs = output.read_text(encoding="utf-8")
                retries = retry_paths.read_text(encoding="utf-8").splitlines()
                if fail_mktemp:
                    self.assertEqual(outputs, "")
                    self.assertEqual(retries, [])
                    self.assertEqual(list(runner_temp.iterdir()), [stale])
                    self.assertNotIn("summary_write_failure", result.stderr)
                else:
                    key, value = outputs.rstrip("\n").split("=", 1)
                    diagnostic_root = Path(value)
                    self.assertEqual(key, "diagnostic-root")
                    self.assertEqual(diagnostic_root.parent, runner_temp)
                    self.assertRegex(diagnostic_root.name, r"^android-build-diagnostic-123456-2\.[^/]+$")
                    diagnostic = diagnostic_root / "attempt-1.json"
                    self.assertEqual(retries, [str(diagnostic)])
                    self.assertIn("android_gradle_429: summary_write_failure\n", result.stderr)
                    self.assertEqual(list(diagnostic_root.iterdir()), [])

    def test_retryable_command_fails_closed_for_unavailable_summary(self):
        with TemporaryDirectory() as directory:
            path = Path(directory) / "missing.json"
            self.assertEqual(main(["android_gradle_429.py", "retryable", "--build-attempt", "1", str(path)]), 1)

    def test_diagnostic_signals_recognize_kotlin_enums(self):
        cases = (
            ("e: file:///tmp/Main.kt:10: unresolved reference: foo", "kotlin_unresolved_reference"),
            ("e: file:///tmp/Main.kt:11: type mismatch: inferred type is Int but String was expected", "kotlin_type_mismatch"),
            ("e: file:///tmp/Main.kt:12: overload resolution ambiguity between candidates", "kotlin_overload_resolution"),
            ("e: file:///tmp/Main.kt:13: none of the following functions can be called, no applicable candidate", "kotlin_overload_resolution"),
            ("e: file:///tmp/Main.kt:14: class file has an incompatible version, was compiled with an incompatible version of Kotlin", "kotlin_metadata_incompatibility"),
            ("e: file:///tmp/Main.kt:15: module was compiled with a pre-release version of Kotlin", "kotlin_metadata_incompatibility"),
            ("e: file:///tmp/Main.kt:16: syntax error: expecting an element", "kotlin_syntax_error"),
            ("e: file:///tmp/Main.kt:17: expecting \';\'", "kotlin_syntax_error"),
            ("e: file:///tmp/Main.kt:18: internal compiler error: java.lang.AssertionError", "kotlin_compiler_crash"),
            ("e: file:///tmp/Main.kt:19: compiler crashed with an internal compiler exception", "kotlin_compiler_crash"),
        )
        allowed = {
            "kotlin_compiler_diagnostic",
            "kotlin_unresolved_reference",
            "kotlin_type_mismatch",
            "kotlin_overload_resolution",
            "kotlin_metadata_incompatibility",
            "kotlin_syntax_error",
            "kotlin_compiler_crash",
        }
        for line, expected in cases:
            with self.subTest(line=line):
                log = (
                    "> Task :app:compileDebugKotlin FAILED\n"
                    "FAILURE: Build failed with an exception.\n* What went wrong:\n"
                    "Execution failed for task ':app:compileDebugKotlin'.\n"
                    f"> detail\n{line}\nBUILD FAILED in 5s\n"
                )
                summary = build_diagnostic_summary(VALID_ENV, log=log, build_attempt=1)
                signals = summary["diagnostic_signals"]
                self.assertEqual(summary["schema_version"], 8)
                self.assertIn("kotlin_compiler_diagnostic", signals)
                self.assertIn(expected, signals)
                self.assertTrue(set(signals) <= allowed)
                self.assertEqual(signals, sorted(signals))
                self.assertLessEqual(len(signals), 7)
                encoded = json.dumps(summary, sort_keys=True)
                # No source text, paths, URLs, or identifiers leak.
                for leaked in ("Main.kt", "/tmp/", "file://", "foo", "AssertionError"):
                    self.assertNotIn(leaked, encoded)
                self.assertNotIn(line, encoded)

    def test_path_words_do_not_masquerade_as_compiler_diagnostics(self):
        log = (
            "> Task :app:compileDebugKotlin FAILED\n"
            "FAILURE: Build failed with an exception.\n* What went wrong:\n"
            "Execution failed for task ':app:compileDebugKotlin'.\n"
            "> detail\n"
            "e: file:///tmp/unresolved reference/type mismatch/metadata.kt:10: "
            "could not load generated metadata\n"
            "BUILD FAILED in 5s\n"
        )
        summary = build_diagnostic_summary(VALID_ENV, log=log, build_attempt=1)
        self.assertEqual(summary["diagnostic_signals"], ["kotlin_compiler_diagnostic"])
        encoded = json.dumps(summary, sort_keys=True)
        for leaked in ("unresolved reference/type mismatch/metadata.kt", "/tmp/", "file://"):
            self.assertNotIn(leaked, encoded)

    def test_diagnostic_signals_unknown_e_text_produces_only_generic(self):
        log = (
            "> Task :app:compileDebugKotlin FAILED\n"
            "FAILURE: Build failed with an exception.\n* What went wrong:\n"
            "Execution failed for task ':app:compileDebugKotlin'.\n"
            "> detail\n"
            "e: some entirely novel synthetic diagnostic SYNTHETIC_NOVEL_TOKEN\n"
            "BUILD FAILED in 5s\n"
        )
        summary = build_diagnostic_summary(VALID_ENV, log=log, build_attempt=1)
        self.assertEqual(summary["diagnostic_signals"], ["kotlin_compiler_diagnostic"])
        encoded = json.dumps(summary, sort_keys=True)
        self.assertNotIn("SYNTHETIC_NOVEL_TOKEN", encoded)
        self.assertNotIn("novel synthetic", encoded)

    def test_diagnostic_signals_ignore_non_e_lines(self):
        phrases = (
            "unresolved reference",
            "type mismatch",
            "overload resolution ambiguity",
            "no applicable candidate",
            "metadata incompatibility pre-release version",
            "syntax error expecting semicolon",
            "internal compiler exception",
        )
        for phrase in phrases:
            with self.subTest(phrase=phrase):
                for line in (
                    f"> e: {phrase}",
                    f"w: {phrase}",
                    f"e : {phrase}",
                    f" {phrase}",
                    f"error: {phrase}",
                    f"> {phrase}",
                ):
                    log = (
                        "> Task :app:compileDebugKotlin FAILED\n"
                        "FAILURE: Build failed with an exception.\n* What went wrong:\n"
                        "Execution failed for task ':app:compileDebugKotlin'.\n"
                        f"> detail\n{line}\nBUILD FAILED in 5s\n"
                    )
                    summary = build_diagnostic_summary(VALID_ENV, log=log, build_attempt=1)
                    self.assertEqual(
                        summary["diagnostic_signals"], [],
                        f"non-e: line must not match: {line!r}",
                    )

    def test_diagnostic_signals_never_expose_paths_or_secrets(self):
        private_path = "/SYNTHETIC_PRIVATE_PATH/MainActivity.kt"
        private_url = "https://example.invalid/SYNTHETIC_PRIVATE_URL_SENTINEL"
        secret = "SECRET_SENTINEL_VALUE_XYZ"
        log = (
            "> Task :app:compileDebugKotlin FAILED\n"
            "FAILURE: Build failed with an exception.\n* What went wrong:\n"
            "Execution failed for task ':app:compileDebugKotlin'.\n"
            "> detail\n"
            f"e: {private_path}: (10, 5): unresolved reference: {secret}\n"
            f"e: {private_url}: (11, 4): type mismatch {secret}\n"
            "BUILD FAILED in 5s\n"
        )
        summary = build_diagnostic_summary(VALID_ENV, log=log, build_attempt=1)
        signals = summary["diagnostic_signals"]
        self.assertIn("kotlin_compiler_diagnostic", signals)
        self.assertIn("kotlin_unresolved_reference", signals)
        self.assertIn("kotlin_type_mismatch", signals)
        encoded = json.dumps(summary, sort_keys=True)
        for value in (private_path, private_url, secret, "MainActivity.kt", "SYNTHETIC_PRIVATE", "example.invalid", "https://"):
            self.assertNotIn(value, encoded)
        # Only fixed enums appear.
        for signal in signals:
            self.assertIn(signal, {
                "kotlin_compiler_diagnostic",
                "kotlin_unresolved_reference",
                "kotlin_type_mismatch",
                "kotlin_overload_resolution",
                "kotlin_metadata_incompatibility",
                "kotlin_syntax_error",
                "kotlin_compiler_crash",
            })

    def test_diagnostic_signals_empty_when_unavailable_or_no_e_lines(self):
        summary = build_diagnostic_summary(
            VALID_ENV, log=None, build_attempt=1, unavailable_reason="log_too_large",
        )
        self.assertEqual(summary["schema_version"], 8)
        self.assertEqual(summary["diagnostic_signals"], [])
        plain = (
            "> Task :app:compileDebugKotlin FAILED\n"
            "FAILURE: Build failed with an exception.\n* What went wrong:\n"
            "Execution failed for task ':app:compileDebugKotlin'.\n"
            "> Compilation failed without compiler diagnostics.\n"
            "BUILD FAILED in 5s\n"
        )
        summary = build_diagnostic_summary(VALID_ENV, log=plain, build_attempt=1)
        self.assertEqual(summary["diagnostic_signals"], [])
        self.assertEqual(summary["schema_version"], 8)
        # Retry predicate is unchanged: pure 429 carries no e: signals.
        pure = build_diagnostic_summary(VALID_ENV, log=PURE_429, build_attempt=1)
        self.assertEqual(pure["diagnostic_signals"], [])
        self.assertTrue(pure["retryable_http_429"])

    def test_diagnostic_source_scopes_recognize_each_scope(self):
        prefix = (
            "> Task :app:compileDebugKotlin FAILED\n"
            "FAILURE: Build failed with an exception.\n* What went wrong:\n"
            "Execution failed for task ':app:compileDebugKotlin'.\n"
            "> detail\n"
        )
        suffix = "BUILD FAILED in 5s\n"
        cases = (
            (
                "e: app/src/main/kotlin/org/kotoha/SYNTHETIC_PRIVATE_MAIN.kt: (10, 5): "
                "unresolved reference: SYNTHETIC_SYMBOL_SECRET",
                "android_app_main_kotlin",
            ),
            (
                "e: app/src/test/kotlin/org/kotoha/SYNTHETIC_PRIVATE_TEST.kt:10:5: "
                "type mismatch: SYNTHETIC_SYMBOL_SECRET",
                "android_app_test_kotlin",
            ),
            (
                "e: app/src/androidTest/kotlin/org/kotoha/SYNTHETIC_PRIVATE_AT.kt:10: "
                "unresolved reference: SYNTHETIC_SYMBOL_SECRET",
                "android_app_android_test_kotlin",
            ),
            (
                "e: build.gradle.kts:14: unresolved reference: SYNTHETIC_SYMBOL_SECRET",
                "gradle_kotlin_script",
            ),
            (
                "e: settings.gradle.kts: (3, 1): type mismatch: SYNTHETIC_SYMBOL_SECRET",
                "gradle_kotlin_script",
            ),
            (
                "e: file:///tmp/SYNTHETIC_PRIVATE_OTHER.kt:10: "
                "unresolved reference: SYNTHETIC_SYMBOL_SECRET",
                "other_kotlin",
            ),
            (
                "e: /SYNTHETIC_PRIVATE_PATH/OtherFile.kt: (11, 4): "
                "type mismatch: SYNTHETIC_SYMBOL_SECRET",
                "other_kotlin",
            ),
        )
        allowed = {
            "android_app_main_kotlin",
            "android_app_test_kotlin",
            "android_app_android_test_kotlin",
            "gradle_kotlin_script",
            "other_kotlin",
            "unknown",
        }
        for line, expected in cases:
            with self.subTest(scope=expected, line=line[:40]):
                log = prefix + line + "\n" + suffix
                summary = build_diagnostic_summary(VALID_ENV, log=log, build_attempt=1)
                scopes = summary["diagnostic_source_scopes"]
                self.assertEqual(summary["schema_version"], 8)
                self.assertEqual(scopes, [expected])
                self.assertTrue(set(scopes) <= allowed)
                self.assertEqual(scopes, sorted(scopes))
                self.assertLessEqual(len(scopes), 6)
                self.assertIs(summary["retryable_http_429"], False)
                self.assertFalse(is_dependency_resolution_429(log))
                encoded = json.dumps(summary, sort_keys=True)
                for leaked in (
                    "SYNTHETIC_PRIVATE",
                    "SYNTHETIC_SYMBOL_SECRET",
                    "Main.kt",
                    "OtherFile.kt",
                    "build.gradle.kts",
                    "/tmp/",
                    "file://",
                ):
                    self.assertNotIn(leaked, encoded)
                self.assertNotIn(line, encoded)

    def test_diagnostic_source_scopes_handle_prefix_variants(self):
        prefix = (
            "> Task :app:compileDebugKotlin FAILED\n"
            "FAILURE: Build failed with an exception.\n* What went wrong:\n"
            "Execution failed for task ':app:compileDebugKotlin'.\n"
            "> detail\n"
        )
        suffix = "BUILD FAILED in 5s\n"
        variants = (
            (
                "e: file:///home/user/project/app/src/main/kotlin/org/kotoha/Foo.kt:10: "
                "unresolved reference: SYNTHETIC_X",
                "android_app_main_kotlin",
            ),
            (
                "e: C:\\Users\\syn\\project\\app\\src\\test\\kotlin\\FooTest.kt:10: "
                "type mismatch: SYNTHETIC_X",
                "android_app_test_kotlin",
            ),
            (
                "e: ./app/src/androidTest/kotlin/FooTest.kt: (7, 2): "
                "unresolved reference: SYNTHETIC_X",
                "android_app_android_test_kotlin",
            ),
            (
                "e: app/build.gradle.kts:9: unresolved reference: SYNTHETIC_X",
                "gradle_kotlin_script",
            ),
        )
        for line, expected in variants:
            with self.subTest(line=line[:50]):
                summary = build_diagnostic_summary(
                    VALID_ENV, log=prefix + line + "\n" + suffix, build_attempt=1
                )
                self.assertEqual(summary["diagnostic_source_scopes"], [expected])
                encoded = json.dumps(summary, sort_keys=True)
                self.assertNotIn("SYNTHETIC_X", encoded)
                self.assertNotIn("FooTest.kt", encoded)

    def test_diagnostic_source_scopes_reject_prefix_and_kts_false_positives(self):
        prefix = (
            "> Task :app:compileDebugKotlin FAILED\n"
            "FAILURE: Build failed with an exception.\n* What went wrong:\n"
            "Execution failed for task ':app:compileDebugKotlin'.\n"
            "> detail\n"
        )
        suffix = "BUILD FAILED in 5s\n"
        # `myapp` (or similar) components contain the `app/src/...` substring
        # but are not the Android `app` root; unrelated `.kts` files are not
        # Gradle scripts. All must classify conservatively as `other_kotlin`.
        false_positives = (
            "e: myapp/src/main/kotlin/org/kotoha/SYNTHETIC_FP_MAIN.kt:10: "
            "unresolved reference: SYNTHETIC_FP_SYMBOL",
            "e: myapp/src/test/kotlin/org/kotoha/SYNTHETIC_FP_TEST.kt:10: "
            "type mismatch: SYNTHETIC_FP_SYMBOL",
            "e: myapp/src/androidTest/kotlin/org/kotoha/SYNTHETIC_FP_AT.kt:10: "
            "unresolved reference: SYNTHETIC_FP_SYMBOL",
            "e: file:///home/user/project/myapp/src/main/kotlin/org/kotoha/SYNTHETIC_FP_ABS.kt:10: "
            "unresolved reference: SYNTHETIC_FP_SYMBOL",
            "e: C:\\Users\\syn\\project\\myapp\\src\\test\\kotlin\\SYNTHETIC_FP_WIN.kt:10: "
            "type mismatch: SYNTHETIC_FP_SYMBOL",
            "e: scripts/SYNTHETIC_FP_TOOL.kts:10: "
            "unresolved reference: SYNTHETIC_FP_SYMBOL",
            "e: /tmp/SYNTHETIC_FP_TMP.kts:10: "
            "type mismatch: SYNTHETIC_FP_SYMBOL",
            "e: app/src/main/kotlin/org/kotoha/SYNTHETIC_FP_INLINE.kts:10: "
            "unresolved reference: SYNTHETIC_FP_SYMBOL",
        )
        allowed = {
            "android_app_main_kotlin",
            "android_app_test_kotlin",
            "android_app_android_test_kotlin",
            "gradle_kotlin_script",
            "other_kotlin",
            "unknown",
        }
        for line in false_positives:
            with self.subTest(line=line[:50]):
                summary = build_diagnostic_summary(
                    VALID_ENV, log=prefix + line + "\n" + suffix, build_attempt=1
                )
                self.assertEqual(summary["schema_version"], 8)
                self.assertEqual(summary["diagnostic_source_scopes"], ["other_kotlin"])
                self.assertTrue(set(summary["diagnostic_source_scopes"]) <= allowed)
                self.assertIs(summary["retryable_http_429"], False)
                encoded = json.dumps(summary, sort_keys=True)
                for leaked in (
                    "SYNTHETIC_FP_MAIN",
                    "SYNTHETIC_FP_TEST",
                    "SYNTHETIC_FP_AT",
                    "SYNTHETIC_FP_ABS",
                    "SYNTHETIC_FP_WIN",
                    "SYNTHETIC_FP_TOOL",
                    "SYNTHETIC_FP_TMP",
                    "SYNTHETIC_FP_INLINE",
                    "SYNTHETIC_FP_SYMBOL",
                    "myapp",
                ):
                    self.assertNotIn(leaked, encoded)
                self.assertNotIn(line, encoded)
        # A nested `*.gradle.kts` convention script remains a Gradle script.
        nested = (
            prefix
            + "e: gradle/SYNTHETIC_FP_CONVENTION.gradle.kts:10: "
            "unresolved reference: SYNTHETIC_FP_SYMBOL\n"
            + suffix
        )
        nested_summary = build_diagnostic_summary(VALID_ENV, log=nested, build_attempt=1)
        self.assertEqual(
            nested_summary["diagnostic_source_scopes"], ["gradle_kotlin_script"]
        )
        self.assertNotIn("SYNTHETIC_FP_CONVENTION", json.dumps(nested_summary, sort_keys=True))

    def test_diagnostic_source_scopes_malformed_and_unknown(self):
        prefix = (
            "> Task :app:compileDebugKotlin FAILED\n"
            "FAILURE: Build failed with an exception.\n* What went wrong:\n"
            "Execution failed for task ':app:compileDebugKotlin'.\n"
            "> detail\n"
        )
        suffix = "BUILD FAILED in 5s\n"
        malformed = (
            "e:",
            "e: ",
            "e: some entirely novel location without numbers SYNTHETIC_NOVEL_TOKEN",
            "e: /tmp/SYNTHETIC_MALFORMED.kt without location separator",
            "e: :10: message without path SYNTHETIC_NOVEL_TOKEN",
            "e: https://example.invalid/SYNTHETIC_PRIVATE_URL_SENTINEL.kt:10: "
            "unresolved reference: SECRET_SENTINEL_VALUE_XYZ",
            "e: http://example.invalid/other.kt:10: type mismatch: SECRET_SENTINEL_VALUE_XYZ",
            "e: /tmp/SYNTHETIC_PRIVATE.java:10: unresolved reference: SECRET_SENTINEL_VALUE_XYZ",
            "e: /tmp/SYNTHETIC_NOEXT:10: unresolved reference: SECRET_SENTINEL_VALUE_XYZ",
            "e: file::10: unresolved reference: SECRET_SENTINEL_VALUE_XYZ",
        )
        for line in malformed:
            with self.subTest(line=line[:50]):
                summary = build_diagnostic_summary(
                    VALID_ENV, log=prefix + line + "\n" + suffix, build_attempt=1
                )
                self.assertEqual(summary["schema_version"], 8)
                self.assertEqual(summary["diagnostic_source_scopes"], ["unknown"])
                self.assertIs(summary["retryable_http_429"], False)
                encoded = json.dumps(summary, sort_keys=True)
                for leaked in (
                    "SYNTHETIC_NOVEL_TOKEN",
                    "SYNTHETIC_PRIVATE_URL_SENTINEL",
                    "SYNTHETIC_MALFORMED",
                    "SYNTHETIC_NOEXT",
                    "SECRET_SENTINEL_VALUE_XYZ",
                    "example.invalid",
                    "https://",
                ):
                    self.assertNotIn(leaked, encoded)
                self.assertNotIn(line, encoded)
                for scope in summary["diagnostic_source_scopes"]:
                    self.assertIn(
                        scope,
                        {
                            "android_app_main_kotlin",
                            "android_app_test_kotlin",
                            "android_app_android_test_kotlin",
                            "gradle_kotlin_script",
                            "other_kotlin",
                            "unknown",
                        },
                    )

    def test_diagnostic_source_scopes_ignore_non_e_lines(self):
        prefix = (
            "> Task :app:compileDebugKotlin FAILED\n"
            "FAILURE: Build failed with an exception.\n* What went wrong:\n"
            "Execution failed for task ':app:compileDebugKotlin'.\n"
            "> detail\n"
        )
        suffix = "BUILD FAILED in 5s\n"
        non_e = (
            "> e: app/src/main/kotlin/Foo.kt:10: unresolved reference: foo",
            "w: app/src/main/kotlin/Foo.kt:10: unresolved reference: foo",
            "e : app/src/main/kotlin/Foo.kt:10: unresolved reference: foo",
            "error: app/src/main/kotlin/Foo.kt:10: unresolved reference: foo",
            "> app/src/main/kotlin/Foo.kt:10: unresolved reference: foo",
            "app/src/main/kotlin/Foo.kt:10: unresolved reference: foo",
        )
        for line in non_e:
            with self.subTest(line=line[:50]):
                summary = build_diagnostic_summary(
                    VALID_ENV, log=prefix + line + "\n" + suffix, build_attempt=1
                )
                self.assertEqual(
                    summary["diagnostic_source_scopes"], [],
                    f"non-e: line must not produce scopes: {line!r}",
                )
                self.assertEqual(summary["diagnostic_signals"], [])

    def test_diagnostic_source_scopes_multiple_errors_and_bounds(self):
        prefix = (
            "> Task :app:compileDebugKotlin FAILED\n"
            "FAILURE: Build failed with an exception.\n* What went wrong:\n"
            "Execution failed for task ':app:compileDebugKotlin'.\n"
            "> detail\n"
        )
        suffix = "BUILD FAILED in 5s\n"
        lines = [
            "e: app/src/main/kotlin/org/kotoha/SYNTHETIC_A.kt: (10, 5): "
            "unresolved reference: SYNTHETIC_SYMBOL_A",
            "e: app/src/main/kotlin/org/kotoha/SYNTHETIC_B.kt:11: type mismatch: SYNTHETIC_SYMBOL_B",
            "e: app/src/test/kotlin/org/kotoha/SYNTHETIC_C.kt:10: "
            "unresolved reference: SYNTHETIC_SYMBOL_C",
            "e: app/src/androidTest/kotlin/org/kotoha/SYNTHETIC_D.kt:10: "
            "type mismatch: SYNTHETIC_SYMBOL_D",
            "e: build.gradle.kts:14: unresolved reference: SYNTHETIC_SYMBOL_E",
            "e: file:///tmp/SYNTHETIC_OTHER_F.kt:10: unresolved reference: SYNTHETIC_SYMBOL_F",
            "e: malformed line without location SYNTHETIC_MALFORMED_G",
        ]
        log = prefix + "\n".join(lines) + "\n" + suffix
        summary = build_diagnostic_summary(VALID_ENV, log=log, build_attempt=1)
        scopes = summary["diagnostic_source_scopes"]
        self.assertEqual(summary["schema_version"], 8)
        self.assertEqual(
            scopes,
            [
                "android_app_android_test_kotlin",
                "android_app_main_kotlin",
                "android_app_test_kotlin",
                "gradle_kotlin_script",
                "other_kotlin",
                "unknown",
            ],
        )
        self.assertEqual(scopes, sorted(scopes))
        self.assertLessEqual(len(scopes), 6)
        self.assertIs(summary["retryable_http_429"], False)
        encoded = json.dumps(summary, sort_keys=True)
        for leaked in (
            "SYNTHETIC_A",
            "SYNTHETIC_SYMBOL_A",
            "SYNTHETIC_MALFORMED_G",
            "build.gradle.kts",
            "/tmp/",
            "file://",
        ):
            self.assertNotIn(leaked, encoded)
        # Duplicates collapse and output stays bounded.
        repeated = prefix + "\n".join([lines[0]] * 50) + "\n" + suffix
        repeated_summary = build_diagnostic_summary(VALID_ENV, log=repeated, build_attempt=1)
        self.assertEqual(
            repeated_summary["diagnostic_source_scopes"], ["android_app_main_kotlin"]
        )
        # Message text mentioning a scope must not masquerade as a location.
        masquerade = (
            prefix
            + "e: /tmp/SYNTHETIC_OTHER_M.kt:10: could not load app/src/main/kotlin/Foo.kt "
            "SYNTHETIC_SYMBOL_M\n"
            + suffix
        )
        masquerade_summary = build_diagnostic_summary(VALID_ENV, log=masquerade, build_attempt=1)
        self.assertEqual(masquerade_summary["diagnostic_source_scopes"], ["other_kotlin"])
        encoded = json.dumps(masquerade_summary, sort_keys=True)
        self.assertNotIn("SYNTHETIC_OTHER_M", encoded)
        self.assertNotIn("SYNTHETIC_SYMBOL_M", encoded)
        # ANSI and timestamp prefixes are stripped before the `e:` check.
        decorated = (
            prefix
            + "\x1b[31me: app/src/main/kotlin/org/kotoha/SYNTHETIC_ANSI.kt:10: "
            "unresolved reference: SYNTHETIC_ANSI_SYMBOL\n"
            + "2026-01-02T03:04:05Z e: app/src/test/kotlin/org/kotoha/SYNTHETIC_TS.kt:10: "
            "type mismatch: SYNTHETIC_TS_SYMBOL\n"
            + suffix
        )
        decorated_summary = build_diagnostic_summary(VALID_ENV, log=decorated, build_attempt=1)
        self.assertEqual(
            decorated_summary["diagnostic_source_scopes"],
            ["android_app_main_kotlin", "android_app_test_kotlin"],
        )
        encoded = json.dumps(decorated_summary, sort_keys=True)
        self.assertNotIn("SYNTHETIC_ANSI", encoded)
        self.assertNotIn("SYNTHETIC_TS", encoded)

    def test_diagnostic_source_scopes_never_expose_paths_or_secrets(self):
        private_main = "app/src/main/kotlin/org/kotoha/SYNTHETIC_PRIVATE_MAIN_DIR/MainActivity.kt"
        private_url = "https://example.invalid/SYNTHETIC_PRIVATE_URL_SENTINEL"
        secret = "SECRET_SENTINEL_VALUE_XYZ"
        symbol = "SYNTHETIC_SYMBOL_SENTINEL_ABC"
        log = (
            "> Task :app:compileDebugKotlin FAILED\n"
            "FAILURE: Build failed with an exception.\n* What went wrong:\n"
            "Execution failed for task ':app:compileDebugKotlin'.\n"
            "> detail\n"
            f"e: {private_main}: (10, 5): unresolved reference: {symbol} {secret}\n"
            f"e: {private_url}: (11, 4): type mismatch {secret}\n"
            f"e: file:///SYNTHETIC_PRIVATE_PATH/{symbol}.kt:10: syntax error {secret}\n"
            "BUILD FAILED in 5s\n"
        )
        summary = build_diagnostic_summary(VALID_ENV, log=log, build_attempt=1)
        scopes = summary["diagnostic_source_scopes"]
        self.assertEqual(summary["schema_version"], 8)
        self.assertIn("android_app_main_kotlin", scopes)
        self.assertIn("other_kotlin", scopes)
        self.assertIn("unknown", scopes)
        self.assertTrue(
            set(scopes)
            <= {
                "android_app_main_kotlin",
                "android_app_test_kotlin",
                "android_app_android_test_kotlin",
                "gradle_kotlin_script",
                "other_kotlin",
                "unknown",
            }
        )
        self.assertEqual(scopes, sorted(scopes))
        self.assertLessEqual(len(scopes), 6)
        encoded = json.dumps(summary, sort_keys=True)
        for value in (
            private_main,
            private_url,
            secret,
            symbol,
            "MainActivity.kt",
            "SYNTHETIC_PRIVATE",
            "SYNTHETIC_SYMBOL_SENTINEL_ABC",
            "example.invalid",
            "https://",
            "file://",
        ):
            self.assertNotIn(value, encoded)

    def test_diagnostic_source_scopes_empty_when_unavailable_or_no_e_lines(self):
        summary = build_diagnostic_summary(
            VALID_ENV, log=None, build_attempt=1, unavailable_reason="log_too_large",
        )
        self.assertEqual(summary["schema_version"], 8)
        self.assertEqual(summary["diagnostic_source_scopes"], [])
        self.assertEqual(summary["diagnostic_signals"], [])
        self.assertEqual(summary["diagnostic_reference_kinds"], [])
        plain = (
            "> Task :app:compileDebugKotlin FAILED\n"
            "FAILURE: Build failed with an exception.\n* What went wrong:\n"
            "Execution failed for task ':app:compileDebugKotlin'.\n"
            "> Compilation failed without compiler diagnostics.\n"
            "BUILD FAILED in 5s\n"
        )
        summary = build_diagnostic_summary(VALID_ENV, log=plain, build_attempt=1)
        self.assertEqual(summary["diagnostic_source_scopes"], [])
        self.assertEqual(summary["diagnostic_signals"], [])
        self.assertEqual(summary["diagnostic_reference_kinds"], [])
        self.assertEqual(summary["schema_version"], 8)
        # Retry predicate is unchanged: pure 429 carries no e: scopes.
        pure = build_diagnostic_summary(VALID_ENV, log=PURE_429, build_attempt=1)
        self.assertEqual(pure["diagnostic_source_scopes"], [])
        self.assertEqual(pure["diagnostic_signals"], [])
        self.assertEqual(pure["diagnostic_reference_kinds"], [])
        self.assertTrue(pure["retryable_http_429"])
        # Scoped compile failures never become retryable.
        scoped = (
            "> Task :app:compileDebugKotlin FAILED\n"
            "FAILURE: Build failed with an exception.\n* What went wrong:\n"
            "Execution failed for task ':app:compileDebugKotlin'.\n"
            "> detail\n"
            "e: app/src/main/kotlin/org/kotoha/Foo.kt:10: unresolved reference: foo\n"
            "BUILD FAILED in 5s\n"
        )
        scoped_summary = build_diagnostic_summary(VALID_ENV, log=scoped, build_attempt=1)
        self.assertEqual(scoped_summary["diagnostic_source_scopes"], ["android_app_main_kotlin"])
        self.assertIs(scoped_summary["retryable_http_429"], False)
        self.assertFalse(is_dependency_resolution_429(scoped))

    def test_diagnostic_source_sites_schema_v8_fixed_shape_and_unavailable(self):
        prefix = (
            "> Task :app:compileDebugKotlin FAILED\n"
            "FAILURE: Build failed with an exception.\n* What went wrong:\n"
            "Execution failed for task ':app:compileDebugKotlin'.\n"
            "> detail\n"
        )
        suffix = "BUILD FAILED in 5s\n"
        allowed = {
            "main_activity",
            "activity_request_code_pool",
            "android_protected_key_file",
            "model_package_plugin",
            "protected_key_plugin",
            "text_import_plugin",
            "unknown",
        }
        log = prefix + "e: app/src/main/kotlin/org/kotoha/app/MainActivity.kt:10: foo\n" + suffix
        summary = build_diagnostic_summary(VALID_ENV, log=log, build_attempt=1)
        self.assertEqual(summary["schema_version"], 8)
        sites = summary["diagnostic_source_sites"]
        self.assertEqual(sites, [{"source_id": "main_activity", "line": 10}])
        # A non-unresolved message contributes no reference kinds.
        self.assertEqual(summary["diagnostic_reference_kinds"], [])
        for site in sites:
            self.assertEqual(set(site.keys()), {"source_id", "line"})
            self.assertIn(site["source_id"], allowed)
            self.assertIs(type(site["line"]), int)
            self.assertGreaterEqual(site["line"], 1)
            self.assertLessEqual(site["line"], 1000000)
        self.assertEqual(sites, sorted(sites, key=lambda s: (s["source_id"], s["line"])))
        # Unavailable summaries carry an empty fixed list.
        unavailable = build_diagnostic_summary(
            VALID_ENV, log=None, build_attempt=1, unavailable_reason="log_too_large",
        )
        self.assertEqual(unavailable["schema_version"], 8)
        self.assertEqual(unavailable["diagnostic_source_sites"], [])
        self.assertEqual(unavailable["diagnostic_source_scopes"], [])
        self.assertEqual(unavailable["diagnostic_signals"], [])
        self.assertEqual(unavailable["diagnostic_reference_kinds"], [])
        encoded = json.dumps(unavailable, sort_keys=True)
        self.assertNotIn("MainActivity", encoded)
        # No e: lines means no sites but schema stays v8.
        plain = prefix.replace("> detail\n", "> Compilation failed.\n") + suffix
        plain_summary = build_diagnostic_summary(VALID_ENV, log=plain, build_attempt=1)
        self.assertEqual(plain_summary["schema_version"], 8)
        self.assertEqual(plain_summary["diagnostic_source_sites"], [])
        self.assertEqual(plain_summary["diagnostic_reference_kinds"], [])
        pure = build_diagnostic_summary(VALID_ENV, log=PURE_429, build_attempt=1)
        self.assertEqual(pure["schema_version"], 8)
        self.assertEqual(pure["diagnostic_source_sites"], [])
        self.assertEqual(pure["diagnostic_reference_kinds"], [])
        self.assertTrue(pure["retryable_http_429"])

    def test_diagnostic_source_sites_canonical_main_files_and_prefix_variants(self):
        prefix = (
            "> Task :app:compileDebugKotlin FAILED\n"
            "FAILURE: Build failed with an exception.\n* What went wrong:\n"
            "Execution failed for task ':app:compileDebugKotlin'.\n"
            "> detail\n"
        )
        suffix = "BUILD FAILED in 5s\n"
        cases = (
            ("app/src/main/kotlin/org/kotoha/app/MainActivity.kt", 10, "main_activity"),
            ("app/src/main/kotlin/org/kotoha/app/ActivityRequestCodePool.kt", 11, "activity_request_code_pool"),
            ("app/src/main/kotlin/org/kotoha/app/AndroidProtectedKeyFile.kt", 12, "android_protected_key_file"),
            ("app/src/main/kotlin/org/kotoha/app/ModelPackagePlugin.kt", 13, "model_package_plugin"),
            ("app/src/main/kotlin/org/kotoha/app/ProtectedKeyPlugin.kt", 14, "protected_key_plugin"),
            ("app/src/main/kotlin/org/kotoha/app/TextImportPlugin.kt", 15, "text_import_plugin"),
        )
        for rel, line_no, expected in cases:
            with self.subTest(rel=rel):
                log = prefix + f"e: {rel}:{line_no}: unresolved reference: SYNTHETIC_SYMBOL_X\n" + suffix
                summary = build_diagnostic_summary(VALID_ENV, log=log, build_attempt=1)
                self.assertEqual(summary["schema_version"], 8)
                self.assertEqual(
                    summary["diagnostic_source_sites"],
                    [{"source_id": expected, "line": line_no}],
                )
                encoded = json.dumps(summary, sort_keys=True)
                self.assertNotIn("SYNTHETIC_SYMBOL_X", encoded)
                self.assertNotIn(rel.split("/")[-1], encoded)
        variants = (
            (
                "e: file:///home/user/project/app/src/main/kotlin/org/kotoha/app/MainActivity.kt:21: foo",
                "main_activity",
                21,
            ),
            (
                "e: C:\\Users\\syn\\project\\app\\src\\main\\kotlin\\org\\kotoha\\app\\TextImportPlugin.kt:22: foo",
                "text_import_plugin",
                22,
            ),
            (
                "e: ./app/src/main/kotlin/org/kotoha/app/ProtectedKeyPlugin.kt: (23, 2): foo",
                "protected_key_plugin",
                23,
            ),
            (
                "e: app/src/main/kotlin/org/kotoha/app/ModelPackagePlugin.kt:24:5: foo",
                "model_package_plugin",
                24,
            ),
        )
        for line, expected, line_no in variants:
            with self.subTest(line=line[:50]):
                summary = build_diagnostic_summary(VALID_ENV, log=prefix + line + "\n" + suffix, build_attempt=1)
                self.assertEqual(summary["schema_version"], 8)
                self.assertEqual(summary["diagnostic_source_sites"], [{"source_id": expected, "line": line_no}])
                encoded = json.dumps(summary, sort_keys=True)
                self.assertNotIn("SYNTHETIC", encoded)

    def test_diagnostic_source_sites_unknown_and_malformed_paths(self):
        prefix = (
            "> Task :app:compileDebugKotlin FAILED\n"
            "FAILURE: Build failed with an exception.\n* What went wrong:\n"
            "Execution failed for task ':app:compileDebugKotlin'.\n"
            "> detail\n"
        )
        suffix = "BUILD FAILED in 5s\n"
        # Canonical locations outside the allowlisted main files map to unknown.
        unknown_lines = (
            "e: app/src/main/kotlin/org/kotoha/app/SYNTHETIC_PRIVATE_MAIN_UNKNOWN.kt:10: foo SYNTHETIC_SYMBOL_A",
            "e: app/src/main/kotlin/com/example/MainActivity.kt:20: foo",
            "e: app/src/main/kotlin/org/kotoha/other/MainActivity.kt:21: foo",
            "e: app/src/test/kotlin/org/kotoha/SYNTHETIC_PRIVATE_TEST.kt:11: foo",
            "e: app/src/androidTest/kotlin/org/kotoha/SYNTHETIC_PRIVATE_AT.kt:12: foo",
            "e: build.gradle.kts:13: foo",
            "e: file:///tmp/SYNTHETIC_PRIVATE_OTHER.kt:14: foo",
            "e: /SYNTHETIC_PRIVATE_PATH/Other.kt: (15, 4): foo",
            "e: https://example.invalid/SYNTHETIC_PRIVATE_URL_SENTINEL.kt:16: foo SECRET_SENTINEL_VALUE",
            "e: /tmp/SYNTHETIC_PRIVATE.java:17: foo",
            "e: :18: message without path SYNTHETIC_NOVEL_TOKEN",
            "e: file::19: foo",
        )
        for line in unknown_lines:
            with self.subTest(line=line[:50]):
                summary = build_diagnostic_summary(VALID_ENV, log=prefix + line + "\n" + suffix, build_attempt=1)
                self.assertEqual(summary["schema_version"], 8)
                sites = summary["diagnostic_source_sites"]
                self.assertEqual(len(sites), 1)
                self.assertEqual(sites[0]["source_id"], "unknown")
                self.assertIs(type(sites[0]["line"]), int)
                self.assertGreaterEqual(sites[0]["line"], 1)
                encoded = json.dumps(summary, sort_keys=True)
                for leaked in (
                    "SYNTHETIC_PRIVATE",
                    "SYNTHETIC_SYMBOL_A",
                    "SYNTHETIC_NOVEL_TOKEN",
                    "SECRET_SENTINEL_VALUE",
                    "example.invalid",
                    "https://",
                    "file://",
                    "/tmp/",
                    "Other.kt",
                    "build.gradle.kts",
                ):
                    self.assertNotIn(leaked, encoded)
                self.assertNotIn(line, encoded)
        # Lines without a canonical location separator produce no sites.
        nosite_lines = (
            "e:",
            "e: ",
            "e: some entirely novel location without numbers SYNTHETIC_NOVEL_TOKEN",
            "e: /tmp/SYNTHETIC_MALFORMED.kt without location separator",
            "> e: app/src/main/kotlin/org/kotoha/app/MainActivity.kt:10: foo",
            "w: app/src/main/kotlin/org/kotoha/app/MainActivity.kt:10: foo",
            "app/src/main/kotlin/org/kotoha/app/MainActivity.kt:10: foo",
        )
        for line in nosite_lines:
            with self.subTest(line=line[:50]):
                summary = build_diagnostic_summary(VALID_ENV, log=prefix + line + "\n" + suffix, build_attempt=1)
                self.assertEqual(summary["diagnostic_source_sites"], [])
                self.assertEqual(summary["schema_version"], 8)

    def test_diagnostic_source_sites_line_bounds_and_formats(self):
        prefix = (
            "> Task :app:compileDebugKotlin FAILED\n"
            "FAILURE: Build failed with an exception.\n* What went wrong:\n"
            "Execution failed for task ':app:compileDebugKotlin'.\n"
            "> detail\n"
        )
        suffix = "BUILD FAILED in 5s\n"
        base = "app/src/main/kotlin/org/kotoha/app/MainActivity.kt"
        # Equivalent location spellings yield the same bounded line.
        for line, expected in (
            (f"e: {base}:10: foo", 10),
            (f"e: {base}:10:5: foo", 10),
            (f"e: {base}: (10, 5): foo", 10),
            (f"e: {base}:1: foo", 1),
            (f"e: {base}:1000000: foo", 1000000),
        ):
            with self.subTest(line=line):
                summary = build_diagnostic_summary(VALID_ENV, log=prefix + line + "\n" + suffix, build_attempt=1)
                self.assertEqual(
                    summary["diagnostic_source_sites"], [{"source_id": "main_activity", "line": expected}]
                )
        # Out-of-bounds lines are dropped, never emitted.
        for line in (
            f"e: {base}:0: foo",
            f"e: {base}:0:5: foo",
            f"e: {base}: (0, 5): foo",
            f"e: {base}:1000001: foo",
            f"e: {base}:9999999999: foo",
        ):
            with self.subTest(line=line):
                summary = build_diagnostic_summary(VALID_ENV, log=prefix + line + "\n" + suffix, build_attempt=1)
                self.assertEqual(summary["diagnostic_source_sites"], [])
                encoded = json.dumps(summary, sort_keys=True)
                self.assertNotIn("9999999999", encoded)
                self.assertNotIn("1000001", encoded)

    def test_diagnostic_source_sites_cap_dedup_sorted_and_non_e_ignored(self):
        prefix = (
            "> Task :app:compileDebugKotlin FAILED\n"
            "FAILURE: Build failed with an exception.\n* What went wrong:\n"
            "Execution failed for task ':app:compileDebugKotlin'.\n"
            "> detail\n"
        )
        suffix = "BUILD FAILED in 5s\n"
        base = "app/src/main/kotlin/org/kotoha/app/MainActivity.kt"
        # Deduplication collapses repeats.
        repeated = prefix + "\n".join([f"e: {base}:10: foo"] * 50) + "\n" + suffix
        repeated_summary = build_diagnostic_summary(VALID_ENV, log=repeated, build_attempt=1)
        self.assertEqual(repeated_summary["diagnostic_source_sites"], [{"source_id": "main_activity", "line": 10}])
        # Cap at 16 keeps the smallest sorted entries.
        many = "\n".join(f"e: {base}:{n}: foo" for n in range(1, 31))
        capped = build_diagnostic_summary(VALID_ENV, log=prefix + many + "\n" + suffix, build_attempt=1)
        sites = capped["diagnostic_source_sites"]
        self.assertEqual(len(sites), 16)
        self.assertEqual(sites, sorted(sites, key=lambda s: (s["source_id"], s["line"])))
        self.assertEqual([s["line"] for s in sites], list(range(1, 17)))
        self.assertEqual(capped["schema_version"], 8)
        # Mixed IDs stay sorted by (source_id, line).
        mixed = prefix + f"e: {base}:30: foo\n" + "e: /tmp/SYNTHETIC_OTHER_Z.kt:5: foo\n" + suffix
        mixed_summary = build_diagnostic_summary(VALID_ENV, log=mixed, build_attempt=1)
        self.assertEqual(
            mixed_summary["diagnostic_source_sites"],
            [{"source_id": "main_activity", "line": 30}, {"source_id": "unknown", "line": 5}],
        )
        # Non-e: lines never contribute sites or signals.
        non_e = (
            "> e: app/src/main/kotlin/org/kotoha/app/MainActivity.kt:10: foo",
            "w: app/src/main/kotlin/org/kotoha/app/MainActivity.kt:10: foo",
            "e : app/src/main/kotlin/org/kotoha/app/MainActivity.kt:10: foo",
            "error: app/src/main/kotlin/org/kotoha/app/MainActivity.kt:10: foo",
        )
        for line in non_e:
            with self.subTest(line=line[:40]):
                summary = build_diagnostic_summary(VALID_ENV, log=prefix + line + "\n" + suffix, build_attempt=1)
                self.assertEqual(summary["diagnostic_source_sites"], [])
                self.assertEqual(summary["diagnostic_signals"], [])

    def test_diagnostic_source_sites_never_expose_sentinels(self):
        private_main = "app/src/main/kotlin/org/kotoha/app/SYNTHETIC_PRIVATE_MAIN_DIR/MainActivity.kt"
        private_real = "app/src/main/kotlin/org/kotoha/app/MainActivity.kt"
        private_url = "https://example.invalid/SYNTHETIC_PRIVATE_URL_SENTINEL"
        secret = "SECRET_SENTINEL_VALUE_XYZ"
        symbol = "SYNTHETIC_SYMBOL_SENTINEL_ABC"
        command = "SYNTHETIC_COMMAND_SENTINEL --secret"
        log = (
            "> Task :app:compileDebugKotlin FAILED\n"
            "FAILURE: Build failed with an exception.\n* What went wrong:\n"
            "Execution failed for task ':app:compileDebugKotlin'.\n"
            "> detail\n"
            f"e: {private_real}: (10, 5): unresolved reference: {symbol} {secret}\n"
            f"e: {private_main}:11: type mismatch {secret}\n"
            f"e: {private_url}:12: foo {secret}\n"
            f"e: file:///SYNTHETIC_PRIVATE_PATH/{symbol}.kt:13: foo {secret}\n"
            f"{command}\n"
            "BUILD FAILED in 5s\n"
        )
        summary = build_diagnostic_summary(VALID_ENV, log=log, build_attempt=1)
        self.assertEqual(summary["schema_version"], 8)
        sites = summary["diagnostic_source_sites"]
        self.assertLessEqual(len(sites), 16)
        self.assertEqual(sites, sorted(sites, key=lambda s: (s["source_id"], s["line"])))
        self.assertEqual(len(sites), len({(s["source_id"], s["line"]) for s in sites}))
        for site in sites:
            self.assertEqual(set(site.keys()), {"source_id", "line"})
            self.assertIn(
                site["source_id"],
                {
                    "main_activity",
                    "activity_request_code_pool",
                    "android_protected_key_file",
                    "model_package_plugin",
                    "protected_key_plugin",
                    "text_import_plugin",
                    "unknown",
                },
            )
            self.assertIs(type(site["line"]), int)
            self.assertGreaterEqual(site["line"], 1)
            self.assertLessEqual(site["line"], 1000000)
        encoded = json.dumps(summary, sort_keys=True)
        for value in (
            private_main,
            private_url,
            secret,
            symbol,
            command,
            "MainActivity.kt",
            "SYNTHETIC_PRIVATE",
            "SYNTHETIC_SYMBOL_SENTINEL_ABC",
            "SYNTHETIC_COMMAND_SENTINEL",
            "example.invalid",
            "https://",
            "file://",
        ):
            self.assertNotIn(value, encoded)

    def test_diagnostic_reference_kinds_use_closed_mapping(self):
        prefix = (
            "> Task :app:compileDebugKotlin FAILED\n"
            "FAILURE: Build failed with an exception.\n* What went wrong:\n"
            "Execution failed for task ':app:compileDebugKotlin'.\n"
            "> detail\n"
        )
        suffix = "BUILD FAILED in 5s\n"
        base = "app/src/main/kotlin/org/kotoha/app/MainActivity.kt"
        cases = (
            ("Os", "os_type"),
            ("OsConstants", "os_constants_type"),
            ("open", "os_method_open"),
            ("unlink", "os_method_unlink"),
            ("close", "os_method_close"),
            ("read", "os_method_read"),
            ("write", "os_method_write"),
            ("fsync", "os_method_fsync"),
            ("lstat", "os_method_lstat"),
            ("fstat", "os_method_fstat"),
            ("rename", "os_method_rename"),
            ("O_RDONLY", "os_flag_o_rdonly"),
            ("O_WRONLY", "os_flag_o_wronly"),
            ("O_CREAT", "os_flag_o_creat"),
            ("O_EXCL", "os_flag_o_excl"),
            ("O_CLOEXEC", "os_flag_o_cloexec"),
            ("O_NOFOLLOW", "os_flag_o_nofollow"),
            ("O_NONBLOCK", "os_flag_o_nonblock"),
            ("O_DIRECTORY", "os_flag_o_directory"),
            ("EEXIST", "errno_eexist"),
            ("ENOENT", "errno_enoent"),
            ("or", "kotlin_infix_or"),
            ("SYNTHETIC_NOVEL_TOKEN_XYZ", "other_identifier"),
        )
        self.assertEqual(len({kind for _, kind in cases}), len(cases))
        for token, expected_kind in cases:
            diagnostics = (
                f"e: {base}:10: unresolved reference: {token}\n",
                f"e: {base}:10:1 Unresolved reference '{token}'.\n",
            )
            for diagnostic in diagnostics:
                with self.subTest(token=token, diagnostic=diagnostic[:80]):
                    log = prefix + diagnostic + suffix
                    summary = build_diagnostic_summary(VALID_ENV, log=log, build_attempt=1)
                    self.assertEqual(summary["schema_version"], 8)
                    records = summary["diagnostic_reference_kinds"]
                    self.assertEqual(
                        records,
                        [{"source_id": "main_activity", "line": 10, "kind": expected_kind}],
                    )
                    self.assertTrue(set(record["kind"] for record in records) <= _DIAGNOSTIC_REFERENCE_KINDS_ALLOWED)
                    if token.startswith("SYNTHETIC"):
                        self.assertNotIn(token, json.dumps(summary, sort_keys=True))

    def test_diagnostic_reference_kinds_require_canonical_messages_and_locations(self):
        prefix = (
            "> Task :app:compileDebugKotlin FAILED\n"
            "FAILURE: Build failed with an exception.\n* What went wrong:\n"
            "Execution failed for task ':app:compileDebugKotlin'.\n"
            "> detail\n"
        )
        suffix = "BUILD FAILED in 5s\n"
        base = "app/src/main/kotlin/org/kotoha/app/MainActivity.kt"
        invalid = (
            f"e: {base}:10: type mismatch: inferred type is Int",
            f"e: {base}:10: unresolved reference",
            f"e: {base}:10: unresolved reference Os",
            f"e: {base}:10: unresolved reference: Os extra",
            f"e: {base}:10: unresolved reference: ../private/path",
            f"e: {base}:10:1 Unresolved reference Os.",
            f"e: {base}:10:1 Unresolved reference 'Os'",
            f"e: {base}:10:1 Unresolved reference 'Os' extra.",
            f"e: {base}:10:1 Unresolved reference '../private/path'.",
            f"e: {base}:0: unresolved reference: Os",
            f"e: {base}:1000001: unresolved reference: Os",
            f"e: {base} without location separator",
            f"> e: {base}:10: unresolved reference: Os",
            f"w: {base}:10: unresolved reference: Os",
        )
        for line in invalid:
            with self.subTest(line=line[:60]):
                summary = build_diagnostic_summary(
                    VALID_ENV, log=prefix + line + "\n" + suffix, build_attempt=1
                )
                self.assertEqual(summary["diagnostic_reference_kinds"], [])

    def test_diagnostic_reference_kinds_sort_cap_and_redact(self):
        prefix = (
            "> Task :app:compileDebugKotlin FAILED\n"
            "FAILURE: Build failed with an exception.\n* What went wrong:\n"
            "Execution failed for task ':app:compileDebugKotlin'.\n"
            "> detail\n"
        )
        suffix = "BUILD FAILED in 5s\n"
        base = "app/src/main/kotlin/org/kotoha/app/MainActivity.kt"
        entries = [f"e: {base}:{line}: unresolved reference: Os" for line in range(30, 0, -1)]
        entries.extend((entries[9], entries[9]))
        summary = build_diagnostic_summary(
            VALID_ENV, log=prefix + "\n".join(entries) + "\n" + suffix, build_attempt=1
        )
        records = summary["diagnostic_reference_kinds"]
        self.assertEqual(len(records), 16)
        self.assertEqual(records, sorted(records, key=lambda row: (row["source_id"], row["line"], row["kind"])))
        self.assertEqual([row["line"] for row in records], list(range(1, 17)))

        private_path = "file:///tmp/SYNTHETIC_PRIVATE_PATH.kt"
        private_symbol = "SYNTHETIC_PRIVATE_SYMBOL"
        line = f"e: {private_path}:17: unresolved reference: {private_symbol}"
        unknown = build_diagnostic_summary(
            VALID_ENV, log=prefix + line + "\n" + suffix, build_attempt=1
        )
        self.assertEqual(
            unknown["diagnostic_reference_kinds"],
            [{"source_id": "unknown", "line": 17, "kind": "other_identifier"}],
        )
        encoded = json.dumps(unknown, sort_keys=True)
        for value in (private_path, private_symbol, "SYNTHETIC_PRIVATE", "file://", "/tmp/"):
            self.assertNotIn(value, encoded)

        two_kinds = (
            prefix
            + f"e: {base}:10: unresolved reference: unlink\n"
            + f"e: {base}:10: unresolved reference: open\n"
            + suffix
        )
        ordered = build_diagnostic_summary(VALID_ENV, log=two_kinds, build_attempt=1)
        self.assertEqual(
            ordered["diagnostic_reference_kinds"],
            [
                {"source_id": "main_activity", "line": 10, "kind": "os_method_open"},
                {"source_id": "main_activity", "line": 10, "kind": "os_method_unlink"},
            ],
        )

class AndroidInstrumentationCaptureTests(unittest.TestCase):
    def test_overflow_is_drained_but_not_stored_or_forwarded_and_keeps_status(self):
        with TemporaryDirectory() as directory:
            root = Path(directory)
            counter = root / "calls"
            output = b"SENTINEL" + b"x" * 9
            script = (
                "from pathlib import Path; import sys; "
                "p=Path(sys.argv[1]); p.write_text((p.read_text() if p.exists() else '')+'x'); "
                f"sys.stdout.buffer.write({output!r}); sys.exit(17)"
            )
            stdout, stderr = StringIO(), StringIO()
            with redirect_stdout(stdout), redirect_stderr(stderr):
                result = run_instrumentation_with_429_retries(
                    [sys.executable, "-c", script, str(counter)],
                    max_attempts=3,
                    retry_backoff_seconds=0,
                    max_log_bytes=16,
                )

            self.assertEqual(result, 17)
            self.assertEqual(counter.read_text(encoding="utf-8"), "x")
            self.assertEqual({path.name for path in root.iterdir()}, {"calls"})
            self.assertEqual(stdout.getvalue(), "")
            self.assertNotIn("SENTINEL", stderr.getvalue())
            self.assertIn("capture unavailable; not retrying", stderr.getvalue())

    def test_pure_429_retries_with_configured_backoff_and_no_raw_output(self):
        with TemporaryDirectory() as directory:
            counter = Path(directory) / "calls"
            script = (
                "from pathlib import Path; import sys; "
                "p=Path(sys.argv[1]); p.write_text((p.read_text() if p.exists() else '')+'x'); "
                f"sys.stdout.write({PURE_429!r}); sys.exit(17)"
            )
            stdout, stderr = StringIO(), StringIO()
            with (
                patch("tools.android_gradle_429.time.sleep") as sleep,
                redirect_stdout(stdout),
                redirect_stderr(stderr),
            ):
                result = run_instrumentation_with_429_retries(
                    [sys.executable, "-c", script, str(counter)],
                    max_attempts=3,
                    retry_backoff_seconds=7,
                    max_log_bytes=4 * 1024 * 1024,
                )

            self.assertEqual(result, 17)
            self.assertEqual(counter.read_text(encoding="utf-8"), "xxx")
            self.assertEqual([call.args for call in sleep.call_args_list], [(7,), (14,)])
            self.assertEqual(stdout.getvalue(), "")
            self.assertEqual(stderr.getvalue().count("HTTP 429 provider=maven_central\n"), 3)
            self.assertNotIn("protobuf-java", stderr.getvalue())
            self.assertNotIn("repo.maven.apache.org", stderr.getvalue())
            self.assertEqual(stderr.getvalue().count("retrying after backoff"), 2)
            self.assertIn("retry limit reached", stderr.getvalue())

    def test_unrelated_failure_and_capture_loss_are_non_retryable(self):
        for result_tuple, expected_message in (
            ((23, b"SYNTHETIC_PRIVATE_SENTINEL", None), "category=unknown; not retrying"),
            ((17, b"SYNTHETIC_PRIVATE_SENTINEL", "capture_failure"), "capture unavailable"),
        ):
            with self.subTest(expected_message=expected_message):
                stdout, stderr = StringIO(), StringIO()
                with (
                    patch(
                        "tools.android_gradle_429.capture_command",
                        return_value=result_tuple,
                    ) as capture,
                    patch("tools.android_gradle_429.time.sleep") as sleep,
                    redirect_stdout(stdout),
                    redirect_stderr(stderr),
                ):
                    result = run_instrumentation_with_429_retries(
                        ["synthetic-gradle"],
                        max_attempts=3,
                        retry_backoff_seconds=30,
                        max_log_bytes=64,
                    )

                self.assertEqual(result, result_tuple[0])
                capture.assert_called_once_with(["synthetic-gradle"], max_bytes=64)
                sleep.assert_not_called()
                self.assertEqual(stdout.getvalue(), "")
                self.assertNotIn("SYNTHETIC_PRIVATE_SENTINEL", stderr.getvalue())
                self.assertIn(expected_message, stderr.getvalue())

    def test_instrumentation_cli_suppresses_output_and_preserves_child_status(self):
        command = [
            sys.executable, "-c",
            "import sys; sys.stdout.write('SYNTHETIC_PRIVATE_SENTINEL'); sys.exit(19)",
        ]
        stdout, stderr = StringIO(), StringIO()
        with redirect_stdout(stdout), redirect_stderr(stderr):
            result = main([
                "android_gradle_429.py", "instrumentation",
                "--max-attempts", "1",
                "--retry-backoff-seconds", "0",
                "--max-log-bytes", "64",
                "--", *command,
            ])

        self.assertEqual(result, 19)
        self.assertEqual(stdout.getvalue(), "")
        self.assertNotIn("SYNTHETIC_PRIVATE_SENTINEL", stderr.getvalue())
        self.assertIn(
            "instrumentation failure category=unknown; not retrying", stderr.getvalue()
        )


class AndroidInstrumentationFailureSummaryTests(unittest.TestCase):
    """Synthetic-only checks for the minimal fixed-category failure summary."""

    def test_fixed_fields_and_allowlisted_category(self):
        summary = build_instrumentation_failure_summary(
            VALID_ENV, suite="android-existing", log=PURE_429
        )
        self.assertEqual(
            summary,
            {
                "schema_version": 2,
                "run_id": 123456,
                "attempt": 2,
                "sha": "a" * 40,
                "suite": "android-existing",
                "category": "dependency_resolution_http_429",
            },
        )
        self.assertEqual(
            set(summary),
            {"schema_version", "run_id", "attempt", "sha", "suite", "category"},
        )
        self.assertIn(summary["suite"], _INSTRUMENTATION_SUITES)
        self.assertIn(summary["category"], _INSTRUMENTATION_CATEGORIES)

    def test_gradle_invocation_failed_and_unknown_use_only_fixed_enums(self):
        failing = (
            "> Task :app:connectedDebugAndroidTest FAILED\n"
            "FAILURE: Build failed with an exception.\n"
            "SYNTHETIC_PRIVATE_SENTINEL detail\n"
            "BUILD FAILED in 5s\n"
        )
        summary = build_instrumentation_failure_summary(
            VALID_ENV, suite="android-existing", log=failing
        )
        self.assertEqual(summary["category"], "gradle_invocation_failed")
        self.assertEqual(summary["schema_version"], 2)
        encoded = json.dumps(summary)
        self.assertNotIn("SYNTHETIC_PRIVATE_SENTINEL", encoded)
        self.assertNotIn("connectedDebugAndroidTest", encoded)
        self.assertNotIn("test_failure", encoded)
        for log in (
            "synthetic noise without markers\n",
            "",
            "   \n",
            "MainActivityPrivacyTest > secureFlag FAILED\n",
            "arbitrary FAILED text without markers\n",
            "FAILED\n",
        ):
            with self.subTest(log=repr(log)[:20]):
                self.assertEqual(
                    _classify_instrumentation_category(log), "unknown"
                )
                unknown = build_instrumentation_failure_summary(
                    VALID_ENV, suite="android-protected-key", log=log
                )
                self.assertEqual(unknown["category"], "unknown")
                self.assertEqual(unknown["suite"], "android-protected-key")
                self.assertNotIn("test_failure", json.dumps(unknown))

    def test_android_test_java_file_descriptor_mismatch_has_fixed_category(self):
        private = "SYNTHETIC_PRIVATE_PATH_SENTINEL"
        log = (
            "> Task :app:compileDebugAndroidTestJavaWithJavac FAILED\n"
            f"/runner/{private}/ModelPackageTest.java:12: error: incompatible types: "
            "FileDescriptor cannot be converted to int\n"
            f"/runner/{private}/ModelPackageTest.java:13: error: incompatible types: "
            "int cannot be converted to FileDescriptor\n"
            "FAILURE: Build failed with an exception.\n\n"
            "* What went wrong:\n"
            "Execution failed for task ':app:compileDebugAndroidTestJavaWithJavac'.\n"
            "> Compilation failed; see compiler output below.\n"
            "BUILD FAILED in 11s\n"
        )
        self.assertEqual(
            _classify_instrumentation_category(log),
            "android_test_java_file_descriptor_mismatch",
        )
        summary = build_instrumentation_failure_summary(
            VALID_ENV, suite="android-existing", log=log
        )
        self.assertEqual(
            summary["category"], "android_test_java_file_descriptor_mismatch"
        )
        encoded = json.dumps(summary)
        self.assertEqual(summary["schema_version"], 2)
        for forbidden in (private, "ModelPackageTest", "FileDescriptor", "/runner/"):
            self.assertNotIn(forbidden, encoded)
        self.assertNotIn("android_test_java_file_descriptor_mismatch", log)

    def test_source_echo_with_mismatch_phrases_is_not_a_type_diagnostic(self):
        private = "SYNTHETIC_PRIVATE_PATH_SENTINEL"
        log = (
            "> Task :app:compileDebugAndroidTestJavaWithJavac FAILED\n"
            f"/runner/{private}/ModelPackageTest.java:12: error: cannot find symbol\n"
            "    String marker = \"incompatible types: FileDescriptor cannot be "
            "converted to int; incompatible types: int cannot be converted to "
            "FileDescriptor\";\n"
            "FAILURE: Build failed with an exception.\n"
            "* What went wrong:\n"
            "Execution failed for task ':app:compileDebugAndroidTestJavaWithJavac'.\n"
            "BUILD FAILED in 1s\n"
        )
        self.assertEqual(
            _classify_instrumentation_category(log),
            "android_test_java_compile_failed",
        )
        summary = build_instrumentation_failure_summary(
            VALID_ENV, suite="android-existing", log=log
        )
        self.assertEqual(summary["category"], "android_test_java_compile_failed")
        self.assertNotIn(private, json.dumps(summary))

    def test_java_compile_failure_carries_bounded_structured_diagnostics(self):
        private = "SYNTHETIC_PRIVATE_PATH_SENTINEL"
        log = (
            "> Task :app:compileDebugAndroidTestJavaWithJavac FAILED\n"
            f"/runner/{private}/MainActivityBackupRouteTest.java:42: error: "
            "cannot find symbol\n"
            "  symbol:   method sendStringSync(String)\n"
            "  location: variable getInstrumentation of type Instrumentation\n"
            f"/runner/{private}/MainActivityBackupRouteTest.java:42: error: "
            "cannot find symbol\n"
            "FAILURE: Build failed with an exception.\n\n"
            "* What went wrong:\n"
            "Execution failed for task ':app:compileDebugAndroidTestJavaWithJavac'.\n"
            "> Compilation failed; see compiler output below.\n"
            "BUILD FAILED in 3s\n"
        )
        summary = build_instrumentation_failure_summary(
            VALID_ENV, suite="android-existing", log=log
        )
        self.assertEqual(summary["category"], "android_test_java_compile_failed")
        self.assertEqual(
            summary["java_diagnostics"],
            [
                {
                    "file": "MainActivityBackupRouteTest.java",
                    "line": 42,
                    "kind": "cannot find symbol",
                    "symbol": "method sendStringSync",
                }
            ],
        )
        encoded = json.dumps(summary)
        self.assertNotIn(private, encoded)
        self.assertNotIn("/runner/", encoded)

    def test_java_diagnostics_do_not_borrow_next_errors_symbol(self):
        log = (
            "> Task :app:compileDebugAndroidTestJavaWithJavac FAILED\n"
            "/runner/Foo.java:4: error: cannot find symbol\n"
            "/runner/Foo.java:5: error: cannot find symbol\n"
            "  symbol:   class Bar\n"
            "FAILURE: Build failed with an exception.\n\n"
            "* What went wrong:\n"
            "Execution failed for task ':app:compileDebugAndroidTestJavaWithJavac'.\n"
            "> Compilation failed; see compiler output below.\n"
            "BUILD FAILED in 3s\n"
        )
        summary = build_instrumentation_failure_summary(
            VALID_ENV, suite="android-existing", log=log
        )
        self.assertEqual(
            summary["java_diagnostics"],
            [
                {"file": "Foo.java", "line": 4, "kind": "cannot find symbol"},
                {
                    "file": "Foo.java",
                    "line": 5,
                    "kind": "cannot find symbol",
                    "symbol": "class Bar",
                },
            ],
        )

    def test_java_diagnostics_emit_only_canonical_kinds(self):
        private = "SYNTHETIC_PRIVATE_RECORD_SENTINEL"
        log = (
            "> Task :app:compileDebugAndroidTestJavaWithJavac FAILED\n"
            f"/runner/Foo.java:1: error: Customer {private} (private record)\n"
            "/runner/Foo.java:5: error: cannot assign a value to final "
            "variable x\n"
            "##[error]/runner/Foo.java:2: error: no suitable method found "
            "for foo(java.lang.String,int)\n"
            "  symbol:   method bar(java.lang.String)\n"
            "FAILURE: Build failed with an exception.\n\n"
            "* What went wrong:\n"
            "Execution failed for task ':app:compileDebugAndroidTestJavaWithJavac'.\n"
            "> Compilation failed; see compiler output below.\n"
            "BUILD FAILED in 3s\n"
        )
        summary = build_instrumentation_failure_summary(
            VALID_ENV, suite="android-existing", log=log
        )
        self.assertEqual(
            summary["java_diagnostics"],
            [
                {"file": "Foo.java", "line": 1, "kind": "other"},
                {
                    "file": "Foo.java",
                    "line": 5,
                    "kind": "cannot assign a value to final variable",
                },
                {
                    "file": "Foo.java",
                    "line": 2,
                    "kind": "no suitable method found for",
                    "symbol": "method bar",
                },
            ],
        )
        self.assertNotIn(private, json.dumps(summary))

    def test_android_test_compiler_categories_require_matching_complete_task_summary(self):
        java_failure = (
            "> Task :app:compileDebugAndroidTestJavaWithJavac FAILED\n"
            "* What went wrong:\n"
            "Execution failed for task ':app:compileDebugAndroidTestJavaWithJavac'.\n"
            "BUILD FAILED in 2s\n"
        )
        self.assertEqual(
            _classify_instrumentation_category(java_failure),
            "android_test_java_compile_failed",
        )
        for malformed in (
            java_failure.replace("BUILD FAILED in 2s", "BUILD FAILED"),
            java_failure.replace("compileDebugAndroidTestJavaWithJavac", "compileDebugJavaWithJavac"),
            java_failure.replace("Execution failed for task", "Execution failed elsewhere"),
            java_failure + "> Task :app:test FAILED\n",
        ):
            with self.subTest(log=malformed):
                self.assertNotEqual(
                    _classify_instrumentation_category(malformed),
                    "android_test_java_compile_failed",
                )

    def test_unavailable_and_missing_evidence_map_to_unknown(self):
        for kwargs in (
            {"log": None, "unavailable_reason": "capture_failure"},
            {"log": None, "unavailable_reason": "log_too_large"},
            {"log": None, "unavailable_reason": "invalid_encoding"},
            {"log": None, "unavailable_reason": "wrapper_terminated"},
            {"log": None},
        ):
            with self.subTest(kwargs=kwargs):
                summary = build_instrumentation_failure_summary(
                    VALID_ENV, suite="android-existing", **kwargs
                )
                self.assertEqual(summary["category"], "unknown")

    def test_rejects_bad_suite_and_metadata(self):
        with self.assertRaises(ValueError):
            build_instrumentation_failure_summary(
                VALID_ENV, suite="not-allowlisted", log="synthetic"
            )
        for bad in ({"KOTOHA_GITHUB_SHA": "short"}, {"KOTOHA_GITHUB_RUN_ID": "0"}):
            env = dict(VALID_ENV)
            env.update(bad)
            with self.subTest(bad=bad), self.assertRaises(ValueError):
                build_instrumentation_failure_summary(
                    env, suite="android-existing", log="synthetic"
                )

    def test_runner_writes_sanitized_summary_and_preserves_status(self):
        private = "SYNTHETIC_PRIVATE_PATH_SENTINEL"
        failing = (
            "> Task :app:connectedDebugAndroidTest FAILED\n"
            "FAILURE: Build failed with an exception.\n"
            f"synthetic {private} detail\n"
            "BUILD FAILED in 5s\n"
        )
        with TemporaryDirectory() as directory:
            output = Path(directory) / "failure-summary.json"
            stdout, stderr = StringIO(), StringIO()
            with (
                patch(
                    "tools.android_gradle_429.capture_command",
                    return_value=(17, failing.encode("utf-8"), None),
                ),
                patch("tools.android_gradle_429.time.sleep") as sleep,
                redirect_stdout(stdout),
                redirect_stderr(stderr),
            ):
                result = run_instrumentation_with_429_retries(
                    ["synthetic-gradle"],
                    max_attempts=3,
                    retry_backoff_seconds=30,
                    max_log_bytes=64,
                    env=dict(VALID_ENV),
                    suite="android-draft-restore",
                    summary_output=output,
                )
            self.assertEqual(result, 17)
            sleep.assert_not_called()
            self.assertEqual(stdout.getvalue(), "")
            self.assertNotIn(private, stderr.getvalue())
            payload = json.loads(output.read_bytes())
            self.assertEqual(payload["schema_version"], 2)
            self.assertEqual(payload["category"], "gradle_invocation_failed")
            self.assertEqual(payload["suite"], "android-draft-restore")
            self.assertEqual(payload["run_id"], 123456)
            self.assertNotIn(private, output.read_text(encoding="utf-8"))
            self.assertNotIn("connectedDebugAndroidTest", output.read_text(encoding="utf-8"))

    def test_runner_retryable_429_summary_keeps_retry_policy(self):
        with TemporaryDirectory() as directory:
            output = Path(directory) / "failure-summary.json"
            stdout, stderr = StringIO(), StringIO()
            with (
                patch("tools.android_gradle_429.time.sleep") as sleep,
                redirect_stdout(stdout),
                redirect_stderr(stderr),
                patch.dict("os.environ", dict(VALID_ENV), clear=True),
            ):
                # Route through the CLI so the capped in-memory capture path is
                # exercised with synthetic output only.
                script = (
                    "import sys; "
                    f"sys.stdout.write({PURE_429!r}); sys.exit(17)"
                )
                result = main([
                    "android_gradle_429.py", "instrumentation",
                    "--suite", "android-existing",
                    "--summary-output", str(output),
                    "--max-attempts", "1",
                    "--retry-backoff-seconds", "0",
                    "--max-log-bytes", str(4 * 1024 * 1024),
                    "--", sys.executable, "-c", script,
                ])
            self.assertEqual(result, 17)
            sleep.assert_not_called()
            payload = json.loads(output.read_bytes())
            self.assertEqual(payload["category"], "dependency_resolution_http_429")
            encoded = output.read_text(encoding="utf-8")
            for leaked in ("protobuf-java", "repo.maven.apache.org", "https://", "4.28.3"):
                self.assertNotIn(leaked, encoded)

    def test_runner_success_writes_no_summary(self):
        with TemporaryDirectory() as directory:
            output = Path(directory) / "failure-summary.json"
            with patch(
                "tools.android_gradle_429.capture_command",
                return_value=(0, b"synthetic success", None),
            ):
                result = run_instrumentation_with_429_retries(
                    ["synthetic-gradle"],
                    max_attempts=2,
                    retry_backoff_seconds=0,
                    max_log_bytes=64,
                    env=dict(VALID_ENV),
                    suite="android-existing",
                    summary_output=output,
                )
            self.assertEqual(result, 0)
            self.assertFalse(output.exists())

    def test_workflow_wires_sanitized_failure_summary_artifact(self):
        workflow = WORKFLOW.read_text(encoding="utf-8")
        for suite, step_id, upload_id, summary_file in (
            (
                "android-existing",
                "android-existing-instrumentation",
                "android-existing-instrumentation-failure-summary-upload",
                "android-existing-instrumentation-failure-summary.json",
            ),
            (
                "android-protected-key",
                "android-protected-key-test",
                "android-protected-key-instrumentation-failure-summary-upload",
                "android-protected-key-instrumentation-failure-summary.json",
            ),
            (
                "android-draft-restore",
                "android-draft-restore-test",
                "android-draft-restore-instrumentation-failure-summary-upload",
                "android-draft-restore-instrumentation-failure-summary.json",
            ),
            (
                "android-draft-cipher",
                "android-draft-cipher-test",
                "android-draft-cipher-instrumentation-failure-summary-upload",
                "android-draft-cipher-native-jce-instrumentation-failure-summary.json",
            ),
        ):
            with self.subTest(suite=suite):
                step = _step_block_by_id(workflow, step_id)
                self.assertIn(f"--suite {suite}", step)
                self.assertIn(
                    f'--summary-output "$RUNNER_TEMP/{summary_file}"',
                    step,
                )
                self.assertIn("KOTOHA_GITHUB_RUN_ID: ${{ github.run_id }}", step)
                self.assertIn("KOTOHA_GITHUB_RUN_ATTEMPT: ${{ github.run_attempt }}", step)
                self.assertIn("KOTOHA_GITHUB_SHA: ${{ github.sha }}", step)
                self.assertIn("python3 ../tools/android_gradle_429.py instrumentation", step)
                self.assertIn('--max-log-bytes "$KOTOHA_ANDROID_GRADLE_LOG_MAX_BYTES"', step)
                self.assertNotIn("tee", step)
                upload = _step_block_by_id(workflow, upload_id)
                self.assertIn(
                    "uses: actions/upload-artifact@ea165f8d65b6e75b540449e92b4886f43607fa02",
                    upload,
                )
                self.assertIn(
                    f"name: {summary_file.removesuffix('.json')}-${{{{ github.run_attempt }}}}",
                    upload,
                )
                self.assertIn(
                    f"path: ${{{{ runner.temp }}}}/{summary_file}",
                    upload,
                )
                self.assertIn("if-no-files-found: ignore", upload)
                self.assertIn("retention-days: 7", upload)
                self.assertIn(f"steps.{step_id}.outcome == 'failure'", upload)
                self.assertNotIn('/**/*', upload)
                self.assertNotIn("test_failure", upload)
        # The protected-key invocation preserves its no-retry behavior.
        protected = _step_block_by_id(workflow, "android-protected-key-test")
        self.assertIn("--max-attempts 1", protected)
        self.assertIn("--retry-backoff-seconds 0", protected)
        # The draft-cipher native JCE invocation also runs once, without
        # retries, on the already-booted emulator.
        draft = _step_block_by_id(workflow, "android-draft-cipher-test")
        self.assertIn("--max-attempts 1", draft)
        self.assertIn("--retry-backoff-seconds 0", draft)
        self.assertIn(
            "-Pandroid.testInstrumentationRunnerArguments.class=org.kotoha.app.DraftCipherNativeJceTest",
            draft,
        )
        # The fixed-field results root is unchanged and no directory scan is added.
        self.assertIn(
            'KOTOHA_ANDROID_INSTRUMENTATION_RESULTS_DIR: build/app/outputs/androidTest-results/connected',
            workflow,
        )
        self.assertNotIn("test_failure", workflow)
        summary_step = _step_block_by_id(workflow, "android-existing-instrumentation-summary")
        self.assertIn(
            '--results-dir "$KOTOHA_ANDROID_INSTRUMENTATION_RESULTS_DIR"', summary_step
        )
        protected_summary = _step_block_by_id(
            workflow, "android-protected-key-instrumentation-summary"
        )
        self.assertIn(
            '--results-dir "$KOTOHA_ANDROID_INSTRUMENTATION_RESULTS_DIR"',
            protected_summary,
        )

if __name__ == "__main__":
    unittest.main()
