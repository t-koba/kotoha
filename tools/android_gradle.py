"""Run Android Gradle commands with bounded, privacy-safe failure summaries."""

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
    "android-evidence-runtime-plamo",
    "android-evidence-runtime-plamo-resource-probe",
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


_FAILURE_CATEGORIES = frozenset({
    "cmake_error",
    "linker_error",
    "compiler_error",
    "build_tool_error",
    "other_error",
})
_CMAKE_ERROR = re.compile(rb"(?i)\bCMake\s+Error\b")
_LINKER_ERROR = re.compile(
    rb"(?i)(?:undefined reference to|undefined symbol:|ld\.lld:|linker command failed)"
)
_COMPILER_ERROR = re.compile(rb"(?i)(?:fatal\s+error:|:\d+:\d+:\s*(?:fatal\s+)?error:)")
_BUILD_TOOL_ERROR = re.compile(
    rb"(?im)^\s*(?:ninja: (?:error:|build stopped)|make: \*\*\*)"
)
_ERROR_MARKER = re.compile(rb"(?i)\berror:")
_MAX_SOURCE_LOCATIONS = 4
_MAX_SOURCE_PATH_CHARS = 256
_MAX_SOURCE_LINE = 10_000_000
_SOURCE_RELATIVE_PATH = re.compile(r"[A-Za-z0-9_./+-]{1,256}")
_COMPILER_LOCATION = re.compile(
    rb"(?m)^\s*(?P<path>[^ \t\r\n:]+):"
    rb"(?P<line>[0-9]{1,8}):(?P<column>[0-9]{1,8}):"
    rb"[ \t]*(?:fatal[ \t]+)?error:"
)
_CMAKE_LOCATION = re.compile(
    rb"(?m)^\s*CMake[ \t]+Error[ \t]+at[ \t]+"
    rb"(?P<path>[^:\r\n]+):(?P<line>[0-9]{1,8})"
    rb"(?:[ \t]+\([^\)\r\n]{0,128}\))?:"
)
_DART_STACK_LOCATION = re.compile(
    rb"(?m)^[ \t]*#[0-9]+[ \t]+[^\r\n]*?\("
    rb"(?:file://)?(?P<path>[^():\r\n]+\.dart):"
    rb"(?P<line>[0-9]{1,8}):(?P<column>[0-9]{1,8})\)"
)
_ROUTE_OUTPUT_MISSING = re.compile(
    rb"(?m)^[^\r\n]*?KOTOHA_ROUTE_OUTPUT_MISSING "
    rb"(?P<direction>en-ja|ja-en) "
    rb"(?P<models_acquired>unknown|[0-9]{1,10}) "
    rb"(?P<models_released>unknown|[0-9]{1,10}) "
    rb"(?P<contexts_acquired>unknown|[0-9]{1,10}) "
    rb"(?P<contexts_released>unknown|[0-9]{1,10}) "
    rb"(?P<models_acquired_delta>unknown|[0-9]{1,10}) "
    rb"(?P<models_released_delta>unknown|[0-9]{1,10}) "
    rb"(?P<contexts_acquired_delta>unknown|[0-9]{1,10}) "
    rb"(?P<contexts_released_delta>unknown|[0-9]{1,10}) "
    rb"(?P<active_after_tap>active|inactive|unknown) "
    rb"(?P<translation_active>active|inactive|unknown) "
    rb"(?P<confirmation_dialog>present|absent|unknown) "
    rb"(?P<button_enabled>enabled|disabled|unknown) "
    rb"(?P<failure_notice>none|resource_exhausted|translation_unavailable|"
    rb"translation_failed|output_incomplete|interrupted|release_failed|"
    rb"other|unknown) "
    rb"(?P<lifecycle_state>detached|resumed|inactive|hidden|paused|unknown)\r?$"
)
_ROUTE_STAGE_CODES = (
    "handler_entered",
    "authorization_missing",
    "request_unavailable",
    "request_ready",
    "pre_reservation_revalidation_failed",
    "unmounted_before_reservation",
    "reservation_created",
    "admission_stale",
    "admission_denied",
    "admitted",
    "dispatch_started",
    "result_empty",
    "result_returned",
    "platform_failure",
    "local_failure",
    "other_failure",
    "job_finished",
    "output_applied",
)
_ROUTE_STAGE = re.compile(
    rb"(?m)^[^\r\n]*?KOTOHA_TRANSLATION_ROUTE_STAGE "
    rb"(?P<direction>en-ja|ja-en) "
    rb"(?P<stage>" + b"|".join(code.encode("ascii") for code in _ROUTE_STAGE_CODES)
    + rb")\r?$"
)
_MAX_ROUTE_STAGE_MARKERS = 64
_ROUTE_LIFETIME_MISMATCH = re.compile(
    rb"(?m)^[^\r\n]*?KOTOHA_ROUTE_LIFETIME_MISMATCH "
    rb"(?P<direction>en-ja|ja-en) "
    rb"(?P<expected_models_acquired_delta>[01]) "
    rb"(?P<expected_models_released_delta>[01]) "
    rb"(?P<expected_contexts_acquired_delta>1) "
    rb"(?P<expected_contexts_released_delta>1) "
    rb"(?P<models_acquired_delta>unknown|[0-9]{1,10}) "
    rb"(?P<models_released_delta>unknown|[0-9]{1,10}) "
    rb"(?P<contexts_acquired_delta>unknown|[0-9]{1,10}) "
    rb"(?P<contexts_released_delta>unknown|[0-9]{1,10}) "
    rb"(?P<models_live_after>unknown|[0-9]{1,10})\r?$"
)
_MAX_ROUTE_COUNTER = 1_000_000_000
_ROUTE_FAILURE_NOTICES = frozenset(
    {
        "none",
        "resource_exhausted",
        "translation_unavailable",
        "translation_failed",
        "output_incomplete",
        "interrupted",
        "release_failed",
        "other",
        "unknown",
    }
)


