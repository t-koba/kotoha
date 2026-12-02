"""Classify the one safe Gradle retry: dependency resolution failed only on HTTP 429."""

from __future__ import annotations

import re
import sys
from pathlib import Path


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


def is_dependency_resolution_429(log: str) -> bool:
    """Return true only for a single, fully classified Gradle HTTP-429 failure."""
    return classify_dependency_resolution_429(log)[0]


def main(argv: list[str]) -> int:
    if len(argv) != 2:
        print(f"usage: {Path(argv[0]).name} GRADLE_LOG", file=sys.stderr)
        return 2
    try:
        log = Path(argv[1]).read_text(encoding="utf-8", errors="replace")
    except OSError:
        print("android_gradle_429: log_read_failure", file=sys.stderr)
        return 2
    retryable, reason = classify_dependency_resolution_429(log)
    print(f"android_gradle_429: {reason}")
    return 0 if retryable else 1


if __name__ == "__main__":
    raise SystemExit(main(sys.argv))
