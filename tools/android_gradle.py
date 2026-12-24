"""Run Android Gradle commands with bounded, privacy-safe failure diagnostics."""

from __future__ import annotations

import argparse
import json
import os
import re
import subprocess
import sys
from pathlib import Path
from typing import Mapping

try:
    from tools.ci_summary import run_metadata
except ImportError:
    from ci_summary import run_metadata


_MAX_LOG_BYTES = 4 * 1024 * 1024
_SUITES = frozenset({
    "android-debug-build",
    "android-evidence-runtime-build",
    "android-evidence-runtime",
    "android-existing",
    "android-draft-restore",
    "android-protected-key",
    "android-draft-cipher",
})

_MAX_TASK_PATH_CHARS = 192
_TASK_PATH = re.compile(
    r":[A-Za-z0-9_.-]{1,64}"
    r"(?::[A-Za-z0-9_.-]{1,64})*"
    r"(?:\[[A-Za-z0-9_.-]{1,32}\])?"
)
_TASK_PATH_BYTES = (
    rb":[A-Za-z0-9_.:-]{1,192}"
    rb"(?:\[[A-Za-z0-9_.-]{1,32}\])?"
)
_FAILED_TASK_PATTERNS = (
    re.compile(rb"Execution failed for task '(" + _TASK_PATH_BYTES + rb")'\."),
    re.compile(rb"(?m)^> Task (" + _TASK_PATH_BYTES + rb") FAILED$"),
)


_MAX_DIAGNOSTIC_CHARS = 240
_ERROR_MARKER = re.compile(rb"(?i)(?:fatal\s+)?error:\s*(.*)$")
_CMAKE_ERROR_HEADER = re.compile(rb"(?i)\bCMake Error at\b")
_ANSI_ESCAPE = re.compile(r"\x1b\[[0-?]*[ -/]*[@-~]")
_ABSOLUTE_PATH = re.compile(r"(?<![A-Za-z0-9])(?:[A-Za-z]:[\\/]|/)[^\s,;)'\"<>]+")
_SECRET_FIELD = re.compile(
    r"(?i)\b(token|password|secret|credential|authorization)\b"
    r"(?:\s*[:=]\s*|\s+)(?!<redacted>).*"
)
_URL_CREDENTIALS = re.compile(r"(?i)\b(https?://)[^/\s:@]+:[^/\s@]+@")


def _sanitize_failure_diagnostic(message: bytes) -> str | None:
    text = message.decode("utf-8", "replace")
    text = _ANSI_ESCAPE.sub("", text)
    text = _URL_CREDENTIALS.sub(r"\1<redacted>@", text)
    text = _SECRET_FIELD.sub(r"\1=<redacted>", text)
    text = _ABSOLUTE_PATH.sub("<path>", text)
    text = " ".join(text.split())
    text = "".join(character for character in text if character.isprintable())
    return text[:_MAX_DIAGNOSTIC_CHARS] or None


def _extract_failure_diagnostic(
    output: bytes, capture_reason: str | None
) -> str | None:
    """Retain one short compiler/CMake error message, never its raw line or path."""
    if capture_reason is not None:
        return None
    lines = output.splitlines()
    for index in range(len(lines) - 1, -1, -1):
        line = lines[index]
        match = _ERROR_MARKER.search(line)
        if match is not None:
            diagnostic = _sanitize_failure_diagnostic(match.group(1))
            if diagnostic is not None:
                return diagnostic
        if _CMAKE_ERROR_HEADER.search(line) is not None:
            _, separator, suffix = line.rpartition(b"):")
            message = suffix.strip() if separator else b""
            if not message and index + 1 < len(lines):
                message = lines[index + 1].strip()
            diagnostic = _sanitize_failure_diagnostic(message)
            if diagnostic is not None:
                return diagnostic
    return None


def _normalize_exit_status(status: int) -> int:
    return min(255, 128 - status) if status < 0 else status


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

    output = bytearray()
    overflow = False
    try:
        assert process.stdout is not None
        while chunk := process.stdout.read(64 * 1024):
            remaining = max_bytes - len(output)
            if remaining > 0:
                output.extend(chunk[:remaining])
            overflow |= len(chunk) > remaining
    except OSError:
        status = process.poll()
        if status is None:
            try:
                process.kill()
            except OSError:
                pass
            status = process.wait()
        return _normalize_exit_status(status or 2), b"", "capture_failure"
    finally:
        if process.stdout is not None:
            try:
                process.stdout.close()
            except OSError:
                pass

    status = _normalize_exit_status(process.wait())
    return status, bytes(output), "log_too_large" if overflow else None


