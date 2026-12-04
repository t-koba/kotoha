"""Write fixed Apple test and Keychain operation outcomes."""
from __future__ import annotations

import argparse
import json
import os
import selectors
import signal
import subprocess
import time
from collections.abc import Mapping
from contextlib import suppress
from pathlib import Path

from tools.ci_summary import run_metadata

_KEYCHAIN_ROUND_TRIP = "keychain-create-only-round-trip"
_KEYCHAIN_OPERATION_ID_CANARY = "keychain-operation-create-item-id-canary"
_CANARY_OPERATION = "create-item"
_KEYCHAIN_CASES = {
    "DraftKeychainTests/testCreateItemOperationIdCanary()": _KEYCHAIN_OPERATION_ID_CANARY,
    "DraftKeychainTests/testCreateOnlyItemRoundTrip()": _KEYCHAIN_ROUND_TRIP,
    "DraftKeychainTests/testUnexpectedKeychainResultsUseFixedErrors()": "keychain-unexpected-results",
}
# Keep in sync with RoundTripOperation in apple/DraftKeychainTests.swift.
_KEYCHAIN_MARKER_PREFIX = "[kotoha-keychain-op:"
_KEYCHAIN_MARKERS = {f"{_KEYCHAIN_MARKER_PREFIX}{operation}]": operation for operation in (
    "create-item", "delete-test-item", "read-after-duplicate-create", "read-after-invalid-configuration",
    "read-created-item", "read-initial-absence", "reject-duplicate-create", "reject-invalid-configuration",
)}
_CASE_RUN_NODES = frozenset({"Device", "Test Plan Configuration", "Repetition", "Test Case Run"})
_ASSERTION_FAILURES = frozenset({
    "failed", "XCTFail failed", "XCTAssertEqual failed", "XCTAssertNil failed", "XCTAssertTrue failed",
})
SUITES = {
    "ios-native": {
        "RunnerTests/testPrivacyCoverIsIdempotentAndLeavesContentAttached()": "privacy-cover",
        "RunnerTests/testOptInNativeReadMemoryProfile()": "native-read-memory-profile",
        "RunnerTests/testTextImportReaderScopeAndReadFailures()": "import-scope-and-read-failures",
        "RunnerTests/testTextImportReaderEnforcesSizeBeforeAndDuringRead()": "import-size-enforcement",
        "RunnerTests/testTextImportOpenRejectsMissingOrInvalidLimit()": "import-invalid-limit",
        "RunnerTests/testTextImportImplicitRegistrationScenePickerAndDelegates()": "import-scene-picker",
        "RunnerTests/testTextImportPresentationFailureClearsPendingAndDelegates()": "import-presentation-failure",
        **_KEYCHAIN_CASES,
    },
    "macos-keychain": _KEYCHAIN_CASES,
}
OUTCOMES = {
    "Passed": "passed",
    "Failed": "failed",
    "Skipped": "skipped",
    "Expected Failure": "expected_failure",
}
NODE_TYPES = _CASE_RUN_NODES | frozenset({
    "Test Plan", "Unit test bundle", "UI test bundle", "Test Suite", "Test Case",
    "Arguments",
    "Failure Message", "Source Code Reference", "Attachment", "Expression", "Test Value",
    "Runtime Warning",  # Added in Xcode 26.
})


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


def _keychain_failure(name: str) -> str | None:
    # XCTest may wrap the custom message in an assertion failure description.
    if name.startswith(_KEYCHAIN_MARKER_PREFIX):
        return _KEYCHAIN_MARKERS.get(name)
    assertion, separator, message = name.partition(" - ")
    if (separator and assertion.partition(": ")[0] in _ASSERTION_FAILURES
            and _KEYCHAIN_MARKER_PREFIX not in assertion):
        return _KEYCHAIN_MARKERS.get(message)
    return None


