"""Synthetic tests for bounded, allowlist-only XCTest evidence."""
import json
import os
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path
from textwrap import dedent
from unittest.mock import patch

from tools import xctest_ci_summary as summary
from tools.test_ci_summary import VALID_ENV, WORKFLOW

PRIVATE_MARKER = "SYNTHETIC_PATH_SENTINEL"
PRIVATE_MESSAGE = "Synthetic failure payload"
PRIVACY_ID = "RunnerTests/testPrivacyCoverIsIdempotentAndLeavesContentAttached()"
KEYCHAIN_ID = "DraftKeychainTests/testCreateOnlyItemRoundTrip()"
UNEXPECTED_ID = "DraftKeychainTests/testUnexpectedKeychainResultsUseFixedErrors()"
CANARY_ID = "DraftKeychainTests/testCreateItemOperationIdCanary()"
OPERATION_IDS = (
    "create-item", "delete-test-item", "read-after-duplicate-create", "read-after-invalid-configuration",
    "read-created-item", "read-initial-absence", "reject-duplicate-create", "reject-invalid-configuration",
)
CREATE_MARKER = "[kotoha-keychain-op:create-item]"
DELETE_MARKER = "[kotoha-keychain-op:delete-test-item]"


def round_trip(outcome, operation_outcome, *, failed=()):
    return {
        "id": "keychain-create-only-round-trip", "outcome": outcome,
        "operations": [
            {"id": operation, "outcome": "failed" if operation in failed else operation_outcome}
            for operation in OPERATION_IDS
        ],
    }


def node(kind, **fields):
    return {"nodeType": kind, "name": PRIVATE_MESSAGE, **fields}


def case(identifier=KEYCHAIN_ID, result="Passed", **fields):
    return node("Test Case", nodeIdentifier=identifier, result=result, **fields)


def canary_case(marker=None, result="Expected Failure"):
    if marker is None:
        return case(CANARY_ID, result)
    failure = f'XCTAssertTrue failed: ("false") is not equal to ("true") - {marker}'
    return case(CANARY_ID, result, children=[node("Failure Message", name=failure)])


def tree(*cases, include_canary=True):
    cases = list(cases)
    if (include_canary and cases
            and not any(isinstance(item, dict) and item.get("nodeIdentifier") == CANARY_ID
                        for item in cases)):
        cases.append(canary_case())
    return {
        "testNodes": [node("Test Plan", result="Failed", children=[
            node("Unit test bundle", children=[node("Test Suite", children=cases)]),
        ])],
        "testPlanConfigurations": [{"configurationName": PRIVATE_MESSAGE}],
        "devices": [{"deviceId": PRIVATE_MESSAGE}],
    }


