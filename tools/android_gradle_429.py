"""Classify bounded Gradle failures and retry only a pure dependency HTTP 429."""

from __future__ import annotations

import argparse
import json
import os
import re
import sys
from pathlib import Path
from typing import Mapping

try:
    from tools.ci_summary import run_metadata
except ImportError:
    from ci_summary import run_metadata


_MAX_LOG_BYTES = 4 * 1024 * 1024
_ANSI = re.compile(r"\x1b\[[0-?]*[ -/]*[@-~]")
_TIMESTAMP = re.compile(r"^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(?:\.\d+)?Z\s*")
_HTTP_STATUS = re.compile(r"Received status code (\d{3}) from server:")
_TASK_FAILURE = re.compile(r"^> Task (\S+) FAILED$")
_BUILD_FAILURE = re.compile(r"^BUILD FAILED in \d+(?:m \d+)?s$")
_EXECUTION_FAILURE = re.compile(r"^Execution failed for task '([^']+)'\.$")
_GRADLE_RUN_SUGGESTION = re.compile(r"^> Run with \S.*$")
_GRADLE_HELP_SUGGESTION = re.compile(r"^> Get more help at https?://\S+\.?$")
_GRADLE_9_3_1_DEPRECATION_NOTICE = (
    "Deprecated Gradle features were used in this build, making it incompatible with Gradle 10.",
    "You can use '--warning-mode all' to show the individual deprecation warnings "
    "and determine if they come from your own scripts or plugins.",
    "For more on this, please refer to https://docs.gradle.org/9.3.1/userguide/"
    "command_line_interface.html#sec:command_line_warnings in the Gradle documentation.",
)
_FAILURE_INDICATOR = re.compile(r"\b(?:failed|failure|error|exception|assertionerror|assertion)\b", re.IGNORECASE)
# Gradle's welcome banner labels an informational release-note bullet as an error improvement.
_NON_FAILURE_INDICATORS = {"- Error and warning improvements"}
_RATE_LIMIT_CAUSE = re.compile(
    r"^> Could not GET '.+'\. Received status code 429 from server: Too Many Requests$"
)
_ALLOWED_FAILURE_CAUSES = (
    re.compile(r"^> Could not resolve all files for configuration .+\.$"),
    re.compile(r"^> Could not resolve .+\.$"),
    re.compile(r"^> Could not get resource '.+'\.$"),
    _RATE_LIMIT_CAUSE,
    re.compile(r"^> There are \d+ more failures with identical causes\.$"),
)
_UNAVAILABLE_REASONS = frozenset({
    "invalid_encoding", "invalid_limit", "log_read_failure", "log_too_large",
})
_DEPENDENCY_CAUSES = (
    "> Could not resolve all files for configuration ",
    "> Could not resolve ",
    "> Could not get resource ",
)
_TASK_FAMILIES = (
    (
        re.compile(r"^:app:compile(?:Debug|Profile|Release)(?:Kotlin|JavaWithJavac)$"),
        "compile_task",
    ),
    (re.compile(r"^:app:compileFlutterBuild(?:Debug|Profile|Release)$"), "compile_task"),
    (
        re.compile(r"^:app:(?:process|merge|compile)(?:Debug|Profile|Release)(?:Library)?Resources$"),
        "resource_task",
    ),
    (
        re.compile(r"^:app:(?:package|assemble|dexBuilder|mergeExtDex|mergeProjectDex|mergeLibDex)(?:Debug|Profile|Release)$"),
        "packaging_task",
    ),
)