def _extract_failure_category(
    output: bytes, capture_reason: str | None
) -> str | None:
    """Classify complete build output without retaining any diagnostic text."""
    if capture_reason is not None:
        return None
    if _CMAKE_ERROR.search(output) is not None:
        return "cmake_error"
    if _LINKER_ERROR.search(output) is not None:
        return "linker_error"
    if _COMPILER_ERROR.search(output) is not None:
        return "compiler_error"
    if _BUILD_TOOL_ERROR.search(output) is not None:
        return "build_tool_error"
    if _ERROR_MARKER.search(output) is not None:
        return "other_error"
    return None


def _extract_route_output_missing(
    output: bytes, capture_reason: str | None
) -> dict[str, object] | None:
    """Keep only native counts and bounded app state from a missing-output marker."""
    if capture_reason is not None:
        return None
    matches = list(_ROUTE_OUTPUT_MISSING.finditer(output))
    if len(matches) != 1:
        return None
    match = matches[0]
    diagnostic: dict[str, object] = {
        "direction": match.group("direction").decode("ascii"),
    }
    for field in (
        "models_acquired",
        "models_released",
        "contexts_acquired",
        "contexts_released",
        "models_acquired_delta",
        "models_released_delta",
        "contexts_acquired_delta",
        "contexts_released_delta",
    ):
        raw = match.group(field)
        value = None if raw == b"unknown" else int(raw)
        if value is not None and value > _MAX_ROUTE_COUNTER:
            return None
        diagnostic[field] = value
    for field in (
        "active_after_tap",
        "translation_active",
        "confirmation_dialog",
        "button_enabled",
    ):
        diagnostic[field] = match.group(field).decode("ascii")
    diagnostic["failure_notice"] = match.group("failure_notice").decode(
        "ascii"
    )
    diagnostic["lifecycle_state"] = match.group("lifecycle_state").decode(
        "ascii"
    )
    direction = match.group("direction")
    diagnostic["stages"] = [
        stage.group("stage").decode("ascii")
        for stage in _ROUTE_STAGE.finditer(output)
        if stage.group("direction") == direction
    ]
    if len(diagnostic["stages"]) > 16:
        return None
    return diagnostic