def _cases(
    raw: bytearray, allowlist: Mapping[str, str],
) -> tuple[list[dict[str, object]], bool, str]:
    root = json.loads(raw.decode("utf-8"), object_pairs_hook=_unique_object, parse_constant=_reject_constant)
    if not isinstance(root, dict):
        raise ValueError
    # Configuration and device data are not needed beyond the root's array shape.
    for key in ("testNodes", "testPlanConfigurations", "devices"):
        if not isinstance(root.get(key), list) or not all(isinstance(item, dict) for item in root[key]):
            raise ValueError
    if len(root["testPlanConfigurations"]) != 1 or len(root["devices"]) != 1:
        raise ValueError

    pending = [(node, None) for node in root["testNodes"]]
    cases: dict[str, dict[str, object]] = {}
    failed_operations: set[str] = set()
    canary_operations: set[str | None] = set()
    while pending:
        node, context = pending.pop()
        if not isinstance(node, dict):
            raise ValueError
        kind, name = node.get("nodeType"), node.get("name")
        if not isinstance(kind, str) or kind not in NODE_TYPES or not isinstance(name, str):
            raise ValueError
        identifier = node.get("nodeIdentifier", "")
        result = node.get("result", "")
        children = node.get("children", [])
        if (not isinstance(identifier, str) or not isinstance(children, list)
                or ("result" in node and (not isinstance(result, str) or result not in OUTCOMES))):
            raise ValueError
        if kind == "Test Case":
            slug = allowlist.get(identifier)
            # The output has one row per test, not per configuration or repetition.
            if slug is None or slug in cases or not result:
                raise ValueError
            cases[slug] = {"id": slug, "outcome": OUTCOMES[result]}
            if slug == _KEYCHAIN_ROUND_TRIP and result == "Failed":
                context = _KEYCHAIN_ROUND_TRIP
            elif slug == _KEYCHAIN_OPERATION_ID_CANARY:
                context = _KEYCHAIN_OPERATION_ID_CANARY
            else:
                context = None
        elif kind not in _CASE_RUN_NODES:
            if kind == "Failure Message" and context == _KEYCHAIN_ROUND_TRIP:
                if (operation := _keychain_failure(name)) is not None:
                    failed_operations.add(operation)
            elif kind == "Failure Message" and context == _KEYCHAIN_OPERATION_ID_CANARY:
                canary_operations.add(_keychain_failure(name))
            context = None
        pending.extend((child, context) for child in children)
    if not cases:
        raise ValueError
    if (round_trip := cases.get(_KEYCHAIN_ROUND_TRIP)) is not None:
        outcome = round_trip["outcome"]
        default = outcome if outcome in ("passed", "skipped") else "unknown"
        round_trip["operations"] = [
            {"id": operation, "outcome": "failed" if operation in failed_operations else default}
            for operation in sorted(_KEYCHAIN_MARKERS.values())
        ]
    # The in-process matcher does not prove xcresulttool emitted the marker.
    # Require a matching Failure Message with no unrecognized or conflicting messages.
    canary = cases.get(_KEYCHAIN_OPERATION_ID_CANARY)
    if canary is None:
        marker_canary = "unknown"
    elif canary["outcome"] == "skipped":
        marker_canary = "skipped"
    elif canary["outcome"] == "failed":
        marker_canary = "unexpected"
    elif canary["outcome"] == "expected_failure" and canary_operations == {_CANARY_OPERATION}:
        marker_canary = "observed"
    else:
        marker_canary = "unobserved"
    complete = set(cases) == set(allowlist.values())
    return [cases[slug] for slug in sorted(cases)], complete, marker_canary


def build_summary(
    env: Mapping[str, str], suite: str, bundle: Path, *, timeout_seconds: float, max_output_bytes: int,
) -> dict[str, object]:
    metadata = run_metadata(env)
    allowlist = SUITES.get(suite)
    if allowlist is None or timeout_seconds <= 0 or max_output_bytes <= 0:
        raise ValueError
    cases = []
    availability = "unavailable"
    reason = None
    marker_canary = "unknown"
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
            cases, complete, marker_canary = _cases(raw, allowlist)
            availability = "available" if complete else "incomplete"
            if not complete:
                reason = "incomplete_case_set"
        except (ValueError, RecursionError):
            reason = "unsupported_result"
    return {
        "schema_version": 4,
        **metadata,
        "suite": suite,
        "marker_canary": marker_canary,
        "availability": availability,
        "reason": reason,
        "cases": cases,
    }


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--suite", choices=SUITES, required=True)
    parser.add_argument("--bundle", type=Path, required=True)
    parser.add_argument("--output", type=Path, required=True)
    parser.add_argument("--timeout-seconds", type=int, required=True, help="Positive tool deadline in seconds")
    parser.add_argument("--max-output-bytes", type=int, required=True, help="Positive bound on raw stdout bytes")
    args = parser.parse_args()
    try:
        summary = build_summary(
            os.environ, args.suite, args.bundle,
            timeout_seconds=args.timeout_seconds, max_output_bytes=args.max_output_bytes,
        )
        encoded = json.dumps(summary, sort_keys=True, separators=(",", ":")) + "\n"
        args.output.write_bytes(encoded.encode("utf-8"))
    except (OSError, ValueError):
        parser.exit(2, "Unable to write sanitized XCTest summary\n")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
