"""Synthetic tests for bounded, allowlist-only XCTest evidence."""
import json
import os
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

from tools import xctest_ci_summary as summary
from tools.test_ci_summary import VALID_ENV, WORKFLOW

PRIVATE_MARKER = "SYNTHETIC_PATH_SENTINEL"
PRIVATE_MESSAGE = "Synthetic failure payload"
PRIVACY_ID = "RunnerTests/testPrivacyCoverIsIdempotentAndLeavesContentAttached()"
RUNNER_CASES = {
    PRIVACY_ID: "privacy-cover",
    "RunnerTests/testOptInNativeReadMemoryProfile()": "native-read-memory-profile",
    "RunnerTests/testSpeechLanguageSelectionRequiresExactOrUniqueBaseMatch()": "speech-language-selection",
    "RunnerTests/testAudioImportBoundsAndScopedAccessLifetime()": "audio-import-bounds-and-scope",
    "RunnerTests/testSpeechRequestRequiresOnDeviceRecognitionAndDisablesPartialResults()": "speech-request-on-device",
    "RunnerTests/testAudioReaderEnforcesRealFileDurationLimit()": "audio-duration-limit",
    "RunnerTests/testMovieAudioExtractionProducesPlayableM4AAndRemovesTemp()": "movie-audio-extraction-success",
    "RunnerTests/testMovieAudioExtractionFailsClosedWithoutSingleAudioTrack()": "movie-audio-no-or-ambiguous-track",
    "RunnerTests/testMovieAudioExtractionEnforcesSourceSizeAndDurationBounds()": "movie-audio-bounds",
    "RunnerTests/testMovieAudioExtractionCancellationIgnoresLateExportAndRemovesTemp()": "movie-audio-cancellation-cleanup",
    "RunnerTests/testTextImportReaderScopeAndReadFailures()": "import-scope-and-read-failures",
    "RunnerTests/testTextImportReaderEnforcesSizeBeforeAndDuringRead()": "import-size-enforcement",
    "RunnerTests/testImageTextReaderUsesRuntimeLanguageAndFailsClosed()": "image-reader-runtime-language",
    "RunnerTests/testPdfImageRecognitionPreservesRotatedPageBounds()": "pdf-image-rotated-page-bounds",
    "RunnerTests/testTextImportOpenRejectsMissingOrInvalidLimit()": "import-invalid-limit",
    "RunnerTests/testImageTextOpenRejectsInvalidArgumentsAndEmptyLanguage()": "image-open-invalid-arguments",
    "RunnerTests/testAudioTextRouteIsEnabledByDeploymentDefault()": "audio-route-enabled-by-deployment-default",
    "RunnerTests/testAudioTextRouteFailsClosedWhenDeploymentGateIsOff()": "audio-route-fails-closed-when-disabled",
    "RunnerTests/testAudioTextOpenRejectsInvalidArgumentsAndEmptyLanguage()": "audio-open-invalid-arguments",
    "RunnerTests/testSelectedAudioTranscriptionRunsOnDeviceWhenSimulatorSupportsIt()": "audio-transcription-on-device",
    "RunnerTests/testTextImportImplicitRegistrationScenePickerAndDelegates()": "import-scene-picker",
    "RunnerTests/testTextImportPresentationFailureClearsPendingAndDelegates()": "import-presentation-failure",
    "RunnerTests/testBackupReaderAcceptsAnyNameAndEnforcesMaxBytes()": "backup-reader-bounds",
    "RunnerTests/testBackupOpenRejectsMissingOrInvalidLimit()": "backup-open-invalid-limit",
    "RunnerTests/testBackupOpenPickedFixtureAndCancel()": "backup-open-picker-cancel",
    "RunnerTests/testBackupCreatePickedAndCancelRemoveTempFile()": "backup-create-picker-cancel",
    "RunnerTests/testBackupCreateRejectsInvalidArguments()": "backup-create-invalid-arguments",
}
RUNNER_RESULTS = {
    PRIVACY_ID: "Failed",
    "RunnerTests/testOptInNativeReadMemoryProfile()": "Skipped",
    "RunnerTests/testTextImportReaderScopeAndReadFailures()": "Expected Failure",
    "RunnerTests/testSelectedAudioTranscriptionRunsOnDeviceWhenSimulatorSupportsIt()": "Skipped",
}
KEYCHAIN_ID = "DraftKeychainTests/testCreateOnlyItemRoundTrip()"
UNEXPECTED_ID = "DraftKeychainTests/testUnexpectedKeychainResultsUseFixedErrors()"
CREATE_ID = "DraftKeychainTests/testCreateItem()"
OPERATION_CASES = {
    CREATE_ID: "keychain-operation-create-item",
    "DraftKeychainTests/testDeleteTestItem()": "keychain-operation-delete-test-item",
    "DraftKeychainTests/testReadAfterDuplicateCreate()": "keychain-operation-read-after-duplicate-create",
    "DraftKeychainTests/testReadAfterInvalidConfiguration()": "keychain-operation-read-after-invalid-configuration",
    "DraftKeychainTests/testReadCreatedItem()": "keychain-operation-read-created-item",
    "DraftKeychainTests/testReadInitialAbsence()": "keychain-operation-read-initial-absence",
    "DraftKeychainTests/testRejectDuplicateCreate()": "keychain-operation-reject-duplicate-create",
    "DraftKeychainTests/testRejectInvalidConfiguration()": "keychain-operation-reject-invalid-configuration",
}
ROUND_TRIP = {"id": "keychain-create-only-round-trip", "outcome": "passed"}
UNEXPECTED = {"id": "keychain-unexpected-results", "outcome": "passed"}
CREATE_STATUS = {
    "schema_version": 1, "case_id": "keychain-operation-create-item", "category": "missing_entitlement",
}
XCUI_ENGLISH_SOURCE_ID = "LanguageFieldAccessibilityTests/testEnglishSourceLanguageField()"
XCUI_ENGLISH_TARGET_ID = "LanguageFieldAccessibilityTests/testEnglishTargetLanguageField()"
XCUI_JAPANESE_SOURCE_ID = "LanguageFieldAccessibilityTests/testJapaneseSourceLanguageField()"
XCUI_JAPANESE_TARGET_ID = "LanguageFieldAccessibilityTests/testJapaneseTargetLanguageField()"
XCUI_IMPORT_ID = "LanguageFieldAccessibilityTests/testImportChannelPresentsSystemPickerAndCancellationKeepsDraft()"
XCUI_CASES = {
    XCUI_ENGLISH_SOURCE_ID: "english-source-language-field",
    XCUI_ENGLISH_TARGET_ID: "english-target-language-field",
    XCUI_JAPANESE_SOURCE_ID: "japanese-source-language-field",
    XCUI_JAPANESE_TARGET_ID: "japanese-target-language-field",
    XCUI_IMPORT_ID: "import-channel-system-picker-cancellation-keeps-draft",
}