def _extract_route_stage_markers(
    output: bytes, capture_reason: str | None
) -> list[dict[str, str]] | None:
    """Keep only bounded, fixed route-stage markers from complete output."""
    if capture_reason is not None:
        return None
    markers: list[dict[str, str]] = []
    for match in _ROUTE_STAGE.finditer(output):
        if len(markers) == _MAX_ROUTE_STAGE_MARKERS:
            return None
        markers.append({
            "direction": match.group("direction").decode("ascii"),
            "stage": match.group("stage").decode("ascii"),
        })
    return markers


def _has_expected_handler_entry_counts(
    markers: list[dict[str, str]] | None,
    expected_counts: tuple[int, int] | list[int],
) -> bool:
    if (
        markers is None
        or type(expected_counts) not in (tuple, list)
        or len(expected_counts) != 2
        or any(type(count) is not int or not 1 <= count <= 16 for count in expected_counts)
    ):
        return False
    expected = {"en-ja": expected_counts[0], "ja-en": expected_counts[1]}
    return all(
        sum(
            marker["direction"] == direction and marker["stage"] == "handler_entered"
            for marker in markers
        ) == count
        for direction, count in expected.items()
    )


def _extract_route_lifetime_mismatch(
    output: bytes, capture_reason: str | None
) -> dict[str, object] | None:
    """Keep only expected and observed native lifecycle deltas."""
    if capture_reason is not None:
        return None
    matches = list(_ROUTE_LIFETIME_MISMATCH.finditer(output))
    if len(matches) != 1:
        return None
    match = matches[0]
    diagnostic: dict[str, object] = {
        "direction": match.group("direction").decode("ascii"),
    }
    for field in (
        "expected_models_acquired_delta",
        "expected_models_released_delta",
        "expected_contexts_acquired_delta",
        "expected_contexts_released_delta",
        "models_acquired_delta",
        "models_released_delta",
        "contexts_acquired_delta",
        "contexts_released_delta",
        "models_live_after",
    ):
        raw = match.group(field)
        value = None if raw == b"unknown" else int(raw)
        if value is not None and value > _MAX_ROUTE_COUNTER:
            return None
        diagnostic[field] = value
    return diagnostic


def _validated_route_lifetime_mismatch(
    diagnostic: Mapping[str, object] | None,
) -> dict[str, object] | None:
    if diagnostic is None:
        return None
    fields = {
        "direction",
        "expected_models_acquired_delta",
        "expected_models_released_delta",
        "expected_contexts_acquired_delta",
        "expected_contexts_released_delta",
        "models_acquired_delta",
        "models_released_delta",
        "contexts_acquired_delta",
        "contexts_released_delta",
        "models_live_after",
    }
    if set(diagnostic) != fields:
        raise ValueError("invalid route lifecycle-mismatch diagnostic fields")
    direction = diagnostic["direction"]
    if type(direction) is not str or direction not in {"en-ja", "ja-en"}:
        raise ValueError("invalid route lifecycle-mismatch direction")
    result: dict[str, object] = {"direction": direction}
    for field in fields - {"direction"}:
        value = diagnostic[field]
        if value is not None and (
            type(value) is not int or value < 0 or value > _MAX_ROUTE_COUNTER
        ):
            raise ValueError("invalid route lifecycle-mismatch count")
        if field.startswith("expected_models_") and value not in {0, 1}:
            raise ValueError("invalid expected model lifecycle delta")
        if field.startswith("expected_contexts_") and value != 1:
            raise ValueError("invalid expected context lifecycle delta")
        result[field] = value
    return result


