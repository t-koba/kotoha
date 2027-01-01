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

from tools import android_gradle, android_instrumentation_summary as summary
from tools.test_ci_summary import VALID_ENV, WORKFLOW

PRIVATE_MARKER = "SYNTHETIC_PATH_SENTINEL"
PRIVATE_MESSAGE = "Synthetic failure payload"

EXISTING_IDS = list(summary.SUITES["android-existing"])
PROTECTED_IDS = list(summary.SUITES["android-protected-key"])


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

    def test_native_teardown_case_is_only_in_opt_in_suite(self):
        key = (
            "org.kotoha.app.EvidenceRuntimeTest#"
            "testNativeFailureAndCancellationTearDownBeforePackageLeaseRelease"
        )
        slug = "evidence-runtime-native-failure-cancel-teardown-order"
        plamo_key = (
            "org.kotoha.app.EvidenceRuntimeTest#testRealPlamoTranslatesOnEmulator"
        )
        plamo_slug = "evidence-runtime-plamo-real-model-translation"
        probe_key = (
            "org.kotoha.app.EvidenceRuntimeTest#testNativePlamoResourceMemoryProbe"
        )
        probe_slug = "evidence-runtime-plamo-native-resource-probe"
        f01_key = "org.kotoha.app.EvidenceRuntimeTest#testF01RuleExamplesAreConsistent"
        f01_slug = "evidence-runtime-f01-rule-fixtures"
        self.assertNotIn(key, summary.SUITES["android-existing"])
        self.assertEqual(summary.SUITES["android-evidence-runtime"][key], slug)
        self.assertEqual(summary.SUITES["android-evidence-runtime"][f01_key], f01_slug)
        self.assertNotIn(plamo_key, summary.SUITES["android-evidence-runtime"])
        self.assertEqual(
            summary.SUITES["android-evidence-runtime-plamo"][plamo_key], plamo_slug
        )
        self.assertNotIn(probe_key, summary.SUITES["android-evidence-runtime-plamo"])
        self.assertEqual(
            summary.SUITES["android-evidence-runtime-plamo-resource-probe"][probe_key],
            probe_slug,
        )

        self.write_xml(
            "TEST-existing.xml",
            suite_xml([(case, "passed") for case in EXISTING_IDS]),
        )
        result = self.capture(suite="android-existing")
        self.assertEqual((result["availability"], result["reason"]), ("available", None))
        self.assertEqual(result["counts"]["total"], len(EXISTING_IDS))
        self.assertEqual(result["counts"]["passed"], len(EXISTING_IDS))
        self.assertEqual(result["counts"]["skipped"], 0)
        self.assertNotIn(slug, {case["id"] for case in result["cases"]})

    def test_pinned_model_inference_is_off_by_default_and_uses_exact_terms(self):
        root = Path(__file__).resolve().parent.parent
        workflow = (root / ".github/workflows/android-evidence-runtime.yml").read_text(
            encoding="utf-8"
        )
        self.assertRegex(
            workflow,
            r"(?s)workflow_call:\s+inputs:.*?run_plamo_inference:\s+"
            r"default:\s+false",
        )
        self.assertRegex(
            workflow,
            r"(?s)workflow_call:\s+inputs:.*?run_plamo_import_only:\s+"
            r"default:\s+false",
        )
        self.assertIn("workflow_dispatch:", workflow)
        dispatch_inputs = workflow.split("\n  workflow_dispatch:\n", 1)[1].split(
            "\npermissions:\n", 1
        )[0]
        self.assertRegex(
            dispatch_inputs,
            r"(?s)run_plamo_inference:.*?default:\s+false",
        )
        self.assertRegex(
            dispatch_inputs,
            r"(?s)run_plamo_import_only:.*?default:\s+false",
        )
        self.assertIn("Validate the pinned PLaMo license digest", workflow)
        self.assertIn(
            "0a91796807d0f1641a0543f2ace9a973190d3acd71a6336251988af410d6c2f7",
            workflow,
        )
        for name in (
            "Check PLaMo selected-folder import flow on Android Emulator",
            "Remove the source before reopening the private copy",
            "Acquire PLaMo fixtures only for the selected evidence run",
            "Stage PLaMo fixtures on the emulator for the selected evidence run",
        ):
            block = self._named_step_block(workflow, name)
            self.assertIn(
                "if: ${{ inputs.run_plamo_inference || inputs.run_plamo_import_only }}",
                block,
            )
        consumer = self._step_block(workflow, "evidence-runtime-plamo")
        self.assertIn("if: ${{ inputs.run_plamo_inference }}", consumer)
        route = self._step_block(workflow, "evidence-runtime-plamo-route")
        route_condition = next(
            (
                line.strip()
                for line in route.splitlines()
                if line.strip().startswith("if:")
            ),
            "",
        )
        for required in (
            "always()",
            "!cancelled()",
            "inputs.run_plamo_inference",
            "steps.evidence-runtime-plamo-import.outcome == 'success'",
            "steps.evidence-runtime-plamo-offline-before.outcome == 'success'",
        ):
            self.assertIn(required, route_condition)
        for name in (
            "Check PLaMo selected-folder UI handoff without inference",
            "Check user-local PLaMo activation without inference",
        ):
            block = self._named_step_block(workflow, name)
            self.assertIn("if: ${{ inputs.run_plamo_import_only }}", block)
        self.assertIn(
            "class=org.kotoha.app.EvidenceRuntimeTest#"
            "testNativeFailureAndCancellationTearDownBeforePackageLeaseRelease",
            workflow,
        )
        self.assertIn(
            "class=org.kotoha.app.EvidenceRuntimeTest#testRealPlamoTranslatesOnEmulator",
            workflow,
        )
        f01_capture = self._step_block(workflow, "evidence-runtime-f01-report")
        self.assertIn("adb exec-out run-as org.kotoha.app cat files/plamo-f01-results.json", f01_capture)
        self.assertIn("python3 tools/f01_report.py", f01_capture)
        self.assertIn("KOTOHA_PLAMO_TEST_OUTCOME: ${{ steps.evidence-runtime-plamo.outcome }}", f01_capture)
        self.assertIn("if: ${{ always() && inputs.run_plamo_inference }}", f01_capture)
        f01_upload = self._step_block(workflow, "evidence-runtime-f01-report-upload")
        self.assertIn("android-plamo-f01-meaning-results-${{ github.run_attempt }}", f01_upload)
        self.assertIn(
            "if: ${{ always() && inputs.run_plamo_inference && "
            "steps.evidence-runtime-f01-report.outputs.available == 'true' }}",
            f01_upload,
        )
        self.assertIn("retention-days: 7", f01_upload)
        cleanup = self._named_step_block(
            workflow, "Remove the source before reopening the private copy"
        )
        self.assertIn(
            "if: ${{ inputs.run_plamo_inference || inputs.run_plamo_import_only }}",
            cleanup,
        )
        cleanup = re.sub(r"\\[ \t]*\n[ \t]*", " ", cleanup)
        removed = {
            path
            for command in re.findall(
                r"adb shell run-as org\.kotoha\.app rm -f[ \t]+([^\n]+)",
                cleanup,
            )
            for path in command.split()
        }
        self.assertTrue(
            {
                "files/plamo-f01-results.json",
                "files/plamo-f01-failure-status.json",
                "files/plamo-resource-probe.json",
                "files/plamo-resource-probe-status.json",
                "files/plamo-workspace-metrics",
            }.issubset(removed),
            f"PLaMo diagnostics remain in the app sandbox: {sorted(removed)}",
        )
        self.assertIn(
            "integration_test/plamo_translation_route_test.dart", workflow
        )
        self.assertIn("len(row) != 17", workflow)
        self.assertIn("lifecycle != (1, 1, 1, 1, 0, 0)", workflow)
        self.assertIn("models_live_after_job", workflow)
        self.assertIn("integration_test/plamo_import_handoff_test.dart", workflow)
        self.assertIn("test/model_terms_ui_test.dart", workflow)
        self.assertIn(
            "class=org.kotoha.app.PlamoImportFlowTest"
            "#testSelectedFolderImportCopyAndFreshSelection",
            workflow,
        )
        self.assertIn("--suite android-evidence-runtime-plamo-import", workflow)
        self.assertIn("--suite android-evidence-runtime-plamo-resource-probe", workflow)
        self.assertIn("testNativePlamoResourceMemoryProbe", workflow)
        self.assertIn(
            "android-evidence-runtime-plamo-resource-probe-failure-summary-${{ github.run_attempt }}",
            workflow,
        )
        self.assertIn("Require the PLaMo selected-folder import flow to pass exactly once", workflow)
        self.assertLess(
            workflow.index("Check PLaMo translation through the Android evidence consumer"),
            workflow.index("Probe PLaMo backend buffers in a separate instrumentation invocation"),
        )
        self.assertLess(
            workflow.index("Write sanitized PLaMo consumer instrumentation outcomes"),
            workflow.index("Probe PLaMo backend buffers in a separate instrumentation invocation"),
        )
        self.assertLess(
            workflow.index("Probe PLaMo backend buffers in a separate instrumentation invocation"),
            workflow.index("Check PLaMo through the app translation route"),
        )
        probe_block = self._named_step_block(
            workflow, "Probe PLaMo backend buffers in a separate instrumentation invocation"
        )
        self.assertIn("continue-on-error: true", probe_block)
        self.assertIn(
            "if: ${{ always() && !cancelled() && inputs.run_plamo_inference }}",
            probe_block,
        )
        probe_capture = self._step_block(workflow, "evidence-runtime-resource-probe")
        self.assertIn('if state == "failed":', probe_capture)
        self.assertIn('elif state == "started":', probe_capture)
        self.assertIn('elif state in {"not_reached", "ok"}:', probe_capture)
        self.assertIn('failure_code not in codes', probe_capture)
        self.assertNotIn("successful_inference", probe_capture)
        self.assertLess(
            workflow.index("Check PLaMo selected-folder import flow on Android Emulator"),
            workflow.index("Check user-local PLaMo activation without inference"),
        )
        import_step = "Check PLaMo selected-folder import flow on Android Emulator"
        import_block = self._named_step_block(workflow, import_step)
        wrapper_suite = re.search(r"--suite ([a-z0-9-]+)", import_block)
        if wrapper_suite is None:
            self.fail("PLaMo import wrapper suite is missing")
        # The wrapper and the instrumentation summary have separate suite
        # registries; exercise the exact workflow value through the CLI.
        self.assertEqual(
            android_gradle.main([
                "android_gradle.py", "run", "--suite", wrapper_suite.group(1),
                "--", sys.executable, "-c", "pass",
            ]),
            0,
        )
        preserve_store = "-Pandroid.injected.androidTest.leaveApksInstalledAfterRun=true"
        inference_step = "Check PLaMo translation through the Android evidence consumer"
        inference_block = self._named_step_block(workflow, inference_step)
        self.assertEqual(workflow.count(preserve_store), 3)
        self.assertIn(preserve_store, import_block)
        self.assertIn(preserve_store, inference_block)
        self.assertIn(preserve_store, probe_block)
        self.assertIn(
            "-Pandroid.testInstrumentationRunnerArguments.axTimeoutMillis=60000",
            import_block,
        )
        flow_test = (
            root / "android/app/src/evidenceRuntimeAndroidTest/java/org/kotoha/app/"
            "PlamoImportFlowTest.java"
        ).read_text(encoding="utf-8")
        self.assertIn("LONG_OPERATION_TIMEOUT_MILLIS = 600_000L", flow_test)
        self.assertEqual(flow_test.count("LONG_OPERATION_TIMEOUT_MILLIS);"), 2)
        self.assertIn("Reject conflicting PLaMo evidence modes", workflow)
        reinstall = "Install PLaMo target app after synthetic instrumentation"
        reinstall_block = self._named_step_block(workflow, reinstall)
        self.assertIn(
            "if: ${{ inputs.run_plamo_inference || inputs.run_plamo_import_only }}",
            reinstall_block,
        )
        install_match = re.search(
            r"^\s*run: adb install -r (\S+)$", reinstall_block, re.MULTILINE
        )
        membership_match = re.search(
            r"check_android_runtime_library\.py --require (\S+)", workflow
        )
        self.assertIsNotNone(install_match)
        self.assertIsNotNone(membership_match)
        self.assertEqual(membership_match.group(1), install_match.group(1))
        self.assertLess(
            workflow.index("Require synthetic evidence runtime tests to pass exactly once"),
            workflow.index(reinstall),
        )
        self.assertLess(
            workflow.index(reinstall),
            workflow.index("Stage PLaMo fixtures on the emulator for the selected evidence run"),
        )
        self.assertLess(
            workflow.index("Stage PLaMo fixtures on the emulator for the selected evidence run"),
            workflow.index("Check PLaMo selected-folder import flow on Android Emulator"),
        )

    def test_input_free_plamo_dispatches_select_only_their_pinned_mode(self):
        root = Path(__file__).resolve().parent.parent
        terms_digest = "0a91796807d0f1641a0543f2ace9a973190d3acd71a6336251988af410d6c2f7"
        entry_points = (
            (
                "android-plamo-import-only.yml",
                "Android PLaMo import-only evidence",
                "run_plamo_import_only",
                "run_plamo_inference",
            ),
            (
                "android-plamo-inference.yml",
                "Android PLaMo inference evidence",
                "run_plamo_inference",
                "run_plamo_import_only",
            ),
        )
        for filename, name, selected_mode, other_mode in entry_points:
            with self.subTest(workflow=filename):
                workflow = (root / ".github/workflows" / filename).read_text(
                    encoding="utf-8"
                )
                self.assertIn(f"name: {name}\n", workflow)
                self.assertIn("branches: [mizu]", workflow)
                self.assertIn(f"      - .github/workflows/{filename}\n", workflow)
                self.assertIn("  workflow_dispatch:\n", workflow)
                self.assertNotIn("workflow_dispatch:\n    inputs:", workflow)
                self.assertIn("if: github.event_name == 'workflow_dispatch'", workflow)
                self.assertIn(
                    "uses: ./.github/workflows/android-evidence-runtime.yml", workflow
                )
                self.assertIn(f"      accept_terms_sha256: {terms_digest}\n", workflow)
                self.assertIn(f"      {selected_mode}: true\n", workflow)
                self.assertIn(f"      {other_mode}: false\n", workflow)

    def test_evidence_runtime_suites_report_only_their_cases(self):
        for suite in (
            "android-evidence-runtime",
            "android-evidence-runtime-plamo",
            "android-evidence-runtime-plamo-import",
        ):
            cases = summary.SUITES[suite]
            count = len(cases)
            for outcome in ("passed", "failed"):
                counts = {
                    "total": count,
                    "passed": count if outcome == "passed" else 0,
                    "failed": count if outcome == "failed" else 0,
                    "skipped": 0,
                }
                with self.subTest(suite=suite, outcome=outcome):
                    for child in self.results.iterdir():
                        if child.is_file():
                            child.unlink()
                    self.write_xml(
                        f"TEST-{suite}.xml",
                        suite_xml([(key, outcome) for key in cases]),
                    )
                    result = self.capture(suite=suite)
                    self.assertEqual((result["availability"], result["reason"]), ("available", None))
                    self.assertEqual(result["counts"], counts)
                    self.assertEqual(result["cases"], [
                        {"id": slug, "outcome": outcome}
                        for slug in sorted(cases.values())
                    ])
                    self.assertNotIn(PRIVATE_MARKER, json.dumps(result))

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
            if key.endswith("#testIndexJournalRecovery")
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

    def test_only_draft_save_reports_exact_assertion_stage(self):
        draft = next(key for key in EXISTING_IDS if key.endswith("#testSaveEncryptedDraft"))
        other = next(key for key in EXISTING_IDS if key != draft)
        for description, expected in (
            ("stage=setup-english", "setup-english"),
            ("stage=set-translation-text-0", "set-translation-text-0"),
            ("stage=focus-translation-text-0", "focus-translation-text-0"),
            ("stage=edit-translation-text-0-empty", "edit-translation-text-0-empty"),
            ("stage=edit-source-text-noid", "edit-source-text-noid"),
            ("stage=assert-translation-text-1", "assert-translation-text-1"),
            ("target-language-1", "target-language-1"),
            ("translation-text-1", "translation-text-1"),
            ("Visible accessibility state unavailable: add translation", "add-translation"),
            ("end of cards", "end-of-cards"),
            ("save result", "save-result"),
            ("save failure notice", "save-failure-notice"),
            ("stage=set-translation-text-2", None),
            ("stage=edit-translation-text-0-secret", None),
            ("source-text focus", None),
            (f"stage=edit-source-text {PRIVATE_MARKER}", None),
            (f"save result {PRIVATE_MARKER}", None),
            (f"{PRIVATE_MARKER}\nsave workspace", None),
        ):
            with self.subTest(description=description):
                failure = (
                    f'<failure message="{PRIVATE_MESSAGE}">junit.framework.AssertionFailedError: '
                    f'{description}\n\tat {PRIVATE_MARKER}</failure>'
                )
                rows = "".join(testcase(key, extra_children=failure) for key in (draft, other))
                self.write_xml("TEST-stage.xml", f"<testsuite>{rows}</testsuite>")
                result = self.capture(suite="android-existing")
                for row in result["cases"]:
                    stage = expected if row["id"] == "draft-save-encrypted" else None
                    self.assertEqual(row.get("failure_stage"), stage)
                self.assertEqual(result["counts"]["failed"], 2)
                self.assertNotIn(PRIVATE_MARKER, json.dumps(result))
                self.assertNotIn(PRIVATE_MESSAGE, json.dumps(result))

    def test_backup_route_reports_only_exact_allowlisted_stage(self):
        key = next(
            k for k in EXISTING_IDS if k.endswith("#testBackupExportRestoreRoundTrip")
        )
        for description, expected in (
            ("stage=edit-source-text-idle-timeout", "stage=edit-source-text-idle-timeout"),
            ("stage=passphrase-tap-other", None),
            ("stage=edit-source-text-noid", "stage=edit-source-text-noid"),
            ("stage=restore-flag-not-restored", "stage=restore-flag-not-restored"),
            (
                "stage=restore-reopen-button-not-visible",
                "stage=restore-reopen-button-not-visible",
            ),
            (
                "stage=restore-reopen-button-still-enabled",
                "stage=restore-reopen-button-still-enabled",
            ),
            (
                "stage=restore-reopen-button-disabled-without-picker",
                "stage=restore-reopen-button-disabled-without-picker",
            ),
            (f"stage=passphrase-tap {PRIVATE_MARKER}", None),
            (
                f'stage={PRIVATE_MARKER.replace("_", "-").lower()}',
                None,
            ),
            ("stage=passphrase-edit-length", "stage=passphrase-edit-length"),
        ):
            with self.subTest(description=description):
                failure = (
                    '<failure message="x">junit.framework.AssertionFailedError: '
                    f'{description}\n'
                    f"\tat {PRIVATE_MARKER}</failure>"
                )
                self.write_xml(
                    "TEST-stage.xml",
                    f"<testsuite>{testcase(key, extra_children=failure)}</testsuite>",
                )
                result = self.capture(suite="android-existing")
                row = result["cases"][0]
                if expected is None:
                    self.assertNotIn("failure_stage", row)
                else:
                    self.assertEqual(row["failure_stage"], expected)
                self.assertNotIn(PRIVATE_MARKER, json.dumps(result))

    def test_plamo_import_reports_only_exact_allowlisted_stage(self):
        key = next(iter(summary.SUITES["android-evidence-runtime-plamo-import"]))
        for description, expected in (
            ("stage=picker-folder", "stage=picker-folder"),
            ("stage=picker-folder-window", "stage=picker-folder-window"),
            ("stage=picker-folder-target", "stage=picker-folder-target"),
            ("stage=picker-folder-button", "stage=picker-folder-button"),
            ("stage=picker-folder-action", "stage=picker-folder-action"),
            ("stage=picker-folder-launch", "stage=picker-folder-launch"),
            ("stage=copy-success-not-seen", "stage=copy-success-not-seen"),
            (f"stage={PRIVATE_MARKER.lower().replace('_', '-')}", None),
            ("stage=picker-folder extra", None),
        ):
            with self.subTest(description=description):
                failure = (
                    '<failure message="synthetic">junit.framework.AssertionFailedError: '
                    f'{description}\n\tat {PRIVATE_MARKER}</failure>'
                )
                self.write_xml(
                    "TEST-plamo-stage.xml",
                    f"<testsuite>{testcase(key, extra_children=failure)}</testsuite>",
                )
                result = self.capture(suite="android-evidence-runtime-plamo-import")
                row = result["cases"][0]
                if expected is None:
                    self.assertNotIn("failure_stage", row)
                else:
                    self.assertEqual(row["failure_stage"], expected)
                self.assertNotIn(PRIVATE_MARKER, json.dumps(result))
                self.assertNotIn(PRIVATE_MESSAGE, json.dumps(result))

    def test_failure_line_rejects_untrusted_or_mismatched_frames(self):
        key = next(
            key for key in EXISTING_IDS
            if key.endswith("#testIndexJournalRecovery")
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
        root = Path(__file__).resolve().parent.parent
        directory = root / "android/app/src/androidTest/java/org/kotoha/app"
        evidence_directory = root / "android/app/src/evidenceRuntimeAndroidTest/java/org/kotoha/app"
        classes = {
            "android-existing": ["MainActivityPrivacyTest", "TextImportTest", "ModelPackageTest",
                                 "MainActivityBackupRouteTest"],
            "android-protected-key": ["ProtectedKeyProviderTest"],
            "android-draft-cipher": ["DraftCipherNativeJceTest"],
        }
        pattern = re.compile(r"public\s+void\s+(test\w+)\s*\(")

        def methods_for(name, source_directory=directory):
            source = (source_directory / f"{name}.java").read_text(encoding="utf-8")
            return {f"org.kotoha.app.{name}#{method}" for method in pattern.findall(source)}

        expected = {suite: set().union(*(methods_for(name) for name in names))
                    for suite, names in classes.items()}
        restart = "org.kotoha.app.MainActivityDraftRestartTest#"
        save, restore = restart + "testSaveEncryptedDraft", restart + "testRestoreEncryptedDraft"
        self.assertEqual(methods_for("MainActivityDraftRestartTest"), {save, restore})
        expected["android-existing"].add(save)
        expected["android-draft-restore"] = {restore}
        evidence_methods = methods_for("EvidenceRuntimeTest", evidence_directory)
        expected["android-evidence-runtime"] = {
            key for key in evidence_methods if key.endswith(
                ("#testNativeFailureAndCancellationTearDownBeforePackageLeaseRelease",
                 "#testF01RuleExamplesAreConsistent")
            )
        }
        expected["android-evidence-runtime-plamo"] = {
            key for key in evidence_methods if key.endswith("#testRealPlamoTranslatesOnEmulator")
        }
        expected["android-evidence-runtime-plamo-resource-probe"] = {
            key for key in evidence_methods if key.endswith("#testNativePlamoResourceMemoryProbe")
        }
        flow_methods = methods_for("PlamoImportFlowTest", evidence_directory)
        expected["android-evidence-runtime-plamo-import"] = {
            key for key in flow_methods
            if key.endswith("#testSelectedFolderImportCopyAndFreshSelection")
        }
        self.assertEqual({suite: set(cases) for suite, cases in summary.SUITES.items()}, expected)
        slugs = [slug for cases in summary.SUITES.values() for slug in cases.values()]
        self.assertEqual(len(set(slugs)), len(slugs))
        for slug in slugs:
            self.assertRegex(slug, r"^[a-z0-9-]+$")

    def test_restore_rejects_stale_save_results(self):
        restart = "org.kotoha.app.MainActivityDraftRestartTest#"
        suite = "android-draft-restore"
        self.write_xml("TEST-draft.xml", suite_xml([(restart + "testSaveEncryptedDraft", "passed")]))
        self.assert_unavailable(self.capture(suite), "unsupported_result", suite)
        self.write_xml("TEST-draft.xml", suite_xml([(restart + "testRestoreEncryptedDraft", "failed")]))
        result = self.capture(suite)
        self.assertEqual(result["counts"]["failed"], 1)
        self.assertNotIn(PRIVATE_MESSAGE, json.dumps(result))

    def test_workflow_adds_bounded_summaries_for_all_invocations(self):
        workflow = WORKFLOW.read_text(encoding="utf-8")
        job = workflow.split("\n  android:\n", 1)[1].split("\n  ios:\n", 1)[0]
        self.assertIn("Check privacy, model import, and draft save on Android Emulator", job)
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
            ("android-draft-restore", "android-draft-restore-instrumentation-summary",
             "android-draft-restore-instrumentation-summary.json"),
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
            self.assertIn(f"path: ${{{{ runner.temp }}}}/{output}", job)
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

    def _named_step_block(self, job, step_name):
        lines = job.splitlines()
        start = lines.index(f"      - name: {step_name}")
        end = next(
            (pos for pos in range(start + 1, len(lines)) if lines[pos].startswith("      - name: ")),
            len(lines),
        )
        return "\n".join(lines[start:end])


if __name__ == "__main__":
    unittest.main()