def node(kind, **fields):
    return {"nodeType": kind, "name": PRIVATE_MESSAGE, **fields}


def case(identifier=KEYCHAIN_ID, result="Passed", **fields):
    return node("Test Case", nodeIdentifier=identifier, result=result, **fields)


def tree(*cases):
    return {
        "testNodes": [node("Test Plan", result="Failed", children=[
            node("Unit test bundle", children=[node("Test Suite", children=list(cases))]),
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

    def run_writer(self, suite, *options, max_output_bytes=4096, **metadata):
        return subprocess.run(
            [sys.executable, "-B", "-m", "tools.xctest_ci_summary", "--suite", suite,
             "--bundle", str(self.bundle), "--output", str(self.output),
             "--timeout-seconds", "2", "--max-output-bytes", str(max_output_bytes), *options],
            env=os.environ | VALID_ENV | self.tool_env | metadata, capture_output=True, timeout=5,
        )

    def from_tree(self, *cases, suite="macos-keychain"):
        return self.from_payload(json.dumps(tree(*cases)).encode(), suite)

    def from_payload(self, payload, suite="ios-native"):
        with patch.object(summary, "_read_test_results", return_value=payload):
            return self.capture(suite=suite)

    def capture(self, suite="ios-native", *, timeout=2, max_bytes=4096):
        return summary.build_summary(
            VALID_ENV, suite, self.bundle, timeout_seconds=timeout, max_output_bytes=max_bytes,
        )

    def assert_unavailable(self, result, reason, suite="ios-native", *, category="unavailable"):
        expected = {
            "schema_version": 5, "run_id": 123456, "attempt": 2, "sha": "a" * 40,
            "suite": suite, "availability": "unavailable", "reason": reason,
            "cases": [],
        }
        if suite == "macos-keychain":
            expected.update(schema_version=6, create_item_status_category=category)
        self.assertEqual(result, expected)

    def test_ios_cli_emits_only_fixed_ids_and_outcomes(self):
        expected_allowlist = {
            **RUNNER_CASES,
            KEYCHAIN_ID: ROUND_TRIP["id"],
            UNEXPECTED_ID: UNEXPECTED["id"],
            **OPERATION_CASES,
        }
        self.assertEqual(summary.SUITES["ios-native"], expected_allowlist)
        fixture = tree(
            case(PRIVACY_ID, RUNNER_RESULTS[PRIVACY_ID], duration="0.01s", details=PRIVATE_MARKER, children=[
                node("Failure Message", name=f"{PRIVATE_MESSAGE} {PRIVATE_MARKER}", children=[
                    node("Source Code Reference", name=PRIVATE_MARKER, nodeIdentifier=PRIVATE_MARKER),
                    node("Attachment", name=PRIVATE_MARKER),
                ]),
                node("Runtime Warning"),
            ]),
            *(
                case(identifier, RUNNER_RESULTS.get(identifier, "Passed"))
                for identifier in RUNNER_CASES
                if identifier != PRIVACY_ID
            ),
            case(), case(UNEXPECTED_ID), *(case(identifier) for identifier in OPERATION_CASES),
        )
        self.fake_tool(f"print({json.dumps(fixture)!r})\nprint({PRIVATE_MARKER!r}, file=sys.stderr)")
        sidecar = self.tmp / "sidecar.json"
        sidecar.write_text(json.dumps(CREATE_STATUS), encoding="utf-8")
        proc = self.run_writer("ios-native", "--create-status-sidecar", str(sidecar), max_output_bytes=16384)
        self.assertEqual((proc.returncode, proc.stdout, proc.stderr), (0, b"", b""))
        expected_outcomes = {
            slug: RUNNER_RESULTS.get(identifier, "Passed").replace(" ", "_").lower()
            for identifier, slug in RUNNER_CASES.items()
        }
        expected_outcomes.update({slug: "passed" for slug in OPERATION_CASES.values()})
        expected_outcomes.update({ROUND_TRIP["id"]: ROUND_TRIP["outcome"], UNEXPECTED["id"]: UNEXPECTED["outcome"]})
        self.assertEqual(json.loads(self.output.read_bytes()), {
            "schema_version": 5, "run_id": 123456, "attempt": 2, "sha": "a" * 40,
            "suite": "ios-native", "availability": "available", "reason": None,
            "cases": [
                {"id": slug, "outcome": outcome}
                for slug, outcome in sorted(expected_outcomes.items())
            ],
        })

    def test_macos_reports_operation_outcomes_independently_of_round_trip(self):
        overrides = {
            CREATE_ID: "Failed",
            "DraftKeychainTests/testReadCreatedItem()": "Skipped",
        }
        result = self.from_tree(
            case(result="Failed"), case(UNEXPECTED_ID),
            *(case(identifier, overrides.get(identifier, "Passed")) for identifier in OPERATION_CASES),
        )
        self.assertEqual((result["availability"], result["reason"]), ("available", None))
        self.assertEqual(result["cases"], [
            ROUND_TRIP | {"outcome": "failed"},
            *({"id": slug, "outcome": overrides.get(identifier, "Passed").lower()}
              for identifier, slug in OPERATION_CASES.items()),
            UNEXPECTED,
        ])
        self.assert_unavailable(self.from_tree(case(PRIVACY_ID), case()), "unsupported_result", "macos-keychain")

    def test_macos_sidecar_is_independent_of_xcresult(self):
        sidecar = self.tmp / f"{PRIVATE_MARKER}.json"
        sidecar.write_text(json.dumps(CREATE_STATUS), encoding="utf-8")
        self.bundle.rmdir()
        proc = self.run_writer("macos-keychain", "--create-status-sidecar", str(sidecar))
        self.assertEqual((proc.returncode, proc.stdout, proc.stderr), (0, b"", b""))
        self.assert_unavailable(json.loads(self.output.read_bytes()), "missing_bundle", "macos-keychain",
                                category="missing_entitlement")

    def test_macos_unsafe_or_missing_sidecar_does_not_leak_or_affect_cases(self):
        sidecar = self.tmp / f"{PRIVATE_MARKER}.json"
        fixture = json.dumps(tree(case(CREATE_ID, "Failed")))
        expected = {
            "schema_version": 6, "run_id": 123456, "attempt": 2, "sha": "a" * 40,
            "suite": "macos-keychain", "availability": "incomplete", "reason": "incomplete_case_set",
            "cases": [{"id": "keychain-operation-create-item", "outcome": "failed"}],
            "create_item_status_category": "unavailable",
        }

        def assert_category(category):
            with patch.object(summary, "_read_test_results", return_value=fixture.encode()):
                result = summary.build_summary(
                    VALID_ENV, "macos-keychain", self.bundle, timeout_seconds=2, max_output_bytes=4096,
                    create_status_sidecar=sidecar,
                )
            self.assertEqual(result, expected | {"create_item_status_category": category})

        assert_category("unavailable")  # File missing.
        valid = json.dumps(CREATE_STATUS).encode()
        sidecar.write_bytes(valid)
        assert_category("missing_entitlement")
        payloads = [
            json.dumps(CREATE_STATUS | changes).encode() for changes in (
                {"extra": f"/synthetic/{PRIVATE_MARKER}"},
                {"category": PRIVATE_MARKER}, {"category": -34018}, {"category": "-34018"},
                {"category": [PRIVATE_MARKER]}, {"case_id": PRIVATE_MARKER},
                {"schema_version": 2}, {"schema_version": True}, {"schema_version": 1.0},
            )
        ] + [b'{"category": "success", ' + valid[1:], valid.ljust(257, b" "), valid[:-1], b"\xff", b"{}"]
        for index, payload in enumerate(payloads):
            with self.subTest(fixture=index):
                sidecar.write_bytes(payload)
                assert_category("unavailable")
        sidecar.unlink()
        target = self.tmp / "target.json"
        target.write_bytes(valid)
        sidecar.symlink_to(target)
        assert_category("unavailable")
        sidecar.unlink()
        os.mkfifo(sidecar)
        assert_category("unavailable")

        sidecar.unlink()
        sidecar.write_bytes(payloads[0])  # Check the CLI is also quiet with a marker in the input.
        self.fake_tool(f"print({fixture!r})")
        proc = self.run_writer("macos-keychain", "--create-status-sidecar", str(sidecar))
        self.assertEqual((proc.returncode, proc.stdout, proc.stderr), (0, b"", b""))
        self.assertEqual(json.loads(self.output.read_bytes()), expected)

    def test_individual_operation_ids_report_only_the_observed_outcome(self):
        for identifier, slug in OPERATION_CASES.items():
            for outcome in ("passed", "failed", "skipped"):
                with self.subTest(identifier=identifier, outcome=outcome):
                    result = self.from_tree(case(identifier, outcome.capitalize()))
                    self.assertEqual((result["availability"], result["reason"]),
                                     ("incomplete", "incomplete_case_set"))
                    self.assertEqual(result["cases"], [{"id": slug, "outcome": outcome}])

    def test_missing_operation_cannot_be_inferred_from_a_passed_round_trip(self):
        missing = "DraftKeychainTests/testReadAfterDuplicateCreate()"
        # Even a diagnostic node carrying an allowlisted ID is not a test case.
        diagnostic = node("Failure Message", nodeIdentifier=missing, result="Passed")
        result = self.from_tree(
            case(children=[diagnostic]), case(UNEXPECTED_ID),
            *(case(identifier) for identifier in OPERATION_CASES if identifier != missing),
        )
        self.assertEqual((result["availability"], result["reason"]), ("incomplete", "incomplete_case_set"))
        self.assertEqual(result["cases"], [
            ROUND_TRIP,
            *({"id": slug, "outcome": "passed"} for identifier, slug in OPERATION_CASES.items()
              if identifier != missing),
            UNEXPECTED,
        ])

    def test_unknown_duplicate_or_absent_operation_id_fails_closed(self):
        valid = case(CREATE_ID)
        for bad in (
            case("DraftKeychainTests/testUnknownOperation()"),
            case("DraftKeychainTests/testCreateItemOperationIdCanary()"),
            case(CREATE_ID, "Failed"),
            node("Test Case", result="Passed"),
            node("Test Case", nodeIdentifier="DraftKeychainTests/testDeleteTestItem()"),
        ):
            with self.subTest(bad=bad):
                self.assert_unavailable(self.from_tree(valid, bad), "unsupported_result", "macos-keychain")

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

    def test_ios_xcui_exact_allowlist_matches_five_language_field_cases(self):
        self.assertEqual(summary.SUITES["ios-xcui"], XCUI_CASES)
        self.assertEqual(
            set(summary.SUITES["ios-xcui"]),
            {
                "LanguageFieldAccessibilityTests/testEnglishSourceLanguageField()",
                "LanguageFieldAccessibilityTests/testEnglishTargetLanguageField()",
                "LanguageFieldAccessibilityTests/testJapaneseSourceLanguageField()",
                "LanguageFieldAccessibilityTests/testJapaneseTargetLanguageField()",
                "LanguageFieldAccessibilityTests/testImportChannelPresentsSystemPickerAndCancellationKeepsDraft()",
            },
        )

    def test_ios_xcui_cli_emits_only_fixed_ids_and_outcomes(self):
        fixture = tree(
            case(XCUI_ENGLISH_SOURCE_ID, "Passed", duration="0.01s", details=PRIVATE_MARKER, children=[
                node("Failure Message", name=f"{PRIVATE_MESSAGE} {PRIVATE_MARKER}", children=[
                    node("Source Code Reference", name=PRIVATE_MARKER, nodeIdentifier=PRIVATE_MARKER),
                    node("Attachment", name=PRIVATE_MARKER),
                ]),
                node("Runtime Warning"),
            ]),
            case(XCUI_ENGLISH_TARGET_ID, "Failed"),
            case(XCUI_JAPANESE_SOURCE_ID, "Skipped"),
            case(XCUI_JAPANESE_TARGET_ID, "Passed"),
            case(XCUI_IMPORT_ID, "Failed"),
        )
        self.fake_tool(f"print({json.dumps(fixture)!r})\nprint({PRIVATE_MARKER!r}, file=sys.stderr)")
        proc = self.run_writer("ios-xcui")
        self.assertEqual((proc.returncode, proc.stdout, proc.stderr), (0, b"", b""))
        payload = json.loads(self.output.read_bytes())
        self.assertEqual(payload, {
            "schema_version": 5, "run_id": 123456, "attempt": 2, "sha": "a" * 40,
            "suite": "ios-xcui", "availability": "available", "reason": None,
            "cases": [
                {"id": "english-source-language-field", "outcome": "passed"},
                {"id": "english-target-language-field", "outcome": "failed"},
                {"id": "import-channel-system-picker-cancellation-keeps-draft", "outcome": "failed"},
                {"id": "japanese-source-language-field", "outcome": "skipped"},
                {"id": "japanese-target-language-field", "outcome": "passed"},
            ],
        })
        self.assertNotIn(PRIVATE_MARKER, json.dumps(payload))
        self.assertNotIn(PRIVATE_MESSAGE, json.dumps(payload))

    def test_ios_xcui_reports_all_outcomes_per_case(self):
        for identifier, slug in XCUI_CASES.items():
            for outcome, expected in (("Passed", "passed"), ("Failed", "failed"), ("Skipped", "skipped")):
                with self.subTest(identifier=identifier, outcome=outcome):
                    result = self.from_payload(
                        json.dumps(tree(case(identifier, outcome))).encode(), "ios-xcui",
                    )
                    self.assertEqual((result["availability"], result["reason"]),
                                     ("incomplete", "incomplete_case_set"))
                    self.assertEqual(result["cases"], [{"id": slug, "outcome": expected}])
                    self.assertNotIn(PRIVATE_MARKER, json.dumps(result))

    def test_ios_xcui_incomplete_subset_preserves_only_observed_cases(self):
        missing = XCUI_IMPORT_ID
        result = self.from_payload(
            json.dumps(tree(*(
                case(identifier) for identifier in XCUI_CASES if identifier != missing
            ))).encode(),
            "ios-xcui",
        )
        self.assertEqual((result["availability"], result["reason"]), ("incomplete", "incomplete_case_set"))
        self.assertEqual(result["cases"], [
            {"id": slug, "outcome": "passed"}
            for identifier, slug in sorted(XCUI_CASES.items(), key=lambda item: item[1])
            if identifier != missing
        ])
        # A diagnostic node carrying an allowlisted ID is not a test case.
        diagnostic = node("Failure Message", nodeIdentifier=missing, result="Passed")
        lonely = self.from_payload(
            json.dumps(tree(case(XCUI_ENGLISH_SOURCE_ID, children=[diagnostic]))).encode(), "ios-xcui",
        )
        self.assertEqual((lonely["availability"], lonely["reason"]), ("incomplete", "incomplete_case_set"))
        self.assertEqual(lonely["cases"], [{"id": "english-source-language-field", "outcome": "passed"}])

    def test_ios_xcui_unknown_duplicate_or_malformed_fails_closed(self):
        valid = case(XCUI_ENGLISH_SOURCE_ID)
        for bad in (
            case("LanguageFieldAccessibilityTests/testUnknownCase()"),
            case("LanguageFieldAccessibilityTests/testEnglishSourceLanguageFieldOperationIdCanary()"),
            case(XCUI_ENGLISH_SOURCE_ID, "Failed"),
            node("Test Case", result="Passed"),
            node("Test Case", nodeIdentifier=XCUI_JAPANESE_SOURCE_ID),
        ):
            with self.subTest(bad=bad):
                self.assert_unavailable(
                    self.from_payload(json.dumps(tree(valid, bad)).encode(), "ios-xcui"),
                    "unsupported_result", "ios-xcui",
                )
        malformed = (
            tree(),
            tree() | {"devices": [{}, {}]},
            tree(valid, None),
            tree(valid, node("Unrecognized node type")),
            tree(valid, case(XCUI_ENGLISH_TARGET_ID, "Not Executed")),
            tree(valid, case(result="Failed")),
        )
        good = json.dumps(tree(valid)).encode()
        payloads = [b"{", b"\xff", b'{"testNodes": [], ' + good[1:]]
        payloads.extend(json.dumps(fixture).encode() for fixture in malformed)
        for index, raw in enumerate(payloads):
            with self.subTest(fixture=index):
                self.assert_unavailable(self.from_payload(raw, "ios-xcui"), "unsupported_result", "ios-xcui")

    def test_ios_xcui_missing_bundle_or_tool_bounds_still_write_unavailable(self):
        def assert_status(reason):
            proc = self.run_writer("ios-xcui")
            self.assertEqual((proc.returncode, proc.stdout, proc.stderr), (0, b"", b""))
            self.assert_unavailable(json.loads(self.output.read_bytes()), reason, "ios-xcui")
            encoded = self.output.read_bytes().decode("utf-8")
            self.assertNotIn(PRIVATE_MARKER, encoded)
            self.assertNotIn(PRIVATE_MESSAGE, encoded)
            self.output.unlink()

        assert_status("tool_failure")  # Missing executable.
        self.fake_tool(
            f"print({json.dumps(tree(case(XCUI_ENGLISH_SOURCE_ID)))!r})\n"
            f"print({PRIVATE_MESSAGE!r}, file=sys.stderr)\nsys.exit(1)"
        )
        assert_status("tool_failure")  # Nonzero exit even with usable stdout.
        with patch.dict(os.environ, self.tool_env):
            self.fake_tool("os.write(1, b'x' * 33)\ntime.sleep(3)")
            self.assert_unavailable(self.capture(suite="ios-xcui", max_bytes=32), "output_too_large", "ios-xcui")
            for prefix in ("", "os.close(1)\n"):
                with self.subTest(closed_stdout=bool(prefix)):
                    self.fake_tool(prefix + "time.sleep(2)")
                    self.assert_unavailable(
                        self.capture(suite="ios-xcui", timeout=0.2), "tool_timeout", "ios-xcui",
                    )
        self.bundle.rmdir()
        assert_status("missing_bundle")

    def test_workflow_only_collects_completed_native_tests(self):
        workflow = WORKFLOW.read_text(encoding="utf-8")
        steps = workflow.split("\n      - name: ")
        self.assertIn("tools/test_xctest_ci_summary.py", workflow)
        voiceover = next(step for step in steps if "\n        id: macos-native-export-ui-test\n" in step)
        retained_voiceover = next(
            step for step in steps if "\n        id: macos-native-export-result-upload\n" in step
        )
        self.assertIn('result_bundle="$RUNNER_TEMP/macos-voiceover-${GITHUB_RUN_ID}-${GITHUB_RUN_ATTEMPT}.xcresult"', voiceover)
        self.assertIn('-resultBundlePath "$result_bundle"', voiceover)
        self.assertIn(
            "if: ${{ always() && (steps.macos-native-export-ui-test.outcome == 'success' || steps.macos-native-export-ui-test.outcome == 'failure') }}",
            retained_voiceover,
        )
        self.assertIn("retention-days: 7", retained_voiceover)
        self.assertEqual(workflow.count("TEST_RUNNER_KOTOHA_KEYCHAIN_CREATE_STATUS_PATH"), 1)
        self.assertEqual(workflow.count("--create-status-sidecar"), 1)
        for test_id, suite in (("ios-native-tests", "ios-native"),
                               ("macos-native-keychain-test", "macos-keychain")):
            slug = f"{suite}-xctest-summary"
            bundle = f"{suite}-tests.xcresult"
            native, writer, cleanup, upload = [next(step for step in steps if match in step) for match in (
                f"\n        id: {test_id}\n", f"\n        id: {slug}\n",
                f'rm -rf -- "${{RUNNER_TEMP:?}}/{bundle}"',
                f"name: {slug}-${{{{ github.run_attempt }}}}",
            )]
            self.assertIn(f'-resultBundlePath "$RUNNER_TEMP/{bundle}"', native)
            # Pin the whole gate: success and failure only, not skipped or cancelled.
            outcome = f"steps.{test_id}.outcome"
            self.assertIn(
                f"        if: ${{{{ always() && ({outcome} == 'success' || {outcome} == 'failure') }}}}",
                writer.splitlines(),
            )
            self.assertIn(f'--suite {suite} --bundle "$bundle"', writer)
            self.assertIn(f'bundle="${{RUNNER_TEMP:?}}/{bundle}"', writer)
            trap_paths = '"$bundle"'
            if suite == "macos-keychain":
                sidecar = ('${HOME:?}/Library/Containers/org.kotoha.app/Data/'
                           'macos-keychain-create-status-${GITHUB_RUN_ID}-${GITHUB_RUN_ATTEMPT}.json')
                self.assertIn(f'TEST_RUNNER_KOTOHA_KEYCHAIN_CREATE_STATUS_PATH="{sidecar}"', native)
                self.assertIn(f'sidecar="{sidecar}"', writer)
                self.assertIn('--create-status-sidecar "$sidecar"', writer)
                self.assertIn(f'"{sidecar}"', cleanup)
                self.assertNotIn("macos-keychain-create-status", upload)
                trap_paths += ' "$sidecar"'
            self.assertIn(f"trap 'rm -rf -- {trap_paths} 2>/dev/null' EXIT", writer)
            self.assertIn(f'--output "$RUNNER_TEMP/{slug}.json"', writer)
            self.assertIn("if: ${{ always() }}", cleanup)
            self.assertIn(f"always() && steps.{slug}.outcome == 'success'", upload)
            self.assertIn(f"path: ${{{{ runner.temp }}}}/{slug}.json", upload)
            self.assertIn("retention-days: 7", upload)
            self.assertNotIn(".xcresult", upload)
            for step in (writer, cleanup, upload):
                self.assertIn("continue-on-error: true", step)

    def test_workflow_retains_failure_only_ios_xcui_attachments(self):
        workflow = WORKFLOW.read_text(encoding="utf-8")
        steps = workflow.split("\n      - name: ")
        slug = "ios-xcui-xctest-summary"
        bundle = "ios-xcui-tests.xcresult"
        runtime, writer, attachment_export, attachment_upload, cleanup, summary_upload = [
            next(step for step in steps if match in step)
            for match in (
                "\n        id: ios-xcui-runtime\n",
                f"\n        id: {slug}\n",
                "\n        id: ios-xcui-attachments-export\n",
                "name: ios-xcui-attachments-${{ github.run_attempt }}",
                f'rm -rf -- "${{RUNNER_TEMP:?}}/{bundle}"',
                f"name: {slug}-${{{{ github.run_attempt }}}}",
            )
        ]
        self.assertIn(f'-resultBundlePath "$RUNNER_TEMP/{bundle}"', runtime)
        self.assertIn(
            "if: ${{ always() && steps.ios-xcui-runtime.outcome == 'failure' }}",
            attachment_export,
        )
        self.assertIn(f'bundle="$RUNNER_TEMP/{bundle}"', attachment_export)
        self.assertIn(
            'xcrun xcresulttool export attachments --path "$bundle" --output-path "$raw_dir"',
            attachment_export,
        )
        self.assertIn(
            'python3 tools/export_xctest_attachments.py "$raw_dir" "$attachments_dir"',
            attachment_export,
        )
        self.assertLess(steps.index(writer), steps.index(attachment_export))
        self.assertLess(steps.index(attachment_export), steps.index(cleanup))
        self.assertIn(
            "if: ${{ always() && steps.ios-xcui-attachments-export.outcome == 'success' }}",
            attachment_upload,
        )
        self.assertIn(
            "ios-xcui-attachments-${{ github.run_attempt }}", attachment_upload
        )
        self.assertIn("retention-days: 7", attachment_upload)
        self.assertNotIn(".xcresult", attachment_upload)
        self.assertIn(
            "        if: ${{ always() && steps.ios-xcui-checkout.outcome == 'success' }}",
            writer.splitlines(),
        )
        self.assertIn(f"--suite ios-xcui --bundle \"$bundle\"", writer)
        self.assertIn(f'bundle="${{RUNNER_TEMP:?}}/{bundle}"', writer)
        self.assertIn("--timeout-seconds 15", writer)
        self.assertIn("--max-output-bytes 2097152", writer)
        self.assertNotIn("trap 'rm -rf -- \"$bundle\" 2>/dev/null' EXIT", writer)
        self.assertIn(f'rm -rf -- "${{RUNNER_TEMP:?}}/{bundle}"', cleanup)
        self.assertIn(f'--output "$RUNNER_TEMP/{slug}.json"', writer)
        self.assertIn("if: ${{ always() }}", cleanup)
        self.assertIn(f"always() && steps.{slug}.outcome == 'success'", summary_upload)
        self.assertIn(f"path: ${{{{ runner.temp }}}}/{slug}.json", summary_upload)
        self.assertIn("retention-days: 7", summary_upload)
        self.assertNotIn(".xcresult", summary_upload)
        self.assertNotIn("--create-status-sidecar", writer)
        for step in (attachment_export, attachment_upload, writer, cleanup, summary_upload):
            self.assertIn("continue-on-error: true", step)


if __name__ == "__main__":
    unittest.main()