def classify_dependency_resolution_429(log: str) -> tuple[bool, str]:
    """Return a retry decision and fixed, non-sensitive reason code."""
    text = _ANSI.sub("", log)
    lines = [_TIMESTAMP.sub("", line).strip() for line in text.splitlines()]

    sections = [index for index, line in enumerate(lines) if line == "* What went wrong:"]
    build_failures = [
        index for index, line in enumerate(lines) if _BUILD_FAILURE.fullmatch(line)
    ]
    if len(sections) != 1 or len(build_failures) != 1:
        return False, "invalid_failure_summary"
    start = sections[0] + 1
    end = build_failures[0]
    if end <= start:
        return False, "invalid_failure_order"
    # Gradle suggestions vary by invocation; skip only a recognized help footer.
    try_headers = [index for index in range(start, end) if lines[index] == "* Try:"]
    if len(try_headers) > 1:
        return False, "invalid_gradle_footer"
    failure_end = end
    if try_headers:
        footer = [line for line in lines[try_headers[0] + 1 : end] if line]
        # Ignore blank separators, but only allow the complete notice at the end.
        notice_start = -len(_GRADLE_9_3_1_DEPRECATION_NOTICE)
        if tuple(footer[notice_start:]) == _GRADLE_9_3_1_DEPRECATION_NOTICE:
            footer = footer[:notice_start]
        if not any(
            _GRADLE_RUN_SUGGESTION.fullmatch(line) for line in footer
        ):
            return False, "invalid_gradle_footer"
        if any(
            not (
                _GRADLE_RUN_SUGGESTION.fullmatch(line)
                or _GRADLE_HELP_SUGGESTION.fullmatch(line)
            )
            for line in footer
        ):
            return False, "invalid_gradle_footer"
        failure_end = try_headers[0]
    failure = [line for line in lines[start:failure_end] if line]
    if len(failure) < 3:
        return False, "incomplete_failure_tree"

    execution = _EXECUTION_FAILURE.fullmatch(failure[0])
    if execution is None or not failure[1].startswith(
        "> Could not resolve all files for configuration "
    ):
        return False, "unexpected_failure_task"

    status_codes = _HTTP_STATUS.findall("\n".join(lines))
    if not status_codes:
        return False, "missing_http_status"
    if any(code != "429" for code in status_codes):
        return False, "http_status_not_429"

    retryable_leaf = False
    for line in failure[1:]:
        if line.startswith(">"):
            if not any(pattern.fullmatch(line) for pattern in _ALLOWED_FAILURE_CAUSES):
                return False, "unclassified_dependency_cause"
            retryable_leaf |= bool(_RATE_LIMIT_CAUSE.fullmatch(line))
        elif line == "Required by:" or line.startswith("project "):
            continue
        else:
            return False, "unclassified_dependency_cause"
    if not retryable_leaf:
        return False, "missing_429_cause"

    task_failures = [
        match.group(1)
        for line in lines
        if (match := _TASK_FAILURE.fullmatch(line)) is not None
    ]
    if task_failures != [execution.group(1)]:
        return False, "task_failure_mismatch"

    # A test-result failure can coexist with a dependency 429 in the same log.
    # Never let the later retry turn that independent failure into a pass.
    for line in lines:
        if (
            _FAILURE_INDICATOR.search(line)
            and line not in _NON_FAILURE_INDICATORS
            and not (
                _TASK_FAILURE.fullmatch(line)
                or _EXECUTION_FAILURE.fullmatch(line)
                or line == "FAILURE: Build failed with an exception."
                or _BUILD_FAILURE.fullmatch(line)
            )
        ):
            return False, "independent_failure_marker"
    return True, "dependency_resolution_http_429"


def _failure_summary(log: str) -> tuple[str, list[str]] | None:
    """Return only the failed task and its bounded Gradle failure section."""
    lines = [_TIMESTAMP.sub("", line).strip() for line in _ANSI.sub("", log).splitlines()]
    sections = [index for index, line in enumerate(lines) if line == "* What went wrong:"]
    build_failures = [index for index, line in enumerate(lines) if _BUILD_FAILURE.fullmatch(line)]
    if len(sections) != 1 or len(build_failures) != 1:
        return None
    start, end = sections[0] + 1, build_failures[0]
    if end <= start:
        return None
    try_headers = [index for index in range(start, end) if lines[index] == "* Try:"]
    if len(try_headers) > 1:
        return None
    if try_headers:
        end = try_headers[0]
    failure = [line for line in lines[start:end] if line]
    if not failure or _EXECUTION_FAILURE.fullmatch(failure[0]) is None:
        return None
    if sum(_EXECUTION_FAILURE.fullmatch(line) is not None for line in failure) != 1:
        return None
    task = _EXECUTION_FAILURE.fullmatch(failure[0]).group(1)
    failed_tasks = [
        match.group(1)
        for line in lines
        if (match := _TASK_FAILURE.fullmatch(line)) is not None
    ]
    if failed_tasks != [task]:
        return None
    return task, failure


def classify_build_failure(log: str) -> tuple[str, str]:
    """Report a bounded failed-task family, not an underlying root cause."""
    summary = _failure_summary(log)
    if summary is None:
        return "unknown", "unclassified"
    task, failure = summary
    if len(failure) > 1 and failure[1].startswith(_DEPENDENCY_CAUSES):
        return "dependency_resolution", "dependency_error_tree"
    for pattern, failure_class in _TASK_FAMILIES:
        if pattern.fullmatch(task):
            return failure_class, "failed_task_family"
    return "unknown", "unclassified"


