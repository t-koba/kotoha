"""Capture bounded Gradle output and retry only pure dependency HTTP 429s.

Only dependency-resolution failures whose HTTP statuses are all 429 are
retryable. Summaries use fixed fields and schema versions, and the wrapped
command's exit status is always preserved.
"""

from __future__ import annotations

import argparse
import json
import os
import re
import subprocess
import sys
import time
from pathlib import Path
from typing import Mapping

try:
    from tools.ci_summary import run_metadata
except ImportError:
    from ci_summary import run_metadata


_SUMMARY_SCHEMA_VERSION = 9
_INSTRUMENTATION_SCHEMA_VERSION = 3
_MAX_LOG_BYTES = 4 * 1024 * 1024

_ANSI = re.compile(r"\x1b\[[0-?]*[ -/]*[@-~]")
_TIMESTAMP = re.compile(r"^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(?:\.\d+)?Z")
_HTTP_STATUS = re.compile(r"Received status code (\d{3}) from server:")
_TASK_FAILURE = re.compile(r"^> Task (\S+) FAILED$")
_BUILD_FAILURE = re.compile(r"^BUILD FAILED in \d+(?:m \d+)?s$")
_EXECUTION_FAILURE = re.compile(r"^Execution failed for task '([^']+)'\.$")
_NUMBERED_FAILURE = re.compile(r"^\d+:\s*\S")
_JAVAC_ERROR = re.compile(r"\.java:\d+: error:")

_DEPENDENCY_CAUSE_PATTERNS = (
    re.compile(r"Could not resolve .+"),
    re.compile(r"Could not get resource '[^']+'\.?"),
    re.compile(
        r"Could not (?:GET|HEAD) '[^']+'\.?"
        r"(?: Received status code \d{3} from server: .*)?"
    ),
    re.compile(r"Received status code \d{3} from server: .*"),
)


def _is_recognized_dependency_cause(cause: str) -> bool:
    """Match one explicit dependency-resolution cause production."""
    return any(pattern.fullmatch(cause) is not None for pattern in _DEPENDENCY_CAUSE_PATTERNS)

_UNAVAILABLE = frozenset({
    "invalid_encoding", "invalid_limit", "log_read_failure", "log_too_large",
    "command_start_failure", "capture_failure", "wrapper_terminated",
})
_SUITES = frozenset({
    "android-existing", "android-draft-restore",
    "android-protected-key", "android-draft-cipher",
})
_BANNER = "FAILURE: Build failed with an exception."


def _normalized_lines(log: str) -> list[str]:
    unstyled = _ANSI.sub("", log)
    return [_TIMESTAMP.sub("", line).strip() for line in unstyled.splitlines()]


def _read_bounded_log(
    path: Path, *, max_bytes: int = _MAX_LOG_BYTES
) -> tuple[str | None, str | None]:
    if max_bytes <= 0:
        return None, "invalid_limit"
    try:
        with path.open("rb") as handle:
            data = handle.read(max_bytes + 1)
    except OSError:
        return None, "log_read_failure"
    if len(data) > max_bytes:
        return None, "log_too_large"
    try:
        return data.decode("utf-8"), None
    except UnicodeDecodeError:
        return None, "invalid_encoding"


def _normalize_exit_status(status: int) -> int:
    if status < 0:
        return min(255, 128 - status)
    return status


def capture_command(command: list[str], *, max_bytes: int) -> tuple[int, bytes, str | None]:
    """Run a command with merged output truncated to a fixed byte bound."""
    if max_bytes < 1 or not command:
        return 2, b"", "invalid_limit"
    try:
        process = subprocess.Popen(
            command, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, bufsize=0
        )
    except OSError:
        return 127, b"", "command_start_failure"
    buffer = bytearray()
    overflow = False
    try:
        assert process.stdout is not None
        while True:
            chunk = process.stdout.read(64 * 1024)
            if not chunk:
                break
            remaining = max_bytes - len(buffer)
            if remaining > 0:
                buffer.extend(chunk[:remaining])
            overflow |= len(chunk) > remaining
    except OSError:
        exit_code = process.poll()
        if exit_code is None:
            try:
                process.kill()
            except OSError:
                pass
            exit_code = process.wait()
        if exit_code is None or exit_code == 0:
            exit_code = 2
        return _normalize_exit_status(exit_code), b"", "capture_failure"
    finally:
        if process.stdout is not None:
            try:
                process.stdout.close()
            except OSError:
                pass
    reason = "log_too_large" if overflow else None
    return _normalize_exit_status(process.wait()), bytes(buffer), reason