def _validated_route_output_missing(
    diagnostic: Mapping[str, object] | None,
) -> dict[str, object] | None:
    if diagnostic is None:
        return None
    fields = {
        "direction",
        "models_acquired",
        "models_released",
        "contexts_acquired",
        "contexts_released",
        "models_acquired_delta",
        "models_released_delta",
        "contexts_acquired_delta",
        "contexts_released_delta",
        "active_after_tap",
        "translation_active",
        "confirmation_dialog",
        "button_enabled",
        "failure_notice",
        "lifecycle_state",
        "stages",
    }
    if set(diagnostic) != fields:
        raise ValueError("invalid route output-missing diagnostic fields")
    direction = diagnostic["direction"]
    if type(direction) is not str or direction not in {"en-ja", "ja-en"}:
        raise ValueError("invalid route output-missing diagnostic direction")
    result: dict[str, object] = {"direction": direction}
    for field in fields - {
        "direction",
        "active_after_tap",
        "translation_active",
        "confirmation_dialog",
        "button_enabled",
        "failure_notice",
        "lifecycle_state",
        "stages",
    }:
        value = diagnostic[field]
        if value is not None and (
            type(value) is not int or value < 0 or value > _MAX_ROUTE_COUNTER
        ):
            raise ValueError("invalid route output-missing diagnostic count")
        result[field] = value
    for field in ("active_after_tap", "translation_active"):
        value = diagnostic[field]
        if type(value) is not str or value not in {"active", "inactive", "unknown"}:
            raise ValueError("invalid route output-missing active state")
        result[field] = value
    confirmation_dialog = diagnostic["confirmation_dialog"]
    if type(confirmation_dialog) is not str or confirmation_dialog not in {
        "present", "absent", "unknown"
    }:
        raise ValueError("invalid route output-missing confirmation-dialog state")
    result["confirmation_dialog"] = confirmation_dialog
    button_enabled = diagnostic["button_enabled"]
    if type(button_enabled) is not str or button_enabled not in {
        "enabled", "disabled", "unknown"
    }:
        raise ValueError("invalid route output-missing button state")
    result["button_enabled"] = button_enabled
    notice = diagnostic["failure_notice"]
    if type(notice) is not str or notice not in _ROUTE_FAILURE_NOTICES:
        raise ValueError("invalid route output-missing failure notice")
    result["failure_notice"] = notice
    stages = diagnostic["stages"]
    if type(stages) is not list or len(stages) > 16 or any(
        type(stage) is not str or stage not in _ROUTE_STAGE_CODES for stage in stages
    ):
        raise ValueError("invalid route output-missing stages")
    result["stages"] = list(stages)
    lifecycle = diagnostic["lifecycle_state"]
    if type(lifecycle) is not str or lifecycle not in {
        "detached",
        "resumed",
        "inactive",
        "hidden",
        "paused",
        "unknown",
    }:
        raise ValueError("invalid route output-missing lifecycle state")
    result["lifecycle_state"] = lifecycle
    return result


def _repository_root() -> Path:
    return Path(__file__).resolve().parent.parent


def _tracked_repository_paths(root: Path) -> frozenset[str]:
    try:
        result = subprocess.run(
            ["git", "ls-files", "-z"],
            cwd=root,
            stdout=subprocess.PIPE,
            stderr=subprocess.DEVNULL,
            check=True,
        )
    except (OSError, subprocess.CalledProcessError):
        return frozenset()
    return frozenset(
        os.fsdecode(path) for path in result.stdout.split(b"\0") if path
    )


def _relative_tracked_path(
    candidate: bytes, *, root: Path, cwd: Path, tracked: frozenset[str]
) -> str | None:
    try:
        raw = candidate.decode("ascii")
    except UnicodeDecodeError:
        return None
    if not raw or "\\" in raw or "\x00" in raw:
        return None

    root_text = root.as_posix()
    if raw.startswith(root_text + "/"):
        relative = raw[len(root_text) + 1 :]
    elif raw.startswith("/"):
        return None
    else:
        while raw.startswith("./"):
            raw = raw[2:]
        parts = raw.split("/")
        if any(part in ("", ".", "..") for part in parts):
            return None
        try:
            prefix = cwd.relative_to(root).parts
        except ValueError:
            return None
        relative = "/".join((*prefix, *parts))

    parts = relative.split("/")
    if (
        not relative
        or len(relative) > _MAX_SOURCE_PATH_CHARS
        or any(part in ("", ".", "..") for part in parts)
        or _SOURCE_RELATIVE_PATH.fullmatch(relative) is None
        or relative not in tracked
    ):
        return None
    try:
        resolved = (root / relative).resolve(strict=True)
        canonical = resolved.relative_to(root).as_posix()
    except (OSError, ValueError):
        return None
    if canonical not in tracked or not resolved.is_file():
        return None
    return canonical