class XCTestCiSummaryTests(unittest.TestCase):
    def setUp(self):
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.tmp = Path(directory.name)
        self.bundle = self.tmp / "synthetic.xcresult"
        self.bundle.mkdir()
        self.output = self.tmp / "summary.json"
        self.tool = self.tmp / "xcrun"
        self.tool_env = {"PATH": str(self.tmp)}

    def fake_tool(self, code):
        argv = ["xcresulttool", "get", "test-results", "tests", "--path", str(self.bundle)]
        self.tool.write_text(
            f"#!{sys.executable}\nimport os, sys, time\n"
            f"assert sys.argv[1:] == {argv!r}\n{code}\n",
            encoding="utf-8",
        )
        self.tool.chmod(0o700)

    def run_writer(self, suite, **metadata):
        return subprocess.run(
            [sys.executable, "-B", "-m", "tools.xctest_ci_summary", "--suite", suite,
             "--bundle", str(self.bundle), "--output", str(self.output),
             "--timeout-seconds", "2", "--max-output-bytes", "4096"],
            env=os.environ | VALID_ENV | self.tool_env | metadata, capture_output=True, timeout=5,
        )

    def from_payload(self, payload, suite="ios-native"):
        with patch.object(summary, "_read_test_results", return_value=payload):
            return self.capture(suite=suite)

    def capture(self, suite="ios-native", *, timeout=2, max_bytes=4096):
        return summary.build_summary(
            VALID_ENV, suite, self.bundle, timeout_seconds=timeout, max_output_bytes=max_bytes,
        )

    def assert_unavailable(self, result, reason, suite="ios-native"):
        self.assertEqual(result, {
            "schema_version": 4, "run_id": 123456, "attempt": 2, "sha": "a" * 40,
            "suite": suite, "availability": "unavailable", "reason": reason,
            "marker_canary": "unknown", "cases": [],
        })

    def test_ios_cli_emits_only_fixed_ids_and_outcomes(self):
        fixture = tree(
            case(PRIVACY_ID, "Failed", duration="0.01s", details=PRIVATE_MARKER, children=[
                node("Failure Message", name=f"{PRIVATE_MESSAGE} {PRIVATE_MARKER}", children=[
                    node("Source Code Reference", name=PRIVATE_MARKER, nodeIdentifier=PRIVATE_MARKER),
                    node("Attachment", name=PRIVATE_MARKER),
                ]),
                node("Runtime Warning"),
            ]),
            case("RunnerTests/testOptInNativeReadMemoryProfile()", "Skipped"),
            case("RunnerTests/testTextImportReaderScopeAndReadFailures()", "Expected Failure"),
            case("RunnerTests/testTextImportReaderEnforcesSizeBeforeAndDuringRead()"),
            case("RunnerTests/testTextImportOpenRejectsMissingOrInvalidLimit()"),
            case("RunnerTests/testTextImportImplicitRegistrationScenePickerAndDelegates()"),
            case("RunnerTests/testTextImportPresentationFailureClearsPendingAndDelegates()"),
            case(), case(UNEXPECTED_ID),
        )
        self.fake_tool(f"print({json.dumps(fixture)!r})\nprint({PRIVATE_MARKER!r}, file=sys.stderr)")
        proc = self.run_writer("ios-native")
        self.assertEqual((proc.returncode, proc.stdout, proc.stderr), (0, b"", b""))
        self.assertEqual(json.loads(self.output.read_bytes()), {
            "schema_version": 4, "run_id": 123456, "attempt": 2, "sha": "a" * 40,
            "suite": "ios-native", "availability": "available", "reason": None,
            "marker_canary": "unobserved",
            "cases": [
                {"id": "import-invalid-limit", "outcome": "passed"},
                {"id": "import-presentation-failure", "outcome": "passed"},
                {"id": "import-scene-picker", "outcome": "passed"},
                {"id": "import-scope-and-read-failures", "outcome": "expected_failure"},
                {"id": "import-size-enforcement", "outcome": "passed"},
                round_trip("passed", "passed"),
                {"id": "keychain-operation-create-item-id-canary", "outcome": "expected_failure"},
                {"id": "keychain-unexpected-results", "outcome": "passed"},
                {"id": "native-read-memory-profile", "outcome": "skipped"},
                {"id": "privacy-cover", "outcome": "failed"},
            ],
        })

    def test_macos_accepts_keychain_but_not_ios_cases(self):
        result = self.from_payload(json.dumps(tree(case(), case(UNEXPECTED_ID, "Failed"))).encode(), "macos-keychain")
        self.assertEqual(result["cases"], [
            round_trip("passed", "passed"),
            {"id": "keychain-operation-create-item-id-canary", "outcome": "expected_failure"},
            {"id": "keychain-unexpected-results", "outcome": "failed"},
        ])
        self.assertEqual(result["marker_canary"], "unobserved")
        result = self.from_payload(json.dumps(tree(case(PRIVACY_ID), case())).encode(), "macos-keychain")
        self.assert_unavailable(result, "unsupported_result", "macos-keychain")

    def test_failed_round_trip_reports_only_marked_operations(self):
        create = node("Failure Message", name=f'XCTAssertNil failed: "{PRIVATE_MESSAGE}" - {CREATE_MARKER}',
                      children=[node("Source Code Reference", name=PRIVATE_MARKER)])
        cleanup = node("Failure Message", name=f"XCTAssertTrue failed - {DELETE_MARKER}")
        duplicate = node("Failure Message", name="failed - [kotoha-keychain-op:reject-duplicate-create]")
        for children, failures in (
            ([create], ("create-item",)),
            ([create, node("Test Case Run", children=[node("Failure Message", name=CREATE_MARKER),
                                                      cleanup, duplicate])],
             ("create-item", "delete-test-item", "reject-duplicate-create")),
        ):
            with self.subTest(failures=failures):
                fixture = tree(case(result="Failed", children=children), case(UNEXPECTED_ID))
                self.fake_tool(f"print({json.dumps(fixture)!r})\nprint({PRIVATE_MARKER!r}, file=sys.stderr)")
                proc = self.run_writer("macos-keychain")
                self.assertEqual((proc.returncode, proc.stdout, proc.stderr), (0, b"", b""))
                encoded = self.output.read_text(encoding="utf-8")
                for sentinel in (PRIVATE_MARKER, PRIVATE_MESSAGE, "kotoha-keychain-op:"):
                    self.assertNotIn(sentinel, encoded)
                report = json.loads(encoded)
                self.assertEqual(report["availability"], "available")
                self.assertEqual(report["cases"], [
                    round_trip("failed", "unknown", failed=failures),
                    {"id": "keychain-operation-create-item-id-canary", "outcome": "expected_failure"},
                    {"id": "keychain-unexpected-results", "outcome": "passed"},
                ])

    def test_round_trip_ignores_unrecognized_malformed_and_out_of_scope_markers(self):
        names = (
            PRIVATE_MESSAGE, "[kotoha-keychain-op:unrecognized]", f"[kotoha-keychain-op:{PRIVATE_MARKER}]",
            CREATE_MARKER[:-1], CREATE_MARKER.upper(), f"{CREATE_MARKER} {PRIVATE_MESSAGE}",
            f"{PRIVATE_MESSAGE} - {CREATE_MARKER}", f'XCTAssertNil failed: "{CREATE_MARKER}"',
            f'XCTAssertNil failed: "{PRIVATE_MESSAGE}" - extra - {CREATE_MARKER}',
            f"{CREATE_MARKER} {CREATE_MARKER}", f"XCTAssertTrue failed - {CREATE_MARKER} - {DELETE_MARKER}",
        )
        children = [node("Failure Message", name=name, nodeIdentifier=CREATE_MARKER) for name in names]
        children.append(node("Attachment", name=CREATE_MARKER, children=[
            node("Failure Message", name=CREATE_MARKER),
        ]))
        fixture = tree(case(result="Failed", children=children), case(UNEXPECTED_ID, "Failed", children=[
            node("Failure Message", name=DELETE_MARKER),
        ]))
        report = self.from_payload(json.dumps(fixture).encode(), "macos-keychain")
        self.assertEqual(report["availability"], "available")
        self.assertEqual(report["cases"], [
            round_trip("failed", "unknown"),
            {"id": "keychain-operation-create-item-id-canary", "outcome": "expected_failure"},
            {"id": "keychain-unexpected-results", "outcome": "failed"},
        ])
        self.assertEqual(report["marker_canary"], "unobserved")

    def test_round_trip_skipped_or_expected_failure_does_not_infer_success(self):
        for result, case_outcome, operation_outcome in (
            ("Skipped", "skipped", "skipped"), ("Expected Failure", "expected_failure", "unknown"),
        ):
            with self.subTest(result=result):
                fixture = tree(case(result=result), case(UNEXPECTED_ID))
                report = self.from_payload(json.dumps(fixture).encode(), "macos-keychain")
                self.assertEqual(report["cases"][0], round_trip(case_outcome, operation_outcome))

    def test_operation_id_canary_case_id_is_independent_of_failure_text(self):
        for result, expected in (
            ("Expected Failure", "expected_failure"),
            ("Skipped", "skipped"),
            ("Passed", "passed"),
            ("Failed", "failed"),
        ):
            with self.subTest(result=result):
                fixture = tree(case(), case(UNEXPECTED_ID), canary_case(result=result))
                report = self.from_payload(json.dumps(fixture).encode())
                canary = next(
                    item for item in report["cases"]
                    if item["id"] == "keychain-operation-create-item-id-canary"
                )
                self.assertEqual(canary, {
                    "id": "keychain-operation-create-item-id-canary",
                    "outcome": expected,
                })
                self.assertNotIn("kotoha-keychain-op:", json.dumps(report))

    def test_marker_canary_requires_a_parsed_failure_message_and_never_echoes_it(self):
        cases = (
            (canary_case(), "unobserved"),
            (case(CANARY_ID, "Expected Failure", name=CREATE_MARKER), "unobserved"),
            (canary_case(marker=CREATE_MARKER), "observed"),
            (canary_case(marker=PRIVATE_MARKER), "unobserved"),
            (canary_case(marker=DELETE_MARKER), "unobserved"),
            (canary_case(marker=CREATE_MARKER[:-1]), "unobserved"),
            (case(CANARY_ID, "Expected Failure", children=[
                node("Failure Message", name=DELETE_MARKER),
                node("Failure Message", name=CREATE_MARKER),
            ]), "unobserved"),
            (canary_case(marker=CREATE_MARKER, result="Passed"), "unobserved"),
            (canary_case(marker=CREATE_MARKER, result="Failed"), "unexpected"),
            (canary_case(marker=CREATE_MARKER, result="Skipped"), "skipped"),
        )
        for canary, expected in cases:
            with self.subTest(canary=canary):
                fixture = tree(case(), case(UNEXPECTED_ID), canary)
                report = self.from_payload(json.dumps(fixture).encode())
                self.assertEqual(report["marker_canary"], expected)
                encoded = json.dumps(report)
                for value in ("kotoha-keychain-op:", PRIVATE_MARKER, PRIVATE_MESSAGE):
                    self.assertNotIn(value, encoded)
        missing = tree(case(), case(UNEXPECTED_ID), include_canary=False)
        report = self.from_payload(json.dumps(missing).encode(), "macos-keychain")
        self.assertEqual(report["availability"], "incomplete")
        self.assertEqual(report["marker_canary"], "unknown")

    def test_swift_operation_id_canary_keeps_marker_visibility_separate(self):
        path = Path(__file__).resolve().parents[1] / "apple/DraftKeychainTests.swift"
        source = path.read_text(encoding="utf-8")
        body = source.partition("  func testCreateItemOperationIdCanary() {\n")[2].partition("\n  }")[0]
        statements = dedent("\n".join(line for line in body.splitlines() if not line.strip().startswith("//")))
        self.assertEqual(statements, dedent(f'''\
            let marker = "{CREATE_MARKER}"
            XCTExpectFailure("Fixed XCTest operation-marker reporting canary", strict: true) {{
              XCTAssertTrue(false, marker)
            }} issueMatcher: {{ issue in
              issue.compactDescription.contains(marker)
            }}'''))

    def test_canary_marker_in_another_case_does_not_calibrate(self):
        round_trip_case = case(result="Failed", children=[
            node("Failure Message", name=CREATE_MARKER),
        ])
        fixture = tree(round_trip_case, case(UNEXPECTED_ID), canary_case(marker=PRIVATE_MARKER))
        report = self.from_payload(json.dumps(fixture).encode(), "macos-keychain")
        self.assertEqual(report["marker_canary"], "unobserved")
        self.assertEqual(report["cases"][0], round_trip("failed", "unknown", failed=("create-item",)))

    def test_malformed_or_unsupported_results_never_return_partial_cases(self):
        fixtures = (
            [], {"testNodes": []}, tree() | {"devices": [1]},
            tree() | {"devices": [{}, {}]},
            tree() | {"testPlanConfigurations": {}},
            tree() | {"testPlanConfigurations": [{}, {}]}, tree(),
            *(tree(bad, case()) for bad in (
                None, {"nodeType": "Test Case"}, node("Unrecognized node type"),
                node("Test Case", result="Failed"), case(result="Not Executed"), case(result="unknown"), case(result=None),
                case(result=[]), case(children={}), case(identifier=[]),
                case(children=[node("Unrecognized child type")]), case(KEYCHAIN_ID[:-2]),
                case("Target/" + KEYCHAIN_ID), case("Unrecognized/Test()"), case(),
            )),
        )
        good = json.dumps(tree(case())).encode()
        payloads = [b"{", b"\xff", b"[" * 5000, b'{"testNodes": [], ' + good[1:],
                    b'{"extra": NaN, ' + good[1:]]
        payloads.extend(json.dumps(fixture).encode() for fixture in fixtures)
        for index, raw in enumerate(payloads):
            with self.subTest(fixture=index):
                self.assert_unavailable(self.from_payload(raw), "unsupported_result")

    def test_incomplete_case_set_preserves_canary_visibility_without_inferring_operations(self):
        result = self.from_payload(
            json.dumps(tree(case(result="Failed"), canary_case(marker=CREATE_MARKER))).encode(),
            "macos-keychain",
        )
        self.assertEqual(result, {
            "schema_version": 4, "run_id": 123456, "attempt": 2, "sha": "a" * 40,
            "suite": "macos-keychain", "availability": "incomplete",
            "reason": "incomplete_case_set", "marker_canary": "observed",
            "cases": [
                round_trip("failed", "unknown"),
                {"id": "keychain-operation-create-item-id-canary", "outcome": "expected_failure"},
            ],
        })

    def test_missing_bundle_or_tool_failure_still_writes_unavailable(self):
        def assert_status(reason):
            proc = self.run_writer("macos-keychain")
            self.assertEqual((proc.returncode, proc.stdout, proc.stderr), (0, b"", b""))
            self.assert_unavailable(json.loads(self.output.read_bytes()), reason, "macos-keychain")
            self.output.unlink()

        assert_status("tool_failure")  # Missing executable.
        self.fake_tool(f"print({json.dumps(tree(case()))!r})\n"
                       f"print({PRIVATE_MESSAGE!r}, file=sys.stderr)\nsys.exit(1)")
        assert_status("tool_failure")  # Nonzero exit even with usable stdout.
        self.bundle.rmdir()
        assert_status("missing_bundle")

    def test_invalid_metadata_does_not_write_or_echo_input(self):
        proc = self.run_writer("ios-native", KOTOHA_GITHUB_SHA=PRIVATE_MARKER)
        self.assertEqual((proc.returncode, proc.stdout, proc.stderr),
                         (2, b"", b"Unable to write sanitized XCTest summary\n"))
        self.assertFalse(self.output.exists())

    def test_capture_enforces_byte_limit_and_deadline(self):
        with patch.dict(os.environ, self.tool_env):
            self.fake_tool("os.write(1, b'x' * 32)")
            self.assertEqual(
                summary._read_test_results(self.bundle, timeout_seconds=2, max_output_bytes=32), b"x" * 32,
            )
            self.fake_tool("os.write(1, b'x' * 33)\ntime.sleep(3)")
            self.assert_unavailable(self.capture(max_bytes=32), "output_too_large")
            for prefix in ("", "os.close(1)\n"):
                with self.subTest(closed_stdout=bool(prefix)):
                    self.fake_tool(prefix + "time.sleep(2)")
                    self.assert_unavailable(self.capture(timeout=0.2), "tool_timeout")

    def test_workflow_only_collects_from_the_two_failed_steps(self):
        workflow = WORKFLOW.read_text(encoding="utf-8")
        steps = workflow.split("\n      - name: ")
        self.assertIn("tools/test_xctest_ci_summary.py", workflow)
        self.assertEqual(workflow.count("-resultBundlePath"), 2)
        for test_id, suite in (("ios-native-tests", "ios-native"),
                               ("macos-native-keychain-test", "macos-keychain")):
            slug = f"{suite}-xctest-summary"
            bundle = f"{suite}-tests.xcresult"
            native, writer, cleanup, upload = [next(step for step in steps if match in step) for match in (
                f"\n        id: {test_id}\n", f"\n        id: {slug}\n",
                f'run: rm -rf -- "${{RUNNER_TEMP:?}}/{bundle}"',
                f"name: {slug}-${{{{ github.run_attempt }}}}",
            )]
            self.assertIn(f'-resultBundlePath "$RUNNER_TEMP/{bundle}"', native)
            self.assertIn(f"always() && steps.{test_id}.outcome == 'failure'", writer)
            self.assertIn(f'--suite {suite} --bundle "$bundle"', writer)
            self.assertIn(f'bundle="${{RUNNER_TEMP:?}}/{bundle}"', writer)
            self.assertIn('trap \'rm -rf -- "$bundle" 2>/dev/null\' EXIT', writer)
            self.assertIn(f'--output "$RUNNER_TEMP/{slug}.json"', writer)
            self.assertIn("if: ${{ always() }}", cleanup)
            self.assertIn(f"always() && steps.{slug}.outcome == 'success'", upload)
            self.assertIn(f"path: ${{{{ runner.temp }}}}/{slug}.json", upload)
            self.assertIn("retention-days: 7", upload)
            self.assertNotIn(".xcresult", upload)
            for step in (writer, cleanup, upload):
                self.assertIn("continue-on-error: true", step)


if __name__ == "__main__":
    unittest.main()