def _write_summary(path: Path, summary: Mapping[str, object]) -> None:
    tmp_path = path.with_name(path.name + ".tmp")
    try:
        payload = json.dumps(summary, sort_keys=True, separators=(",", ":")) + "\n"
        tmp_path.write_bytes(payload.encode())
        tmp_path.replace(path)
    except OSError:
        for candidate in (path, tmp_path):
            try:
                candidate.unlink(missing_ok=True)
            except OSError:
                pass
        raise


def classify_dependency_resolution_429(log: str) -> tuple[bool, str]:
    """Check a log for a pure dependency-resolution HTTP 429 failure."""
    raw_lines = []
    for line in _ANSI.sub("", log).splitlines():
        line = _TIMESTAMP.sub("", line)
        if line.startswith(" "):
            line = line[1:]
        if line.strip():
            raw_lines.append(line.rstrip())
    lines = [line.strip() for line in raw_lines]
    codes = _HTTP_STATUS.findall("\n".join(lines))
    if not codes:
        return False, "missing_http_status"
    if any(code != "429" for code in codes):
        return False, "http_status_not_429"
    build_failure = next(
        (
            index
            for index, line in enumerate(lines)
            if _BUILD_FAILURE.fullmatch(line) is not None
        ),
        None,
    )
    if build_failure is None:
        return False, "missing_build_failure"
    if any(line.startswith("e:") for line in lines):
        return False, "independent_failure_marker"
    if any(_JAVAC_ERROR.search(line) for line in lines):
        return False, "independent_failure_marker"
    if any(
        "Compilation error" in line or "There were failing tests" in line
        for line in lines
    ):
        return False, "independent_failure_marker"

    failed_tasks = [
        (index, match.group(1))
        for index, line in enumerate(lines)
        if (match := _TASK_FAILURE.fullmatch(line)) is not None
    ]
    executed_tasks = [
        (index, match.group(1))
        for index, line in enumerate(lines)
        if (match := _EXECUTION_FAILURE.fullmatch(line)) is not None
    ]
    if (
        len(failed_tasks) != 1
        or len(executed_tasks) != 1
        or failed_tasks[0][1] != executed_tasks[0][1]
        or failed_tasks[0][0] >= build_failure
    ):
        return False, "independent_failure_marker"

    headers = [
        index
        for index, line in enumerate(lines[:build_failure])
        if line == "* What went wrong:"
    ]
    if len(headers) != 1:
        return False, "independent_failure_marker"
    header = headers[0]
    end = next(
        (
            index
            for index in range(header + 1, build_failure)
            if lines[index].startswith("* ")
        ),
        build_failure,
    )
    if executed_tasks[0][0] != header + 1 or header + 1 >= end:
        return False, "independent_failure_marker"

    report = lines[header + 1:end]
    raw_report = raw_lines[header + 1:end]
    if any(_NUMBERED_FAILURE.match(line) for line in lines[:build_failure]):
        return False, "independent_failure_marker"
    if not any("Could not resolve" in line for line in report):
        return False, "missing_dependency_resolution"
    if any(
        "Could not resolve" in line
        for index, line in enumerate(lines[:build_failure])
        if not header + 1 <= index < end
    ):
        return False, "independent_failure_marker"
    report_codes = _HTTP_STATUS.findall("\n".join(report))
    if not report_codes or len(report_codes) != len(codes):
        return False, "independent_failure_marker"
    for raw, line in zip(raw_report[1:], report[1:]):
        if not raw.startswith((" ", "\t", ">")):
            return False, "independent_failure_marker"
        if line.startswith(">"):
            if not line.startswith("> "):
                return False, "independent_failure_marker"
            if not _is_recognized_dependency_cause(line[2:]):
                return False, "independent_failure_marker"
        elif "Could not " in line or "Received status code " in line:
            if not _is_recognized_dependency_cause(line):
                return False, "independent_failure_marker"
    return True, "dependency_resolution_http_429"