def _extract_source_locations(
    output: bytes, capture_reason: str | None
) -> list[dict[str, object]]:
    """Retain only tracked source paths and numeric locations from complete logs."""
    if capture_reason is not None:
        return []
    root = _repository_root()
    try:
        cwd = Path.cwd().resolve()
    except OSError:
        cwd = root
    tracked = _tracked_repository_paths(root)
    if not tracked:
        return []

    found: list[tuple[int, dict[str, object]]] = []
    for pattern in (
        _CMAKE_LOCATION, _COMPILER_LOCATION, _DART_STACK_LOCATION
    ):
        pattern_seen: set[tuple[str, int, int | None]] = set()
        for match in pattern.finditer(output):
            path = _relative_tracked_path(
                match.group("path"), root=root, cwd=cwd, tracked=tracked
            )
            if path is None:
                continue
            line = int(match.group("line"))
            column_bytes = match.groupdict().get("column")
            column = int(column_bytes) if column_bytes is not None else None
            if not 1 <= line <= _MAX_SOURCE_LINE:
                continue
            if column is not None and not 1 <= column <= _MAX_SOURCE_LINE:
                column = None
            key = (path, line, column)
            if key in pattern_seen:
                continue
            pattern_seen.add(key)
            found.append(
                (match.start(), {"file": path, "line": line, "column": column})
            )
            if len(pattern_seen) == _MAX_SOURCE_LOCATIONS:
                break

    locations: list[dict[str, object]] = []
    seen: set[tuple[str, int, int | None]] = set()
    for _, location in sorted(found, key=lambda item: item[0]):
        key = (
            str(location["file"]),
            int(location["line"]),
            location["column"] if type(location["column"]) is int else None,
        )
        if key in seen:
            continue
        seen.add(key)
        locations.append(location)
        if len(locations) == _MAX_SOURCE_LOCATIONS:
            break
    return locations


def _validated_source_locations(
    locations: tuple[Mapping[str, object], ...] | list[Mapping[str, object]],
) -> list[dict[str, object]]:
    if type(locations) not in (tuple, list) or len(locations) > _MAX_SOURCE_LOCATIONS:
        raise ValueError("invalid Android source locations")
    result: list[dict[str, object]] = []
    for location in locations:
        if (
            not isinstance(location, Mapping)
            or set(location) != {"file", "line", "column"}
        ):
            raise ValueError("invalid Android source location")
        file = location["file"]
        line = location["line"]
        column = location["column"]
        if (
            type(file) is not str
            or len(file) > _MAX_SOURCE_PATH_CHARS
            or file.startswith("/")
            or any(part in ("", ".", "..") for part in file.split("/"))
            or _SOURCE_RELATIVE_PATH.fullmatch(file) is None
            or type(line) is not int
            or not 1 <= line <= _MAX_SOURCE_LINE
            or (
                column is not None
                and (type(column) is not int or not 1 <= column <= _MAX_SOURCE_LINE)
            )
        ):
            raise ValueError("invalid Android source location")
        result.append({"file": file, "line": line, "column": column})
    return result


