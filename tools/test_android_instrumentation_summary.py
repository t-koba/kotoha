"""Synthetic tests for bounded, allowlist-only Android instrumentation evidence."""
import json
import os
import re
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

from tools import android_instrumentation_summary as summary
from tools.test_ci_summary import VALID_ENV, WORKFLOW

PRIVATE_MARKER = "SYNTHETIC_PATH_SENTINEL"
PRIVATE_MESSAGE = "Synthetic failure payload"

EXISTING_IDS = list(summary.SUITES["android-existing"])
PROTECTED_IDS = list(summary.SUITES["android-protected-key"])
DRAFT_IDS = list(summary.SUITES["android-draft-cipher"])


def _split_key(key):
    classname, name = key.split("#", 1)
    return classname, name


def testcase(
    key, outcome="passed", extra_children="", attrs="", failure_frame=None
):
    classname, name = _split_key(key)
    if outcome == "passed":
        body = f"{extra_children}"
    elif outcome == "failed":
        frame = failure_frame or f"{PRIVATE_MARKER}.java:1"
        body = (
            f"<failure message=\"{PRIVATE_MESSAGE} {PRIVATE_MARKER}\" "
            f"type=\"junit.framework.AssertionFailedError\">{PRIVATE_MESSAGE} "
            f"{PRIVATE_MARKER}\n\tat {frame}</failure>{extra_children}"
        )
    elif outcome == "error":
        body = f"<error message=\"{PRIVATE_MESSAGE}\">{PRIVATE_MARKER}</error>{extra_children}"
    elif outcome == "skipped":
        body = f"<skipped message=\"{PRIVATE_MARKER}\" />{extra_children}"
    else:
        raise AssertionError(outcome)
    return (
        f"<testcase classname=\"{classname}\" name=\"{name}\" time=\"0.01\"{attrs}>"
        f"{body}"
        f"<system-out>{PRIVATE_MARKER} stdout</system-out>"
        f"<system-err>{PRIVATE_MARKER} stderr</system-err>"
        f"</testcase>"
    )


def suite_xml(
    keys_with_outcomes, suite_name="org.kotoha.app.Synthetic", failure_frames=None
):
    failure_frames = failure_frames or {}
    cases = "".join(
        testcase(key, outcome, failure_frame=failure_frames.get(key))
        for key, outcome in keys_with_outcomes
    )
    return (
        "<?xml version=\"1.0\" encoding=\"utf-8\"?>\n"
        f"<testsuite name=\"{suite_name}\" tests=\"{len(keys_with_outcomes)}\" "
        f"failures=\"0\" errors=\"0\" skipped=\"0\" package=\"{PRIVATE_MARKER}\">"
        f"{cases}</testsuite>"
    )


def configured_gradle_results_dir(job):
    """Resolve the app's connected-test XML root from Gradle's build-dir config."""
    root = WORKFLOW.parents[2]
    android = root / "android"
    gradle = (android / "build.gradle.kts").read_text(encoding="utf-8")
    root_build = re.search(
        r'rootProject\.layout\.buildDirectory\s*\.dir\("([^"]+)"\)', gradle
    )
    if root_build is None:
        raise AssertionError("Gradle root build directory configuration is missing")
    if (
        "newBuildDir.dir(project.name)" not in gradle
        or "project.layout.buildDirectory.value(newSubprojectBuildDir)" not in gradle
    ):
        raise AssertionError("Gradle subproject build directories no longer follow the root")
    app_project = re.search(r":([A-Za-z0-9_-]+):connectedDebugAndroidTest", job)
    if app_project is None:
        raise AssertionError("Android connected-test project is missing")
    project_name = app_project.group(1)
    settings = (android / "settings.gradle.kts").read_text(encoding="utf-8")
    if f'include(":{project_name}")' not in settings:
        raise AssertionError("Connected-test project is not included by Android settings")
    app_build = (android / "build" / root_build.group(1) / project_name).resolve()
    results = app_build / "outputs" / "androidTest-results" / "connected"
    return results.relative_to(root).as_posix()