def is_dependency_resolution_429(log: str) -> bool:
    """Return true only for a pure dependency-resolution HTTP 429 failure."""
    return classify_dependency_resolution_429(log)[0]


def _is_compile(lines: list[str]) -> bool:
    for line in lines:
        match = _TASK_FAILURE.fullmatch(line)
        if match is not None and "compile" in match.group(1).lower():
            return True
    if any(line.startswith("e:") for line in lines):
        return True
    return any(_JAVAC_ERROR.search(line) for line in lines)


def classify_build_failure(log: str) -> tuple[str, str]:
    """Map a log to a fixed build-failure class and basis reason."""
    if classify_dependency_resolution_429(log)[0]:
        return "dependency_resolution", "dependency_resolution_http_429"
    lines = _normalized_lines(log)
    if _is_compile(lines):
        return "compile", "compile_marker"
    if any(_BUILD_FAILURE.fullmatch(line) or line == _BANNER for line in lines):
        return "gradle_invocation", "build_failure_marker"
    return "unknown", "no_failure_marker"


def _instrumentation_category(failure_class: str) -> str:
    return {
        "dependency_resolution": "dependency_resolution_http_429",
        "compile": "compile_failed",
        "gradle_invocation": "gradle_invocation_failed",
    }.get(failure_class, "unknown")


def build_diagnostic_summary(
    env: Mapping[str, str], *, log: str | None, build_attempt: int,
    max_log_bytes: int = _MAX_LOG_BYTES, unavailable_reason: str | None = None,
    normalized_exit_status: int | None = None,
) -> dict[str, object]:
    """Build a fixed-schema build summary; never return log text."""
    if not isinstance(build_attempt, int) or build_attempt < 1:
        raise ValueError
    if not isinstance(max_log_bytes, int) or max_log_bytes < 1:
        raise ValueError
    if unavailable_reason is not None and unavailable_reason not in _UNAVAILABLE:
        raise ValueError
    if type(normalized_exit_status) is not int or not 0 <= normalized_exit_status <= 255:
        normalized_exit_status = None
    common = {
        "schema_version": _SUMMARY_SCHEMA_VERSION,
        **run_metadata(env),
        "build_attempt": build_attempt,
        "input_limit_bytes": max_log_bytes,
        "normalized_exit_status": normalized_exit_status,
    }
    if unavailable_reason is not None:
        return {
            **common, "availability": "unavailable", "reason": unavailable_reason,
            "failure_class": "unknown", "retryable_http_429": False,
        }
    if not isinstance(log, str):
        raise ValueError
    is_retryable, reason = classify_dependency_resolution_429(log)
    failure_class, _basis = classify_build_failure(log)
    return {
        **common, "availability": "available",
        "reason": None if is_retryable else reason, "failure_class": failure_class,
        "retryable_http_429": is_retryable,
    }


def build_instrumentation_failure_summary(
    env: Mapping[str, str], *, suite: str, log: str | None = None,
    unavailable_reason: str | None = None,
) -> dict[str, object]:
    """Build a fixed-field instrumentation failure summary."""
    if suite not in _SUITES:
        raise ValueError
    if unavailable_reason is not None and unavailable_reason not in _UNAVAILABLE:
        raise ValueError
    common = {
        "schema_version": _INSTRUMENTATION_SCHEMA_VERSION,
        **run_metadata(env), "suite": suite,
    }
    if unavailable_reason is not None or not isinstance(log, str):
        return {**common, "category": "unknown"}
    failure_class, _basis = classify_build_failure(log)
    return {**common, "category": _instrumentation_category(failure_class)}


def run_build_command(
    env: Mapping[str, str], command: list[str], *, summary_output: Path | None = None,
    build_attempt: int, max_log_bytes: int = _MAX_LOG_BYTES,
) -> int:
    """Run a build silently, writing a sanitized failure summary if requested."""
    status, captured, reason = capture_command(command, max_bytes=max_log_bytes)
    if status == 0:
        return status
    normalized = status if reason in (None, "log_too_large") else None
    log: str | None = None
    if reason is None:
        try:
            log = captured.decode("utf-8")
        except UnicodeDecodeError:
            reason = "invalid_encoding"
    if summary_output is None:
        return status
    summary = build_diagnostic_summary(
        env, log=log, build_attempt=build_attempt, max_log_bytes=max_log_bytes,
        unavailable_reason=reason, normalized_exit_status=normalized,
    )
    try:
        _write_summary(summary_output, summary)
    except (OSError, ValueError):
        print("android_gradle_429: summary_write_failure", file=sys.stderr)
    return status