def _read_bounded_log(path: Path, *, max_bytes: int = _MAX_LOG_BYTES) -> tuple[str | None, str | None]:
    """Read at most one byte beyond the configured cap; never return the path or content on error."""
    if max_bytes <= 0:
        return None, "invalid_limit"
    try:
        with path.open("rb") as stream:
            data = stream.read(max_bytes + 1)
    except OSError:
        return None, "log_read_failure"
    if len(data) > max_bytes:
        return None, "log_too_large"
    try:
        return data.decode("utf-8"), None
    except UnicodeDecodeError:
        return None, "invalid_encoding"


def build_diagnostic_summary(
    env: Mapping[str, str], *, log: str | None, build_attempt: int, max_log_bytes: int = _MAX_LOG_BYTES,
    unavailable_reason: str | None = None,
) -> dict[str, object]:
    """Build a fixed-schema summary; never return task names or log text."""
    if (not isinstance(build_attempt, int) or build_attempt < 1
            or not isinstance(max_log_bytes, int) or max_log_bytes < 1):
        raise ValueError
    if unavailable_reason is not None and unavailable_reason not in _UNAVAILABLE_REASONS:
        raise ValueError
    metadata = run_metadata(env)
    if unavailable_reason is not None:
        return {
            "schema_version": 1,
            **metadata,
            "build_attempt": build_attempt,
            "input_limit_bytes": max_log_bytes,
            "availability": "unavailable",
            "reason": unavailable_reason,
            "failure_class": "unknown",
            "classification_basis": "unavailable",
            "retryable_http_429": False,
        }
    if not isinstance(log, str):
        raise ValueError
    retryable, _ = classify_dependency_resolution_429(log)
    failure_class, basis = classify_build_failure(log)
    return {
        "schema_version": 1,
        **metadata,
        "build_attempt": build_attempt,
        "input_limit_bytes": max_log_bytes,
        "availability": "available",
        "reason": None if failure_class != "unknown" else "unclassified_failure",
        "failure_class": failure_class,
        "classification_basis": basis,
        "retryable_http_429": retryable,
    }


def is_dependency_resolution_429(log: str) -> bool:
    """Return true only for a single, fully classified Gradle HTTP-429 failure."""
    return classify_dependency_resolution_429(log)[0]


def main(argv: list[str]) -> int:
    parser = argparse.ArgumentParser(description=__doc__, allow_abbrev=False)
    parser.add_argument("log", type=Path)
    parser.add_argument("--summary-output", type=Path)
    parser.add_argument("--build-attempt", type=int)
    parser.add_argument(
        "--max-log-bytes", type=int, default=_MAX_LOG_BYTES,
        help=f"Maximum UTF-8 bytes to inspect (default: {_MAX_LOG_BYTES})",
    )
    args = parser.parse_args(argv[1:])
    if (args.summary_output is None) != (args.build_attempt is None):
        parser.error("--summary-output and --build-attempt must be supplied together")
    if args.build_attempt is not None and args.build_attempt < 1:
        parser.error("--build-attempt must be positive")
    if args.max_log_bytes < 1:
        parser.error("--max-log-bytes must be positive")

    log, unavailable_reason = _read_bounded_log(args.log, max_bytes=args.max_log_bytes)
    if unavailable_reason is not None:
        retryable, reason = False, unavailable_reason
    else:
        retryable, reason = classify_dependency_resolution_429(log)

    if args.summary_output is not None:
        temporary = args.summary_output.with_name(args.summary_output.name + ".tmp")
        try:
            summary = build_diagnostic_summary(
                os.environ,
                log=log,
                build_attempt=args.build_attempt,
                max_log_bytes=args.max_log_bytes,
                unavailable_reason=unavailable_reason,
            )
            encoded = json.dumps(summary, sort_keys=True, separators=(",", ":")) + "\n"
            args.summary_output.unlink(missing_ok=True)
            temporary.write_bytes(encoded.encode("utf-8"))
            temporary.replace(args.summary_output)
        except (OSError, ValueError):
            for path in (args.summary_output, temporary):
                try:
                    path.unlink(missing_ok=True)
                except OSError:
                    pass
            print("android_gradle_429: summary_write_failure", file=sys.stderr)
            return 2

    if unavailable_reason is not None:
        print(f"android_gradle_429: {reason}", file=sys.stderr)
        return 2
    print(f"android_gradle_429: {reason}")
    return 0 if retryable else 1


if __name__ == "__main__":
    raise SystemExit(main(sys.argv))
