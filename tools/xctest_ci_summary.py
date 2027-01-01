"""Write fixed Apple test and Keychain operation outcomes."""
from __future__ import annotations

import argparse
import json
import os
import selectors
import signal
import stat
import subprocess
import time
from collections.abc import Mapping
from contextlib import suppress
from pathlib import Path

from tools.ci_summary import run_metadata

# Keep the Keychain case IDs in sync with apple/DraftKeychainTests.swift.
# Keep the XCUI case IDs in sync with ios/RunnerUITests/LanguageFieldAccessibilityTests.swift.
_CREATE_CASE_ID = "keychain-operation-create-item"
_KEYCHAIN_CASES = {
    "DraftKeychainTests/testCreateOnlyItemRoundTrip()": "keychain-create-only-round-trip",
    "DraftKeychainTests/testUnexpectedKeychainResultsUseFixedErrors()": "keychain-unexpected-results",
    "DraftKeychainTests/testReadInitialAbsence()": "keychain-operation-read-initial-absence",
    "DraftKeychainTests/testRejectInvalidConfiguration()": "keychain-operation-reject-invalid-configuration",
    "DraftKeychainTests/testReadAfterInvalidConfiguration()": "keychain-operation-read-after-invalid-configuration",
    "DraftKeychainTests/testCreateItem()": _CREATE_CASE_ID,
    "DraftKeychainTests/testReadCreatedItem()": "keychain-operation-read-created-item",
    "DraftKeychainTests/testRejectDuplicateCreate()": "keychain-operation-reject-duplicate-create",
    "DraftKeychainTests/testReadAfterDuplicateCreate()": "keychain-operation-read-after-duplicate-create",
    "DraftKeychainTests/testDeleteTestItem()": "keychain-operation-delete-test-item",
}
_XCUI_CASES = {
    "LanguageFieldAccessibilityTests/testEnglishSourceLanguageField()": "english-source-language-field",
    "LanguageFieldAccessibilityTests/testEnglishTargetLanguageField()": "english-target-language-field",
    "LanguageFieldAccessibilityTests/testJapaneseSourceLanguageField()": "japanese-source-language-field",
    "LanguageFieldAccessibilityTests/testJapaneseTargetLanguageField()": "japanese-target-language-field",
    "LanguageFieldAccessibilityTests/testImportChannelPresentsSystemPickerAndCancellationKeepsDraft()": "import-channel-system-picker-cancellation-keeps-draft",
}
_IOS_NATIVE_RUNNER_CASES = {
    "RunnerTests/testPrivacyCoverIsIdempotentAndLeavesContentAttached()": "privacy-cover",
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
SUITES = {
    "ios-xcui": _XCUI_CASES,
    "ios-native": {**_IOS_NATIVE_RUNNER_CASES, **_KEYCHAIN_CASES},
    "macos-keychain": _KEYCHAIN_CASES,
}
OUTCOMES = {
    "Passed": "passed",
    "Failed": "failed",
    "Skipped": "skipped",
    "Expected Failure": "expected_failure",
}
NODE_TYPES = frozenset({
    "Device", "Test Plan Configuration", "Repetition", "Test Case Run",
    "Test Plan", "Unit test bundle", "UI test bundle", "Test Suite", "Test Case",
    "Arguments",
    "Failure Message", "Source Code Reference", "Attachment", "Expression", "Test Value",
    "Runtime Warning",  # Added in Xcode 26.
})

_CREATE_STATUS_CATEGORIES = frozenset({
    "success", "duplicate", "item_not_found", "interaction_not_allowed",
    "missing_entitlement", "invalid_parameter", "other_failure",
})
_MAX_SIDECAR_BYTES = 256


class _Unavailable(Exception):
    """An internal, fixed reason code, never a tool message."""


def _read_test_results(bundle: Path, *, timeout_seconds: float, max_output_bytes: int) -> bytearray:
    if not bundle.is_dir():
        raise _Unavailable("missing_bundle")

    deadline = time.monotonic() + timeout_seconds
    argv = ["xcrun", "xcresulttool", "get", "test-results", "tests", "--path", str(bundle)]
    output = bytearray()
    with subprocess.Popen(
        argv, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL,
        start_new_session=True,
    ) as process:
        try:
            with selectors.DefaultSelector() as selector:
                selector.register(process.stdout, selectors.EVENT_READ)
                while True:
                    remaining = deadline - time.monotonic()
                    if remaining <= 0 or not selector.select(remaining):
                        raise _Unavailable("tool_timeout")
                    read_size = min(65536, max_output_bytes + 1 - len(output))
                    chunk = os.read(process.stdout.fileno(), read_size)
                    if not chunk:
                        break
                    if len(output) + len(chunk) > max_output_bytes:
                        raise _Unavailable("output_too_large")
                    output.extend(chunk)
            remaining = deadline - time.monotonic()
            if remaining <= 0:
                raise _Unavailable("tool_timeout")
            status = process.wait(timeout=remaining)
        except BaseException:
            # A wrapper may have spawned the tool; terminate the whole capture group.
            with suppress(ProcessLookupError):
                os.killpg(process.pid, signal.SIGKILL)
            raise
        if status != 0:
            raise _Unavailable("tool_failure")
    return output


def _reject_constant(_value: str) -> None:
    raise ValueError


def _unique_object(pairs: list[tuple[str, object]]) -> dict[str, object]:
    result = dict(pairs)
    if len(result) != len(pairs):
        raise ValueError
    return result


def _create_status_category(path: Path | None) -> str:
    if path is None:
        return "unavailable"
    try:
        # Only read a real file, with no symlink following or FIFO blocking.
        flags = os.O_NOFOLLOW | os.O_NONBLOCK
        with open(path, "rb", buffering=0, opener=lambda name, mode: os.open(name, mode | flags)) as source:
            if not stat.S_ISREG(os.fstat(source.fileno()).st_mode):
                return "unavailable"
            raw = source.read(_MAX_SIDECAR_BYTES + 1)
            if len(raw) > _MAX_SIDECAR_BYTES or source.read(1):
                return "unavailable"
        record = json.loads(raw.decode("utf-8"), object_pairs_hook=_unique_object, parse_constant=_reject_constant)
        if (isinstance(record, dict) and record.keys() == {"schema_version", "case_id", "category"}
                and type(record["schema_version"]) is int and record["schema_version"] == 1
                and record["case_id"] == _CREATE_CASE_ID):
            category = record["category"]
            if isinstance(category, str) and category in _CREATE_STATUS_CATEGORIES:
                return category
    except (OSError, ValueError, RecursionError):
        pass
    return "unavailable"


def _cases(raw: bytearray, allowlist: Mapping[str, str]) -> tuple[list[dict[str, str]], bool]:
    root = json.loads(raw.decode("utf-8"), object_pairs_hook=_unique_object, parse_constant=_reject_constant)
    if not isinstance(root, dict):
        raise ValueError
    # Configuration and device data are not needed beyond the root's array shape.
    for key in ("testNodes", "testPlanConfigurations", "devices"):
        if not isinstance(root.get(key), list) or not all(isinstance(item, dict) for item in root[key]):
            raise ValueError
    if len(root["testPlanConfigurations"]) != 1 or len(root["devices"]) != 1:
        raise ValueError

    pending = list(root["testNodes"])
    cases: dict[str, str] = {}
    while pending:
        node = pending.pop()
        if not isinstance(node, dict):
            raise ValueError
        kind, children = node.get("nodeType"), node.get("children", [])
        if not isinstance(kind, str) or kind not in NODE_TYPES or not isinstance(children, list):
            raise ValueError
        # Only test cases supply outcomes. Never interpret diagnostic fields.
        if kind == "Test Case":
            identifier, result = node.get("nodeIdentifier"), node.get("result")
            slug = allowlist.get(identifier) if isinstance(identifier, str) else None
            if slug is None or slug in cases or not isinstance(result, str) or result not in OUTCOMES:
                raise ValueError
            cases[slug] = OUTCOMES[result]
        pending.extend(children)
    if not cases:
        raise ValueError
    complete = set(cases) == set(allowlist.values())
    return [{"id": slug, "outcome": cases[slug]} for slug in sorted(cases)], complete


def build_summary(
    env: Mapping[str, str], suite: str, bundle: Path, *, timeout_seconds: float, max_output_bytes: int,
    create_status_sidecar: Path | None = None,
) -> dict[str, object]:
    metadata = run_metadata(env)
    allowlist = SUITES.get(suite)
    if allowlist is None or timeout_seconds <= 0 or max_output_bytes <= 0:
        raise ValueError
    cases = []
    availability = "unavailable"
    reason = None
    try:
        raw = _read_test_results(bundle, timeout_seconds=timeout_seconds, max_output_bytes=max_output_bytes)
    except _Unavailable as error:
        reason = error.args[0]
    except subprocess.TimeoutExpired:
        reason = "tool_timeout"
    except OSError:
        reason = "tool_failure"
    else:
        try:
            cases, complete = _cases(raw, allowlist)
            availability = "available" if complete else "incomplete"
            if not complete:
                reason = "incomplete_case_set"
        except (ValueError, RecursionError):
            reason = "unsupported_result"
    result = {
        "schema_version": 5,
        **metadata,
        "suite": suite,
        "availability": availability,
        "reason": reason,
        "cases": cases,
    }
    if suite == "macos-keychain":
        result.update(schema_version=6, create_item_status_category=_create_status_category(create_status_sidecar))
    return result


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--suite", choices=SUITES, required=True)
    parser.add_argument("--bundle", type=Path, required=True)
    parser.add_argument("--output", type=Path, required=True)
    parser.add_argument("--timeout-seconds", type=int, required=True, help="Positive tool deadline in seconds")
    parser.add_argument("--max-output-bytes", type=int, required=True, help="Positive bound on raw stdout bytes")
    parser.add_argument("--create-status-sidecar", type=Path, help="Optional macOS Keychain test status input")
    args = parser.parse_args()
    try:
        summary = build_summary(
            os.environ, args.suite, args.bundle,
            timeout_seconds=args.timeout_seconds, max_output_bytes=args.max_output_bytes,
            create_status_sidecar=args.create_status_sidecar,
        )
        encoded = json.dumps(summary, sort_keys=True, separators=(",", ":")) + "\n"
        args.output.write_bytes(encoded.encode("utf-8"))
    except (OSError, ValueError):
        parser.exit(2, "Unable to write sanitized XCTest summary\n")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