def run_instrumentation_with_429_retries(
    command: list[str], *, max_attempts: int, retry_backoff_seconds: int,
    max_log_bytes: int, env: Mapping[str, str] | None = None,
    suite: str | None = None, summary_output: Path | None = None,
) -> int:
    """Run instrumentation, retrying only a pure dependency HTTP 429 failure."""
    bad_config = (
        not command or max_attempts < 1 or retry_backoff_seconds < 0 or max_log_bytes < 1
    )
    if bad_config:
        print("android_gradle_429: invalid instrumentation configuration", file=sys.stderr)
        return 2
    if summary_output is not None and (env is None or suite not in _SUITES):
        print("android_gradle_429: invalid instrumentation configuration", file=sys.stderr)
        return 2

    def write_summary_entry(log_text: str | None, unavailable: str | None) -> None:
        if summary_output is None:
            return
        assert env is not None and suite is not None
        summary = build_instrumentation_failure_summary(
            env, suite=suite, log=log_text, unavailable_reason=unavailable,
        )
        try:
            _write_summary(summary_output, summary)
        except (OSError, ValueError):
            print("android_gradle_429: summary_write_failure", file=sys.stderr)

    for attempt in range(1, max_attempts + 1):
        status, captured, reason = capture_command(command, max_bytes=max_log_bytes)
        if status == 0:
            return 0
        if reason is not None:
            print(
                "android_gradle_429: instrumentation capture unavailable; not retrying",
                file=sys.stderr,
            )
            write_summary_entry(None, reason)
            return status
        try:
            log = captured.decode("utf-8")
        except UnicodeDecodeError:
            print(
                "android_gradle_429: instrumentation output encoding unavailable; not retrying",
                file=sys.stderr,
            )
            write_summary_entry(None, "invalid_encoding")
            return status
        failure_class, _basis = classify_build_failure(log)
        if failure_class != "dependency_resolution":
            category = _instrumentation_category(failure_class)
            print(
                f"android_gradle_429: instrumentation failure category={category}; not retrying",
                file=sys.stderr,
            )
            write_summary_entry(log, None)
            return status
        if attempt == max_attempts:
            print(
                "android_gradle_429: pure dependency-resolution HTTP 429 retry limit reached",
                file=sys.stderr,
            )
            write_summary_entry(log, None)
            return status
        print(
            "android_gradle_429: pure dependency-resolution HTTP 429; retrying after backoff",
            file=sys.stderr,
        )
        time.sleep(retry_backoff_seconds * attempt)
    return 2


def _retryable_main(argv: list[str]) -> int:
    parser = argparse.ArgumentParser(allow_abbrev=False)
    parser.add_argument("--build-attempt", type=int, required=True)
    parser.add_argument("--min-mtime", type=int, default=None)
    parser.add_argument("summary", type=Path)
    args = parser.parse_args(argv)
    try:
        if args.min_mtime is not None and args.summary.stat().st_mtime < args.min_mtime:
            return 1
        report = json.loads(args.summary.read_text(encoding="utf-8"))
        meta = run_metadata(os.environ)
    except (OSError, ValueError):
        return 1
    if not isinstance(report, dict):
        return 1
    is_fresh_retryable = (
        report.get("schema_version") == _SUMMARY_SCHEMA_VERSION
        and report.get("build_attempt") == args.build_attempt
        and all(report.get(key) == value for key, value in meta.items())
        and report.get("availability") == "available"
        and report.get("retryable_http_429") is True
    )
    return 0 if is_fresh_retryable else 1