def build_route_stage_summary(
    env: Mapping[str, str], *, markers: list[Mapping[str, str]] | None
) -> dict[str, object]:
    """Return only validated direction/stage tokens from one PLaMo route run."""
    safe_markers: list[dict[str, str]] = []
    if markers is not None:
        if type(markers) is not list or len(markers) > _MAX_ROUTE_STAGE_MARKERS:
            raise ValueError("invalid route stage marker list")
        for marker in markers:
            if not isinstance(marker, Mapping) or set(marker) != {"direction", "stage"}:
                raise ValueError("invalid route stage marker fields")
            direction = marker["direction"]
            stage = marker["stage"]
            if (
                type(direction) is not str or direction not in {"en-ja", "ja-en"}
                or type(stage) is not str or stage not in _ROUTE_STAGE_CODES
            ):
                raise ValueError("invalid route stage marker")
            safe_markers.append({"direction": direction, "stage": stage})
    return {
        "schema_version": 1,
        **run_metadata(env),
        "suite": "android-evidence-runtime-plamo",
        "available": markers is not None,
        "markers": safe_markers,
    }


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
    failure_category: str | None,
    source_locations: tuple[Mapping[str, object], ...]
    | list[Mapping[str, object]] = (),
    route_output_missing: Mapping[str, object] | None = None,
    route_lifetime_mismatch: Mapping[str, object] | None = None,
) -> dict[str, object]:
    """Return fixed metadata, closed categories, and safe diagnostics."""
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
    if failure_category is not None and (
        type(failure_category) is not str or failure_category not in _FAILURE_CATEGORIES
    ):
        raise ValueError("invalid Gradle failure category")
    locations = _validated_source_locations(source_locations)
    safe_route_output_missing = _validated_route_output_missing(route_output_missing)
    safe_route_lifetime_mismatch = _validated_route_lifetime_mismatch(
        route_lifetime_mismatch
    )
    if (
        (safe_route_output_missing is not None or safe_route_lifetime_mismatch is not None)
        and suite != "android-evidence-runtime-plamo"
    ):
        raise ValueError("route diagnostics are only valid for the PLaMo route suite")
    return {
        "schema_version": 11,
        **run_metadata(env),
        "suite": suite,
        "exit_status": normalized_status,
        "output_capture": capture,
        "failed_task": failed_task,
        "failure_category": failure_category,
        "source_locations": locations,
        "route_output_missing": safe_route_output_missing,
        "route_lifetime_mismatch": safe_route_lifetime_mismatch,
    }


def run_command(
    env: Mapping[str, str], command: list[str], *, suite: str,
    summary_output: Path | None = None,
    route_stage_output: Path | None = None,
    expected_route_handlers: tuple[int, int] | list[int] = (1, 1),
    max_log_bytes: int = _MAX_LOG_BYTES,
) -> int:
    """Run once; retain fixed metadata and bounded, privacy-safe diagnostics."""
    status, captured, capture_reason = capture_command(command, max_bytes=max_log_bytes)
    if route_stage_output is not None:
        if suite != "android-evidence-runtime-plamo":
            print("android_gradle: route_stage_summary_requires_plamo_suite", file=sys.stderr)
            return status or 2
        markers = _extract_route_stage_markers(captured, capture_reason)
        try:
            stage_summary = build_route_stage_summary(env, markers=markers)
            _write_summary(route_stage_output, stage_summary)
        except (OSError, ValueError):
            print("android_gradle: route_stage_summary_write_failure", file=sys.stderr)
            return status or 2
        if status == 0 and not _has_expected_handler_entry_counts(
            markers, expected_route_handlers
        ):
            print("android_gradle: route_handler_entry_count_mismatch", file=sys.stderr)
            status = 2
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
                    failure_category=_extract_failure_category(
                        captured, capture_reason
                    ),
                    source_locations=_extract_source_locations(
                        captured, capture_reason
                    ),
                    route_output_missing=(
                        _extract_route_output_missing(captured, capture_reason)
                        if suite == "android-evidence-runtime-plamo" else None
                    ),
                    route_lifetime_mismatch=(
                        _extract_route_lifetime_mismatch(captured, capture_reason)
                        if suite == "android-evidence-runtime-plamo" else None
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
    run_parser.add_argument("--route-stage-output", type=Path)
    run_parser.add_argument(
        "--expected-route-handler-counts",
        type=int,
        nargs=2,
        default=(1, 1),
        metavar=("EN_JA", "JA_EN"),
    )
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
        summary_output=args.summary_output,
        route_stage_output=args.route_stage_output,
        expected_route_handlers=tuple(args.expected_route_handler_counts),
        max_log_bytes=args.max_log_bytes,
    )


if __name__ == "__main__":
    raise SystemExit(main(sys.argv))