class AndroidInstrumentationSummaryTests(unittest.TestCase):
    def setUp(self):
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.tmp = Path(directory.name)
        self.results = self.tmp / "connected"
        self.results.mkdir()
        self.output = self.tmp / "summary.json"

    def write_xml(self, name, text):
        path = self.results / name
        path.write_text(text, encoding="utf-8")
        return path

    def capture(self, suite="android-protected-key", **overrides):
        env = dict(VALID_ENV)
        return summary.build_summary(
            env, suite, self.results,
            max_files=overrides.get("max_files", 32),
            max_file_bytes=overrides.get("max_file_bytes", 524288),
            max_total_bytes=overrides.get("max_total_bytes", 2097152),
        )

    def run_cli(self, suite, *extra_args, env_extra=None):
        cmd = [
            sys.executable, "-B", "-m", "tools.android_instrumentation_summary",
            "--suite", suite, "--results-dir", str(self.results),
            "--output", str(self.output),
            "--max-files", "32", "--max-file-bytes", "524288",
            "--max-total-bytes", "2097152", *extra_args,
        ]
        env = dict(os.environ | VALID_ENV | (env_extra or {}))
        # Match the workflow's module invocation without allowing an ambient
        # PYTHONPATH to hide an import failure.
        env.pop("PYTHONPATH", None)
        root = Path(__file__).resolve().parent.parent
        return subprocess.run(cmd, cwd=root, env=env, capture_output=True, timeout=10)

    def assert_unavailable(self, result, reason, suite="android-protected-key"):
        self.assertEqual(result, {
            "schema_version": 2, "run_id": 123456, "attempt": 2, "sha": "a" * 40,
            "suite": suite, "availability": "unavailable", "reason": reason,
            "counts": {"total": 0, "passed": 0, "failed": 0, "skipped": 0},
            "cases": [],
        })

    def test_protected_key_cli_emits_only_fixed_ids_counts_and_outcomes(self):
        payloads = [
            (PROTECTED_IDS[0], "passed"),
            (PROTECTED_IDS[1], "failed"),
            (PROTECTED_IDS[2], "skipped"),
            (PROTECTED_IDS[3], "error"),
            (PROTECTED_IDS[4], "passed"),
        ]
        self.write_xml("TEST-a.xml", suite_xml(payloads[:3]))
        self.write_xml("TEST-b.xml", suite_xml(payloads[3:]))
        proc = self.run_cli("android-protected-key")
        self.assertEqual((proc.returncode, proc.stdout, proc.stderr), (0, b"", b""))
        payload = json.loads(self.output.read_bytes())
        slugs = summary.SUITES["android-protected-key"]
        expected_cases = sorted(
            ({"id": slugs[key], "outcome": "failed" if o in ("failed", "error") else o}
             for key, o in payloads),
            key=lambda item: item["id"],
        )
        # "error" maps to "failed".
        self.assertEqual(payload, {
            "schema_version": 2, "run_id": 123456, "attempt": 2, "sha": "a" * 40,
            "suite": "android-protected-key", "availability": "available", "reason": None,
            "counts": {
                "total": 5,
                "passed": sum(1 for c in expected_cases if c["outcome"] == "passed"),
                "failed": sum(1 for c in expected_cases if c["outcome"] == "failed"),
                "skipped": sum(1 for c in expected_cases if c["outcome"] == "skipped"),
            },
            "cases": expected_cases,
        })
        dumped = json.dumps(payload)
        self.assertNotIn(PRIVATE_MARKER, dumped)
        self.assertNotIn(PRIVATE_MESSAGE, dumped)

    def test_existing_incomplete_subset_preserves_only_observed_cases(self):
        subset = [(key, "passed") for key in EXISTING_IDS[:-1]]
        self.write_xml("TEST-existing.xml", suite_xml(subset))
        result = self.capture(suite="android-existing")
        self.assertEqual((result["availability"], result["reason"]), ("incomplete", "incomplete_case_set"))
        self.assertEqual(result["counts"]["total"], len(EXISTING_IDS) - 1)
        self.assertEqual(result["counts"]["passed"], len(EXISTING_IDS) - 1)
        self.assertEqual(
            [item["id"] for item in result["cases"]],
            sorted(summary.SUITES["android-existing"][key] for key, _ in subset),
        )
        self.assertNotIn(PRIVATE_MARKER, json.dumps(result))

    def test_unknown_class_or_test_is_unsupported_without_leak(self):
        self.write_xml(
            "TEST-bad.xml",
            suite_xml([(PROTECTED_IDS[0], "passed")]).replace(
                _split_key(PROTECTED_IDS[0])[1], f"notAllowlisted{PRIVATE_MARKER}"
            ),
        )
        result = self.capture()
        self.assert_unavailable(result, "unsupported_result")
        self.assertNotIn(PRIVATE_MARKER, json.dumps(result))

    def test_failure_reports_only_exact_allowlisted_test_method_line(self):
        key = next(
            key for key in EXISTING_IDS
            if key.endswith("#testIndexMigrationAndJournalRecovery")
        )
        classname, name = _split_key(key)
        source_file = classname.rsplit(".", 1)[-1] + ".java"
        payload = suite_xml(
            [(case, "failed" if case == key else "passed") for case in EXISTING_IDS],
            failure_frames={key: f"{classname}.{name}({source_file}:137)"},
        )
        self.write_xml("TEST-line.xml", payload)

        result = self.capture(suite="android-existing")
        slug = summary.SUITES["android-existing"][key]
        failed = next(case for case in result["cases"] if case["id"] == slug)
        self.assertEqual(
            failed,
            {
                "id": slug,
                "outcome": "failed",
                "failure_test_line": 137,
            },
        )
        encoded = json.dumps(result)
        self.assertNotIn(classname, encoded)
        self.assertNotIn(source_file, encoded)
        self.assertNotIn(PRIVATE_MARKER, encoded)
        self.assertNotIn(PRIVATE_MESSAGE, encoded)

    def test_failure_line_rejects_untrusted_or_mismatched_frames(self):
        key = next(
            key for key in EXISTING_IDS
            if key.endswith("#testIndexMigrationAndJournalRecovery")
        )
        classname, name = _split_key(key)
        source_file = classname.rsplit(".", 1)[-1] + ".java"
        frames = (
            f"{classname}.otherMethod({source_file}:137)",
            f"{classname}.{name}(/tmp/{source_file}:137)",
            f"org.kotoha.app.OtherTest.{name}(OtherTest.java:137)",
            f"{classname}.{name}(Other.java:137)",
            f"{classname}.{name}({source_file}:100000)",
        )
        for index, frame in enumerate(frames):
            with self.subTest(index=index):
                for child in self.results.iterdir():
                    child.unlink()
                payload = suite_xml(
                    [(case, "failed" if case == key else "passed") for case in EXISTING_IDS],
                    failure_frames={key: frame},
                )
                self.write_xml("TEST-line.xml", payload)
                result = self.capture(suite="android-existing")
                slug = summary.SUITES["android-existing"][key]
                failed = next(case for case in result["cases"] if case["id"] == slug)
                self.assertEqual(failed["outcome"], "failed")
                self.assertNotIn("failure_test_line", failed)
                self.assertNotIn("/tmp", json.dumps(result))

    def test_failure_text_paths_and_output_never_leak(self):
        key = PROTECTED_IDS[0]
        classname, name = _split_key(key)
        self.write_xml(
            "TEST-leak.xml",
            f"<?xml version=\"1.0\"?><testsuite name=\"s\">"
            f"<testcase classname=\"{classname}\" name=\"{name}\">"
            f"<failure message=\"{PRIVATE_MESSAGE}\">{PRIVATE_MARKER} /tmp/secret/path StackTrace.java:99</failure>"
            f"<system-out>{PRIVATE_MARKER}</system-out>"
            f"</testcase>"
            + "".join(testcase(k) for k in PROTECTED_IDS[1:])
            + "</testsuite>",
        )
        result = self.capture()
        self.assertEqual((result["availability"], result["reason"]), ("available", None))
        dumped = json.dumps(result)
        self.assertNotIn(PRIVATE_MARKER, dumped)
        self.assertNotIn(PRIVATE_MESSAGE, dumped)
        self.assertNotIn(" failure", dumped.replace('"outcome":"failed"', ""))

    def test_rejects_doctype_entity_and_malformed_xml(self):
        good = suite_xml([(key, "passed") for key in PROTECTED_IDS])
        for bad in (
            good.replace("<testsuite", "<!DOCTYPE testsuite [<!ENTITY x 'y'>]><testsuite"),
            good.replace("<testsuite", "<!doctype testsuite><testsuite"),
            "not xml at all",
            "<testsuite></testsuite>",
            suite_xml([]),
        ):
            with self.subTest(bad=bad[:40]):
                for child in list(self.results.iterdir()):
                    child.unlink()
                self.write_xml("TEST-bad.xml", bad)
                result = self.capture()
                self.assert_unavailable(result, "unsupported_result")

    def test_results_availability_reasons_are_fixed_and_distinct(self):
        result = self.capture()
        self.assert_unavailable(result, "no_allowed_xml")
        (self.results / "notes.txt").write_text("not xml", encoding="utf-8")
        result = self.capture()
        self.assert_unavailable(result, "no_allowed_xml")
        self.assertNotIn(PRIVATE_MARKER, json.dumps(result))

    def test_unavailable_or_unreadable_results_root_has_fixed_reason(self):
        self.results.rmdir()
        result = self.capture()
        self.assert_unavailable(result, "results_root_missing")
        target = self.tmp / "linked-results"
        target.mkdir()
        self.results.symlink_to(target, target_is_directory=True)
        result = self.capture()
        self.assert_unavailable(result, "results_root_symlink")
        self.results.unlink()
        self.results.write_text("not a directory", encoding="utf-8")
        result = self.capture()
        self.assert_unavailable(result, "results_root_not_directory")
        self.results.unlink()
        self.results.mkdir()
        with patch.object(Path, "iterdir", side_effect=PermissionError):
            result = self.capture()
        self.assert_unavailable(result, "results_unreadable")

    def test_bounds_too_many_and_too_large(self):
        for index in range(33):
            self.write_xml(f"TEST-{index:02d}.xml", suite_xml([(PROTECTED_IDS[0], "passed")]))
        result = self.capture(max_files=32)
        self.assert_unavailable(result, "too_many_files")
        for child in list(self.results.iterdir()):
            child.unlink()
        self.write_xml("TEST-big.xml", suite_xml([(key, "passed") for key in PROTECTED_IDS]))
        result = self.capture(max_file_bytes=16)
        self.assert_unavailable(result, "output_too_large")
        result = self.capture(max_total_bytes=16)
        self.assert_unavailable(result, "output_too_large")

    def test_duplicate_case_is_unsupported(self):
        self.write_xml("TEST-a.xml", suite_xml([(PROTECTED_IDS[0], "passed")]))
        self.write_xml("TEST-b.xml", suite_xml([(PROTECTED_IDS[0], "failed")]))
        result = self.capture()
        self.assert_unavailable(result, "unsupported_result")

    def test_cli_rejects_bad_metadata_and_bounds(self):
        from contextlib import redirect_stderr
        from io import StringIO
        self.write_xml("TEST-a.xml", suite_xml([(key, "passed") for key in PROTECTED_IDS]))
        for bad_env in ({"KOTOHA_GITHUB_SHA": "short"}, {"KOTOHA_GITHUB_RUN_ID": "0"}):
            env = dict(VALID_ENV)
            env.update(bad_env)
            with patch.dict("os.environ", env, clear=True):
                with patch.object(sys, "argv", ["prog", "--suite", "android-protected-key",
                                                "--results-dir", str(self.results),
                                                "--output", str(self.output),
                                                "--max-files", "32",
                                                "--max-file-bytes", "524288",
                                                "--max-total-bytes", "2097152"]):
                    stderr = StringIO()
                    with redirect_stderr(stderr), self.assertRaises(SystemExit) as failure:
                        summary.main()
                    self.assertEqual(failure.exception.code, 2)
                    self.assertEqual(
                        stderr.getvalue(),
                        "Unable to write sanitized Android instrumentation summary\n",
                    )
        with patch.dict("os.environ", VALID_ENV, clear=True):
            with patch.object(sys, "argv", ["prog", "--suite", "android-protected-key",
                                            "--results-dir", str(self.results),
                                            "--output", str(self.output),
                                            "--max-files", "0",
                                            "--max-file-bytes", "16",
                                            "--max-total-bytes", "16"]):
                stderr = StringIO()
                with redirect_stderr(stderr), self.assertRaises(SystemExit) as failure:
                    summary.main()
                self.assertEqual(failure.exception.code, 2)

    def test_nested_debug_layout_is_collected(self):
        # Regression: standard Gradle `connectedDebug` nests JUnit XML under
        # `connected/debug/`. A single nested file must be collected, not
        # reported as missing.
        debug_dir = self.results / "debug"
        debug_dir.mkdir()
        payload = suite_xml([(key, "passed") for key in PROTECTED_IDS])
        (debug_dir / "TEST-debug.xml").write_text(payload, encoding="utf-8")
        result = self.capture()
        self.assertEqual((result["availability"], result["reason"]), ("available", None))
        self.assertEqual(result["counts"]["total"], len(PROTECTED_IDS))
        self.assertEqual(result["counts"]["passed"], len(PROTECTED_IDS))
        dumped = json.dumps(result)
        self.assertNotIn(PRIVATE_MARKER, dumped)
        self.assertNotIn(PRIVATE_MESSAGE, dumped)

    def test_nested_debug_symlink_is_not_followed(self):
        # A symlinked `debug` directory must never be followed. With no
        # direct XML children the result stays missing.
        target = self.tmp / "elsewhere"
        target.mkdir()
        payload = suite_xml([(key, "passed") for key in PROTECTED_IDS])
        (target / "TEST-debug.xml").write_text(payload, encoding="utf-8")
        (self.results / "debug").symlink_to(target, target_is_directory=True)
        result = self.capture()
        self.assert_unavailable(result, "no_allowed_xml")
        self.assertNotIn(PRIVATE_MARKER, json.dumps(result))

    def test_rejects_utf16_entity_without_leak(self):
        # UTF-16 (and other non-UTF-8) encodings must not bypass the
        # DOCTYPE/ENTITY scan. The ASCII scan misses NUL-interleaved bytes,
        # so strict UTF-8 plus NUL refusal must trigger first.
        good = suite_xml([(key, "passed") for key in PROTECTED_IDS])
        payload = good.replace(
            "<testsuite", "<!DOCTYPE testsuite [<!ENTITY x 'y'>]><testsuite"
        )
        raws = (
            payload.encode("utf-16"),
            payload.encode("utf-16-le"),
            payload.encode("utf-32"),
        )
        for raw in raws:
            with self.subTest(raw=raw[:8]):
                for child in list(self.results.iterdir()):
                    if child.is_symlink() or child.is_file():
                        child.unlink()
                (self.results / "TEST-bad.xml").write_bytes(raw)
                result = self.capture()
                self.assert_unavailable(result, "unsupported_result")
                dumped = json.dumps(result)
                self.assertNotIn(PRIVATE_MARKER, dumped)
                self.assertNotIn(PRIVATE_MESSAGE, dumped)

    def test_rejects_non_utf8_bytes_without_leak(self):
        # Latin-1 high bytes are invalid UTF-8 and must be refused.
        good = suite_xml([(key, "passed") for key in PROTECTED_IDS])
        raw = good.encode("utf-8") + b"\xff\xfe"
        for child in list(self.results.iterdir()):
            if child.is_symlink() or child.is_file():
                child.unlink()
        (self.results / "TEST-bad.xml").write_bytes(raw)
        result = self.capture()
        self.assert_unavailable(result, "unsupported_result")
        self.assertNotIn(PRIVATE_MARKER, json.dumps(result))

    def test_allowlist_covers_exact_android_test_methods(self):
        # Source contract: the fixed allowlist must cover exactly the
        # test-prefixed methods in the four Android test classes.
        root = Path(__file__).resolve().parent.parent
        existing_sources = (
            (
                "org.kotoha.app.MainActivityPrivacyTest",
                "android/app/src/androidTest/java/org/kotoha/app/MainActivityPrivacyTest.java",
            ),
            (
                "org.kotoha.app.TextImportTest",
                "android/app/src/androidTest/java/org/kotoha/app/TextImportTest.java",
            ),
            (
                "org.kotoha.app.ModelPackageTest",
                "android/app/src/androidTest/java/org/kotoha/app/ModelPackageTest.java",
            ),
        )
        protected_source = (
            "org.kotoha.app.ProtectedKeyProviderTest",
            "android/app/src/androidTest/java/org/kotoha/app/ProtectedKeyProviderTest.java",
        )
        draft_source = (
            "org.kotoha.app.DraftCipherNativeJceTest",
            "android/app/src/androidTest/java/org/kotoha/app/DraftCipherNativeJceTest.java",
        )
        pattern = re.compile(r"public\s+void\s+(test\w+)\s*\(")

        def methods_for(path):
            return pattern.findall((root / path).read_text(encoding="utf-8"))

        expected_existing = {
            f"{classname}#{name}"
            for classname, rel in existing_sources
            for name in methods_for(rel)
        }
        expected_protected = {
            f"{protected_source[0]}#{name}" for name in methods_for(protected_source[1])
        }
        expected_draft = {
            f"{draft_source[0]}#{name}" for name in methods_for(draft_source[1])
        }
        self.assertEqual(set(summary.SUITES["android-existing"]), expected_existing)
        self.assertEqual(set(summary.SUITES["android-protected-key"]), expected_protected)
        self.assertEqual(set(summary.SUITES["android-draft-cipher"]), expected_draft)
        # Slugs stay fixed, unique, and disjoint across suites.
        existing_slugs = list(summary.SUITES["android-existing"].values())
        protected_slugs = list(summary.SUITES["android-protected-key"].values())
        draft_slugs = list(summary.SUITES["android-draft-cipher"].values())
        self.assertEqual(len(set(existing_slugs)), len(existing_slugs))
        self.assertEqual(len(set(protected_slugs)), len(protected_slugs))
        self.assertEqual(len(set(draft_slugs)), len(draft_slugs))
        self.assertEqual(set(existing_slugs) & set(protected_slugs), set())
        self.assertEqual(set(existing_slugs) & set(draft_slugs), set())
        self.assertEqual(set(protected_slugs) & set(draft_slugs), set())
        for slug in existing_slugs + protected_slugs:
            self.assertRegex(slug, r"^[a-z0-9-]+$")

    def test_workflow_adds_bounded_summaries_for_both_invocations(self):
        workflow = WORKFLOW.read_text(encoding="utf-8")
        job = workflow.split("\n  android:\n", 1)[1].split("\n  ios:\n", 1)[0]
        self.assertIn("Check privacy and model import on Android Emulator", job)
        self.assertIn("Check protected-key provider on API-35 Android Emulator", job)
        job_config, _ = job.split("\n    steps:\n", 1)
        results_dir = re.search(
            r"(?m)^      KOTOHA_ANDROID_INSTRUMENTATION_RESULTS_DIR: ([^\s]+)$",
            job_config,
        )
        self.assertIsNotNone(results_dir)
        self.assertEqual(results_dir.group(1), configured_gradle_results_dir(job))
        self.assertEqual(job.count("KOTOHA_ANDROID_INSTRUMENTATION_RESULTS_DIR:"), 1)
        for suite, step_id, output in (
            ("android-existing", "android-existing-instrumentation-summary",
             "android-existing-instrumentation-summary.json"),
            ("android-protected-key", "android-protected-key-instrumentation-summary",
             "android-protected-key-instrumentation-summary.json"),
            ("android-draft-cipher", "android-draft-cipher-instrumentation-summary",
             "android-draft-cipher-native-jce-instrumentation-summary.json"),
        ):
            self.assertIn(f"id: {step_id}", job)
            block = self._step_block(job, step_id)
            self.assertIn(
                f"python3 -m tools.android_instrumentation_summary --suite {suite}", block)
            self.assertIn('--results-dir "$KOTOHA_ANDROID_INSTRUMENTATION_RESULTS_DIR"', block)
            self.assertIn(f'--output "$RUNNER_TEMP/{output}"', block)
            self.assertIn("--max-files", block)
            self.assertIn("--max-file-bytes", block)
            self.assertIn("--max-total-bytes", block)
            self.assertIn("KOTOHA_GITHUB_RUN_ID: ${{ github.run_id }}", block)
            self.assertIn("KOTOHA_GITHUB_SHA: ${{ github.sha }}", block)
            self.assertIn("continue-on-error: true", block)
            self.assertIn("retention-days: 7", job)
            # Never capture raw logs, globs of XML, or failure text.
            self.assertNotIn("tee", block)
            self.assertNotIn("cat ", block)
        self.assertNotIn("*.xml", job)
        # Existing stage summary is preserved.
        self.assertIn("python3 tools/android_ci_summary.py", job)
        self.assertIn("android-ci-stage-summary.json", job)
        # New parser tests run in CI.
        self.assertIn("tools/test_android_instrumentation_summary.py", WORKFLOW.read_text(encoding="utf-8"))

    def _step_block(self, job, step_id):
        lines = job.splitlines()
        target = f"        id: {step_id}"
        index = lines.index(target)
        start = index
        while start and not lines[start].startswith("      - name: "):
            start -= 1
        end = next(
            (pos for pos in range(index + 1, len(lines)) if lines[pos].startswith("      - name: ")),
            len(lines),
        )
        return "\n".join(lines[start:end])


if __name__ == "__main__":
    unittest.main()