def _run_main(argv: list[str]) -> int:
    parser = argparse.ArgumentParser(
        description="Run a build with bounded capture", allow_abbrev=False
    )
    parser.add_argument("--summary-output", type=Path)
    parser.add_argument("--build-attempt", type=int, required=True)
    parser.add_argument("--max-log-bytes", type=int, default=_MAX_LOG_BYTES)
    parser.add_argument("command", nargs=argparse.REMAINDER)
    args = parser.parse_args(argv)
    command = args.command[1:] if args.command[:1] == ["--"] else args.command
    if not command:
        parser.error("a command is required after --")
    if args.build_attempt < 1:
        parser.error("--build-attempt must be positive")
    if args.max_log_bytes < 1:
        parser.error("--max-log-bytes must be positive")
    return run_build_command(
        os.environ, command, summary_output=args.summary_output,
        build_attempt=args.build_attempt, max_log_bytes=args.max_log_bytes,
    )


def _instrumentation_main(argv: list[str]) -> int:
    parser = argparse.ArgumentParser(
        description="Run instrumentation with bounded capture", allow_abbrev=False
    )
    parser.add_argument("--max-attempts", type=int, required=True)
    parser.add_argument("--retry-backoff-seconds", type=int, required=True)
    parser.add_argument("--max-log-bytes", type=int, required=True)
    parser.add_argument("--suite", choices=sorted(_SUITES))
    parser.add_argument("--summary-output", type=Path)
    parser.add_argument("command", nargs=argparse.REMAINDER)
    args = parser.parse_args(argv)
    command = args.command[1:] if args.command[:1] == ["--"] else args.command
    if not command:
        parser.error("a command is required after --")
    if args.max_attempts < 1:
        parser.error("--max-attempts must be positive")
    if args.retry_backoff_seconds < 0:
        parser.error("--retry-backoff-seconds cannot be negative")
    if args.max_log_bytes < 1:
        parser.error("--max-log-bytes must be positive")
    if (args.summary_output is None) != (args.suite is None):
        parser.error("--suite and --summary-output must be supplied together")
    if args.suite is not None and args.suite not in _SUITES:
        parser.error("--suite must be an allowlisted instrumentation suite")
    return run_instrumentation_with_429_retries(
        command, max_attempts=args.max_attempts,
        retry_backoff_seconds=args.retry_backoff_seconds, max_log_bytes=args.max_log_bytes,
        env=os.environ if args.summary_output is not None else None, suite=args.suite,
        summary_output=args.summary_output,
    )


def main(argv: list[str]) -> int:
    if len(argv) > 1 and argv[1] == "instrumentation":
        return _instrumentation_main(argv[2:])
    if len(argv) > 1 and argv[1] == "run":
        return _run_main(argv[2:])
    if len(argv) > 1 and argv[1] == "retryable":
        return _retryable_main(argv[2:])
    parser = argparse.ArgumentParser(description=__doc__, allow_abbrev=False)
    parser.add_argument("log", type=Path)
    parser.add_argument("--summary-output", type=Path)
    parser.add_argument("--build-attempt", type=int)
    parser.add_argument("--max-log-bytes", type=int, default=_MAX_LOG_BYTES)
    args = parser.parse_args(argv[1:])
    if (args.summary_output is None) != (args.build_attempt is None):
        parser.error("--summary-output and --build-attempt must be supplied together")
    if args.build_attempt is not None and args.build_attempt < 1:
        parser.error("--build-attempt must be positive")
    if args.max_log_bytes < 1:
        parser.error("--max-log-bytes must be positive")
    log_text, read_reason = _read_bounded_log(args.log, max_bytes=args.max_log_bytes)
    if read_reason is not None:
        is_retryable, reason_text = False, read_reason
    else:
        is_retryable, reason_text = classify_dependency_resolution_429(log_text)
    if args.summary_output is not None:
        summary = build_diagnostic_summary(
            os.environ, log=log_text, build_attempt=args.build_attempt,
            max_log_bytes=args.max_log_bytes, unavailable_reason=read_reason,
        )
        try:
            _write_summary(args.summary_output, summary)
        except (OSError, ValueError):
            print("android_gradle_429: summary_write_failure", file=sys.stderr)
            return 2
    if read_reason is not None:
        print(f"android_gradle_429: {reason_text}", file=sys.stderr)
        return 2
    print(f"android_gradle_429: {reason_text}")
    return 0 if is_retryable else 1


if __name__ == "__main__":
    raise SystemExit(main(sys.argv))