def _extract_failed_task(output: bytes, capture_reason: str | None) -> str | None:
    """Retain only a strictly validated Gradle task path from complete output."""
    if capture_reason is not None:
        return None
    matches = [
        (match.start(), match.group(1))
        for pattern in _FAILED_TASK_PATTERNS
        for match in pattern.finditer(output)
    ]
    for _, candidate in sorted(matches, reverse=True):
        if len(candidate) > _MAX_TASK_PATH_CHARS:
            continue
        try:
            task = candidate.decode("ascii")
        except UnicodeDecodeError:
            continue
        if _TASK_PATH.fullmatch(task) is not None:
            return task
    return None


def _write_summary(path: Path, summary: Mapping[str, object]) -> None:
    temporary = path.with_name(path.name + ".tmp")
    try:
        payload = json.dumps(summary, sort_keys=True, separators=(",", ":")) + "\n"
        temporary.write_bytes(payload.encode("utf-8"))
        temporary.replace(path)
    except OSError:
        for candidate in (path, temporary):
            try:
                candidate.unlink(missing_ok=True)
            except OSError:
                pass
        raise


def build_failure_summary(
    env: Mapping[str, str], *, suite: str, exit_status: int,
    capture_reason: str | None, failed_task: str | None,
    failure_diagnostic: str | None,
) -> dict[str, object]:
    """Return fixed metadata and one sanitized error message for a failed Gradle invocation."""
    if suite not in _SUITES:
        raise ValueError("unknown Gradle suite")
    capture = (
        "complete" if capture_reason is None
        else "truncated" if capture_reason == "log_too_large"
        else "unavailable"
    )
    normalized_status = (
        exit_status if type(exit_status) is int and 0 <= exit_status <= 255 else None
    )
    if failed_task is not None and (
        len(failed_task) > _MAX_TASK_PATH_CHARS
        or _TASK_PATH.fullmatch(failed_task) is None
    ):
        raise ValueError("invalid Gradle task path")
    if failure_diagnostic is not None and (
        type(failure_diagnostic) is not str
        or len(failure_diagnostic) > _MAX_DIAGNOSTIC_CHARS
        or not failure_diagnostic.isprintable()
        or _ABSOLUTE_PATH.search(failure_diagnostic) is not None
        or _SECRET_FIELD.search(failure_diagnostic) is not None
    ):
        raise ValueError("invalid sanitized Gradle diagnostic")
    return {
        "schema_version": 3,
        **run_metadata(env),
        "suite": suite,
        "exit_status": normalized_status,
        "output_capture": capture,
        "failed_task": failed_task,
        "failure_diagnostic": failure_diagnostic,
    }


def run_command(
    env: Mapping[str, str], command: list[str], *, suite: str,
    summary_output: Path | None = None, max_log_bytes: int = _MAX_LOG_BYTES,
) -> int:
    """Run one Gradle command and retain only fixed metadata plus a sanitized error."""
    status, captured, capture_reason = capture_command(command, max_bytes=max_log_bytes)
    if status != 0:
        print(
            f"android_gradle: {suite} failed (exit {status}); raw output was not retained",
            file=sys.stderr,
        )
        if summary_output is not None:
            try:
                summary = build_failure_summary(
                    env, suite=suite, exit_status=status, capture_reason=capture_reason,
                    failed_task=_extract_failed_task(captured, capture_reason),
                    failure_diagnostic=_extract_failure_diagnostic(
                        captured, capture_reason
                    ),
                )
                _write_summary(summary_output, summary)
            except (OSError, ValueError):
                print("android_gradle: summary_write_failure", file=sys.stderr)
    return status


def main(argv: list[str]) -> int:
    parser = argparse.ArgumentParser(description=__doc__, allow_abbrev=False)
    subparsers = parser.add_subparsers(dest="operation", required=True)
    run_parser = subparsers.add_parser("run", allow_abbrev=False)
    run_parser.add_argument("--suite", required=True, choices=sorted(_SUITES))
    run_parser.add_argument("--summary-output", type=Path)
    run_parser.add_argument("--max-log-bytes", type=int, default=_MAX_LOG_BYTES)
    run_parser.add_argument("command", nargs=argparse.REMAINDER)
    args = parser.parse_args(argv[1:])
    command = args.command[1:] if args.command[:1] == ["--"] else args.command
    if not command:
        run_parser.error("a command is required after --")
    if args.max_log_bytes < 1:
        run_parser.error("--max-log-bytes must be positive")
    return run_command(
        os.environ, command, suite=args.suite,
        summary_output=args.summary_output, max_log_bytes=args.max_log_bytes,
    )


if __name__ == "__main__":
    raise SystemExit(main(sys.argv))
