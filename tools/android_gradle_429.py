"""Capture bounded Gradle output, classify fixed evidence, and retry only pure HTTP 429s.

Build and instrumentation runners report one fixed provider on stderr per pure
429 attempt. Only GET leaves count: unrecognized endpoints map to unknown,
distinct categories to multiple. Attribution never affects retries or JSON.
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
from collections.abc import Iterator
from typing import Mapping

try:
    from tools.ci_summary import run_metadata
except ImportError:
    from ci_summary import run_metadata


_SUMMARY_SCHEMA_VERSION = 8
_MAX_LOG_BYTES = 4 * 1024 * 1024
_ANSI = re.compile(r"\x1b\[[0-?]*[ -/]*[@-~]")
_TIMESTAMP = re.compile(r"^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(?:\.\d+)?Z\s*")
_HTTP_STATUS = re.compile(r"Received status code (\d{3}) from server:")
_TASK_FAILURE = re.compile(r"^> Task (\S+) FAILED$")
_BUILD_FAILURE = re.compile(r"^BUILD FAILED in \d+(?:m \d+)?s$")
_EXECUTION_FAILURE = re.compile(r"^Execution failed for task '([^']+)'\.$")
# Recognize partial diagnostic markers as well as complete ones.
_FAILED_TASK_MARKER = re.compile(r"^> Task\b.*\sFAILED\b")
_FAILURE_SUMMARY_MARKER = re.compile(
    r"^(?:FAILURE:|\* What went wrong\b|\* Try\b|BUILD FAILED\b|"
    r"Execution failed for task\b)"
)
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
    r"^> Could not GET '(.+)'\. Received status code 429 from server: Too Many Requests$"
)
# Match canonical HTTPS authorities only, without userinfo or custom ports.
_REPOSITORY_URL = re.compile(
    r"https://([a-zA-Z0-9.-]+)/[a-zA-Z0-9._~!$&()*+,;=:@/?%-]+"
)
_REPOSITORY_PROVIDERS = {
    "repo.maven.apache.org": "maven_central",
    "repo1.maven.org": "maven_central",
    "dl.google.com": "google_maven",
    "maven.google.com": "google_maven",
    "plugins.gradle.org": "gradle_plugin_portal",
    "storage.googleapis.com": "google_storage",
}
_ALLOWED_FAILURE_CAUSES = (
    re.compile(r"^> Could not resolve all files for configuration .+\.$"),
    re.compile(r"^> Could not resolve .+\.$"),
    re.compile(r"^> Could not get resource '.+'\.$"),
    re.compile(r"^> There are \d+ more failures with identical causes\.$"),
)
_UNAVAILABLE_REASONS = frozenset({
    "invalid_encoding", "invalid_limit", "log_read_failure", "log_too_large",
    "command_start_failure", "capture_failure", "wrapper_terminated",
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

# Canonical project-configuration cause. The project name stays redacted: only
# this fixed shape is recognized, never emitted.
_CONFIGURATION_CAUSE = re.compile(
    r"^A problem occurred (?:configuring|evaluating) (?:root )?project '[^']+'\.$"
)
# Bounded structural signals for the fixed diagnostic family. These broad
# prefixes never capture or emit names, paths, or details; they only select
# one fixed enum value.
_CONFIGURATION_LIKE = re.compile(r"^A problem occurred\b")
_EXECUTION_LIKE = re.compile(r"^Execution failed for task\b")
_DIAGNOSTIC_FAMILY_RECOGNIZED = "recognized_failure"
_DIAGNOSTIC_FAMILY_NO_MARKER = "no_failure_marker"
_DIAGNOSTIC_FAMILY_TASKLESS_CONFIG = "taskless_configuration_like"
_DIAGNOSTIC_FAMILY_TASKLESS_EXECUTION = "taskless_execution_marker"
_DIAGNOSTIC_FAMILY_TASKLESS_GENERIC = "taskless_generic_summary"
_DIAGNOSTIC_FAMILY_TASKFUL_UNRECOGNIZED = "unrecognized_taskful_summary"
_DIAGNOSTIC_FAMILY_UNAVAILABLE = "unavailable_capture"
_DIAGNOSTIC_FAMILY_TASKLESS_KOTLIN_COMPILE_HINT = "taskless_kotlin_compile_hint"
_DIAGNOSTIC_FAMILY_TASKLESS_JAVA_COMPILE_HINT = "taskless_java_compile_hint"
_DIAGNOSTIC_FAMILY_TASKLESS_FLUTTER_COMPILE_HINT = "taskless_flutter_compile_hint"
_DIAGNOSTIC_FAMILY_TASKLESS_RESOURCE_HINT = "taskless_resource_hint"
_DIAGNOSTIC_FAMILY_TASKLESS_PACKAGING_HINT = "taskless_packaging_hint"
# Exact allowlisted frontend splits. Together the first three cover exactly the
# two compile shapes in _TASK_FAMILIES; no pattern is widened.
_TASKLESS_COMPILE_FRONTEND_HINTS = (
    (
        re.compile(r"^:app:compile(?:Debug|Profile|Release)Kotlin$"),
        _DIAGNOSTIC_FAMILY_TASKLESS_KOTLIN_COMPILE_HINT,
    ),
    (
        re.compile(r"^:app:compile(?:Debug|Profile|Release)JavaWithJavac$"),
        _DIAGNOSTIC_FAMILY_TASKLESS_JAVA_COMPILE_HINT,
    ),
    (
        re.compile(r"^:app:compileFlutterBuild(?:Debug|Profile|Release)$"),
        _DIAGNOSTIC_FAMILY_TASKLESS_FLUTTER_COMPILE_HINT,
    ),
)
_TASKLESS_EXECUTION_HINTS = {
    "resource_task": _DIAGNOSTIC_FAMILY_TASKLESS_RESOURCE_HINT,
    "packaging_task": _DIAGNOSTIC_FAMILY_TASKLESS_PACKAGING_HINT,
}

# Bounded Kotlin compiler diagnostic signals (schema v5). Only fixed enum
# strings are ever emitted; no source text, paths, URLs, identifiers, or log
# content leaves this module. Signals are extracted exclusively from lines
# whose normalized form begins with `e:`.
_DIAGNOSTIC_SIGNAL_GENERIC = "kotlin_compiler_diagnostic"
_DIAGNOSTIC_SIGNAL_UNRESOLVED_REFERENCE = "kotlin_unresolved_reference"
_DIAGNOSTIC_SIGNAL_TYPE_MISMATCH = "kotlin_type_mismatch"
_DIAGNOSTIC_SIGNAL_OVERLOAD_RESOLUTION = "kotlin_overload_resolution"
_DIAGNOSTIC_SIGNAL_METADATA_INCOMPATIBILITY = "kotlin_metadata_incompatibility"
_DIAGNOSTIC_SIGNAL_SYNTAX_ERROR = "kotlin_syntax_error"
_DIAGNOSTIC_SIGNAL_COMPILER_CRASH = "kotlin_compiler_crash"
_DIAGNOSTIC_SIGNALS_ALLOWED = frozenset({
    _DIAGNOSTIC_SIGNAL_GENERIC,
    _DIAGNOSTIC_SIGNAL_UNRESOLVED_REFERENCE,
    _DIAGNOSTIC_SIGNAL_TYPE_MISMATCH,
    _DIAGNOSTIC_SIGNAL_OVERLOAD_RESOLUTION,
    _DIAGNOSTIC_SIGNAL_METADATA_INCOMPATIBILITY,
    _DIAGNOSTIC_SIGNAL_SYNTAX_ERROR,
    _DIAGNOSTIC_SIGNAL_COMPILER_CRASH,
})

# Bounded Kotlin diagnostic source scopes (schema v6). Only fixed enum
# strings are ever emitted; paths, filenames, line/column numbers,
# identifiers, source fragments, URLs, secrets, and all other log content
# are never retained. Scopes are derived exclusively from the path portion
# of lines whose normalized form begins with `e:` and contains a canonical
# Kotlin location separator.
_DIAGNOSTIC_SCOPE_MAIN_KOTLIN = "android_app_main_kotlin"
_DIAGNOSTIC_SCOPE_TEST_KOTLIN = "android_app_test_kotlin"
_DIAGNOSTIC_SCOPE_ANDROID_TEST_KOTLIN = "android_app_android_test_kotlin"
_DIAGNOSTIC_SCOPE_GRADLE_SCRIPT = "gradle_kotlin_script"
_DIAGNOSTIC_SCOPE_OTHER_KOTLIN = "other_kotlin"
_DIAGNOSTIC_SCOPE_UNKNOWN = "unknown"
_DIAGNOSTIC_SCOPES_ALLOWED = frozenset({
    _DIAGNOSTIC_SCOPE_MAIN_KOTLIN,
    _DIAGNOSTIC_SCOPE_TEST_KOTLIN,
    _DIAGNOSTIC_SCOPE_ANDROID_TEST_KOTLIN,
    _DIAGNOSTIC_SCOPE_GRADLE_SCRIPT,
    _DIAGNOSTIC_SCOPE_OTHER_KOTLIN,
    _DIAGNOSTIC_SCOPE_UNKNOWN,
})

# Bounded diagnostic source sites (schema v7). Only fixed allowlisted IDs
# and bounded line numbers are ever emitted; raw paths, filenames,
# identifiers, source fragments, URLs, secrets, and all other log content
# are never retained. Sites are derived exclusively from the path portion
# and line number of lines whose normalized form begins with `e:` and
# contains a canonical Kotlin location separator. Only canonical Kotoha
# Android main Kotlin sources map to specific IDs; every other canonical
# location maps to `unknown` with its bounded line preserved in redacted
# form. Output is deduplicated, sorted, and capped.
_MAX_DIAGNOSTIC_SOURCE_SITES = 16
_MAX_DIAGNOSTIC_SOURCE_LINE = 1000000
_DIAGNOSTIC_SOURCE_ID_UNKNOWN = "unknown"
_DIAGNOSTIC_MAIN_SOURCE_PATH = ("app", "src", "main", "kotlin", "org", "kotoha", "app")
_DIAGNOSTIC_SOURCE_BASENAME_TO_ID = {
    "mainactivity.kt": "main_activity",
    "activityrequestcodepool.kt": "activity_request_code_pool",
    "androidprotectedkeyfile.kt": "android_protected_key_file",
    "modelpackageplugin.kt": "model_package_plugin",
    "protectedkeyplugin.kt": "protected_key_plugin",
    "textimportplugin.kt": "text_import_plugin",
}
_DIAGNOSTIC_SOURCE_IDS_ALLOWED = frozenset({
    "main_activity",
    "activity_request_code_pool",
    "android_protected_key_file",
    "model_package_plugin",
    "protected_key_plugin",
    "text_import_plugin",
    _DIAGNOSTIC_SOURCE_ID_UNKNOWN,
})

# Closed diagnostic categories; raw unresolved-reference identifiers are not emitted.
_MAX_DIAGNOSTIC_REFERENCE_KINDS = 16
_DIAGNOSTIC_REFERENCE_KIND_OTHER = "other_identifier"
_DIAGNOSTIC_REFERENCE_TOKEN_TO_KIND = {
    "os": "os_type",
    "osconstants": "os_constants_type",
    "open": "os_method_open",
    "unlink": "os_method_unlink",
    "close": "os_method_close",
    "read": "os_method_read",
    "write": "os_method_write",
    "fsync": "os_method_fsync",
    "lstat": "os_method_lstat",
    "fstat": "os_method_fstat",
    "rename": "os_method_rename",
    "o_rdonly": "os_flag_o_rdonly",
    "o_wronly": "os_flag_o_wronly",
    "o_creat": "os_flag_o_creat",
    "o_excl": "os_flag_o_excl",
    "o_cloexec": "os_flag_o_cloexec",
    "o_nofollow": "os_flag_o_nofollow",
    "o_nonblock": "os_flag_o_nonblock",
    "o_directory": "os_flag_o_directory",
    "eexist": "errno_eexist",
    "enoent": "errno_enoent",
    "or": "kotlin_infix_or",
}
_DIAGNOSTIC_REFERENCE_KINDS_ALLOWED = frozenset(
    (*_DIAGNOSTIC_REFERENCE_TOKEN_TO_KIND.values(), _DIAGNOSTIC_REFERENCE_KIND_OTHER)
)

_KOTLIN_DIAGNOSTIC_LOCATION = re.compile(
    r":\s*(?:\(\d+,\s*\d+\)|\d+:\d+|\d+)(?::|\s)\s*"
)

_WHERE_HEADER = "* Where:"
_WHERE_LIKE = re.compile(r"^\* Where\b")
_GRADLE_LOCATION = re.compile(
    r"^(?:Build file|Settings file|Script|Init(?:ialization)? script) '.+' "
    r"line: \d+(?:, column: \d+)?$"
)


def _normalized_lines(log: str) -> list[str]:
    """Strip ANSI escapes and leading timestamps while preserving order."""
    return [_TIMESTAMP.sub("", line).strip() for line in _ANSI.sub("", log).splitlines()]


def _iter_normalized_lines(log: str) -> Iterator[str]:
    """Yield stripped lines one at a time without materializing the list."""
    for raw in _ANSI.sub("", log).splitlines():
        yield _TIMESTAMP.sub("", raw).strip()


def _collect_failure_markers(lines: list[str]) -> tuple[list, list]:
    """Split "> Task ... FAILED" markers from failure-summary markers in order."""
    task_markers: list = []
    markers: list = []
    for index, line in enumerate(lines):
        if _FAILED_TASK_MARKER.match(line):
            task_markers.append((index, line))
        elif _FAILURE_SUMMARY_MARKER.match(line):
            markers.append((index, line))
    return task_markers, markers


def _without_deprecation_notice(footer: list[str]) -> list[str]:
    """Return footer without a trailing exact Gradle 9.3.1 deprecation notice."""
    notice_start = -len(_GRADLE_9_3_1_DEPRECATION_NOTICE)
    if tuple(footer[notice_start:]) == _GRADLE_9_3_1_DEPRECATION_NOTICE:
        return footer[:notice_start]
    return footer


def _cause_lines_after(lines: list[str], section: int) -> list[str]:
    """Collect non-blank cause lines after a section until the next boundary."""
    cause_lines: list[str] = []
    for line in lines[section + 1 :]:
        if line == "* Try:" or line.startswith("FAILURE:") or _BUILD_FAILURE.fullmatch(line) or line == "* What went wrong:":
            break
        if line:
            cause_lines.append(line)
    return cause_lines


def _section_indices(lines: list[str]) -> list[int]:
    """Indices of exact "* What went wrong:" section headers in order."""
    return [index for index, line in enumerate(lines) if line == "* What went wrong:"]


def _build_failure_indices(lines: list[str]) -> list[int]:
    """Indices of exact "BUILD FAILED ..." footers in order."""
    return [index for index, line in enumerate(lines) if _BUILD_FAILURE.fullmatch(line)]


def _valid_taskless_try_footer(lines: list[str], try_index: int, build_index: int) -> bool:
    footer = _without_deprecation_notice(
        [line for line in lines[try_index + 1 : build_index] if line]
    )
    has_run = False
    for line in footer:
        if _GRADLE_RUN_SUGGESTION.fullmatch(line):
            has_run = True
        elif not _GRADLE_HELP_SUGGESTION.fullmatch(line):
            return False
    return has_run


def _classify_taskless_configuration(
    lines: list[str], markers: list[tuple[int, str]]
) -> tuple[str, str] | None:
    """Classify a taskless project-configuration failure or return None."""
    # Only complete, unique, ordered summaries with an explicit canonical cause
    # qualify. Anything else stays unknown via the caller's fallback. An
    # optional `* Where:` block may precede `* What went wrong:` with one
    # recognized Gradle location line; its content is never emitted. The cause
    # section requires the canonical first line and only `> ` nested details.
    if not markers:
        return None
    banners = [
        (index, line)
        for index, line in markers
        if line == "FAILURE: Build failed with an exception."
    ]
    if len(banners) > 1:
        return None
    if banners and markers[0] != banners[0]:
        return None
    remaining = markers[1:] if banners else markers
    if any(line.startswith("FAILURE:") for _, line in remaining):
        return None
    if not 2 <= len(remaining) <= 3:
        return None
    if remaining[0][1] != "* What went wrong:":
        return None
    if len(remaining) == 3 and (
        remaining[1][1] != "* Try:"
        or not _valid_taskless_try_footer(lines, remaining[1][0], remaining[-1][0])
    ):
        return None
    if not _BUILD_FAILURE.fullmatch(remaining[-1][1]):
        return None
    # No task-execution record may appear in a configuration failure.
    if any(
        line.startswith("Execution failed for task") for _, line in remaining
    ):
        return None
    section_index = remaining[0][0]
    next_index = remaining[1][0]
    banner_index = banners[0][0] if banners else None
    # Zero or one structurally located `* Where:` block is allowed before the
    # cause section. Any malformed `* Where` header fails closed, and only an
    # exact header with one canonical location detail qualifies.
    where_exact = [index for index, line in enumerate(lines) if line == _WHERE_HEADER]
    where_like = [index for index, line in enumerate(lines) if _WHERE_LIKE.match(line)]
    if len(where_like) != len(where_exact):
        return None
    if len(where_exact) > 1:
        return None
    if where_exact:
        where_index = where_exact[0]
        if not (
            where_index < section_index
            and (banner_index is None or banner_index < where_index)
        ):
            return None
        location_details = [
            line for line in lines[where_index + 1 : section_index] if line
        ]
        if len(location_details) != 1 or not _GRADLE_LOCATION.fullmatch(
            location_details[0]
        ):
            return None
        if banner_index is not None and any(lines[banner_index + 1 : where_index]):
            return None
    elif banner_index is not None and any(lines[banner_index + 1 : section_index]):
        return None
    cause_lines = [line for line in lines[section_index + 1 : next_index] if line]
    if not cause_lines:
        return None
    if not _CONFIGURATION_CAUSE.fullmatch(cause_lines[0]):
        return None
    for extra in cause_lines[1:]:
        if not extra.startswith("> ") or not extra[2:].strip():
            return None
    return "project_configuration", "configuration_error_tree"


def _classify_taskless_execution(
    lines: list[str], markers: list[tuple[int, str]]
) -> str | None:
    """Return a fixed task-family hint for one complete canonical summary."""
    banners = [
        (index, line)
        for index, line in markers
        if line == "FAILURE: Build failed with an exception."
    ]
    sections = [(index, line) for index, line in markers if line == "* What went wrong:"]
    executions = [
        (index, line, match.group(1))
        for index, line in markers
        if (match := _EXECUTION_FAILURE.fullmatch(line)) is not None
    ]
    try_headers = [(index, line) for index, line in markers if line == "* Try:"]
    build_failures = [
        (index, line)
        for index, line in markers
        if _BUILD_FAILURE.fullmatch(line)
    ]
    if (
        len(banners) > 1
        or len(sections) != 1
        or len(executions) != 1
        or len(try_headers) > 1
        or len(build_failures) != 1
        or any(_WHERE_LIKE.match(line) for line in lines)
    ):
        return None

    section_index = sections[0][0]
    execution_index, execution_line, task = executions[0]
    build_index = build_failures[0][0]
    try_index = try_headers[0][0] if try_headers else build_index
    banner_index = banners[0][0] if banners else None

    expected_markers = []
    if banners:
        expected_markers.append(banners[0])
    expected_markers.extend((sections[0], (execution_index, execution_line)))
    if try_headers:
        expected_markers.append(try_headers[0])
    expected_markers.append(build_failures[0])
    if markers != expected_markers:
        return None
    if banner_index is not None and not (
        banner_index < section_index
        and not any(lines[banner_index + 1 : section_index])
    ):
        return None
    if not section_index < execution_index < try_index <= build_index:
        return None
    if any(lines[section_index + 1 : execution_index]):
        return None

    details = [line for line in lines[execution_index + 1 : try_index] if line]
    if any(not line.startswith("> ") or not line[2:].strip() for line in details):
        return None

    if try_headers and not _valid_taskless_try_footer(lines, try_index, build_index):
        return None

    for pattern, hint in _TASKLESS_COMPILE_FRONTEND_HINTS:
        if pattern.fullmatch(task):
            return hint
    for pattern, failure_class in _TASK_FAMILIES:
        if pattern.fullmatch(task):
            return _TASKLESS_EXECUTION_HINTS.get(failure_class)
    return None


def _task_failure_precedes_summary(
    lines: list[str], task_index: int, section_index: int
) -> bool:
    """Require the failed-task marker before the optional, unique summary banner."""
    banners = [
        index
        for index, line in enumerate(lines)
        if line == "FAILURE: Build failed with an exception."
    ]
    if len(banners) > 1:
        return False
    summary_start = banners[0] if banners else section_index
    return task_index < summary_start and (not banners or banners[0] < section_index)


def classify_dependency_resolution_429(log: str, *, report_provider: bool = False) -> tuple[bool, str]:
    """Return a retry decision and fixed, non-sensitive reason code."""
    lines = _normalized_lines(log)

    sections = _section_indices(lines)
    build_failures = _build_failure_indices(lines)
    if len(sections) != 1 or len(build_failures) != 1:
        return False, "invalid_failure_summary"
    section = sections[0]
    task_failures = [
        (index, match.group(1))
        for index, line in enumerate(lines)
        if (match := _TASK_FAILURE.fullmatch(line)) is not None
    ]
    if len(task_failures) != 1:
        return False, "task_failure_mismatch"
    if not _task_failure_precedes_summary(lines, task_failures[0][0], section):
        return False, "invalid_failure_summary"
    start = section + 1
    end = build_failures[0]
    if end <= start:
        return False, "invalid_failure_order"
    # Gradle suggestions vary by invocation; skip only a recognized help footer.
    try_headers = [index for index in range(start, end) if lines[index] == "* Try:"]
    if len(try_headers) > 1:
        return False, "invalid_gradle_footer"
    failure_end = end
    if try_headers:
        # Ignore blank separators, but only allow the complete notice at the end.
        footer = _without_deprecation_notice(
            [line for line in lines[try_headers[0] + 1 : end] if line]
        )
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

    providers = set()
    for line in failure[1:]:
        if line.startswith(">"):
            if leaf := _RATE_LIMIT_CAUSE.fullmatch(line):
                endpoint = _REPOSITORY_URL.fullmatch(leaf[1])
                host = ""
                if endpoint and not re.search(r"%(?![0-9a-fA-F]{2})", leaf[1]):
                    host = endpoint[1].lower()
                providers.add(_REPOSITORY_PROVIDERS.get(host, "unknown"))
            elif not any(pattern.fullmatch(line) for pattern in _ALLOWED_FAILURE_CAUSES):
                return False, "unclassified_dependency_cause"
        elif line == "Required by:" or line.startswith("project "):
            continue
        else:
            return False, "unclassified_dependency_cause"
    if not providers:
        return False, "missing_429_cause"

    if task_failures[0][1] != execution.group(1):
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
    if report_provider:
        provider = providers.pop() if len(providers) == 1 else "multiple"
        print(f"android_gradle_429: HTTP 429 provider={provider}", file=sys.stderr)
    return True, "dependency_resolution_http_429"


def classify_build_failure(log: str) -> tuple[str, str]:
    """Report a fixed failed-task family or the structure that prevented classification."""
    lines = _normalized_lines(log)
    task_markers, markers = _collect_failure_markers(lines)
    if not markers and not task_markers:
        return "unknown", "no_failure_summary"
    if not task_markers:
        configuration = _classify_taskless_configuration(lines, markers)
        if configuration is not None:
            return configuration
        if markers:
            return "unknown", "no_failed_task_marker"
        return "unknown", "no_failure_summary"
    if len(task_markers) > 1:
        return "unknown", "conflicting_task_markers"
    task_index, task_marker = task_markers[0]
    if (failed_task := _TASK_FAILURE.fullmatch(task_marker)) is None:
        return "unknown", "malformed_task_marker"

    # Validate the summary in order before comparing the task records.
    malformed = "unknown", "task_summary_malformed"
    if markers and markers[0][1] == "FAILURE: Build failed with an exception.":
        markers = markers[1:]
    if not 3 <= len(markers) <= 4:
        return malformed
    (header, section), (record_index, record), *footer = markers
    if (
        not _task_failure_precedes_summary(lines, task_index, header)
        or section != "* What went wrong:"
        or (execution := _EXECUTION_FAILURE.fullmatch(record)) is None
        or any(lines[header + 1 : record_index])
        or (len(footer) == 2 and footer[0][1] != "* Try:")
        or not _BUILD_FAILURE.fullmatch(footer[-1][1])
    ):
        return malformed

    task = execution.group(1)
    if failed_task.group(1) != task:
        return "unknown", "failed_task_marker_mismatch"
    cause = next((line for line in lines[record_index + 1 : footer[0][0]] if line), "")
    if cause.startswith(_DEPENDENCY_CAUSES):
        return "dependency_resolution", "dependency_error_tree"
    for pattern, failure_class in _TASK_FAMILIES:
        if pattern.fullmatch(task):
            return failure_class, "failed_task_family"
    return "unknown", "unsupported_task_family"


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


def _normalize_exit_status(status: int) -> int:
    return min(255, 128 - status) if status < 0 else status


def capture_command(command: list[str], *, max_bytes: int) -> tuple[int, bytes, str | None]:
    """Drain a child without forwarding output and retain no more than max_bytes."""
    if max_bytes < 1 or not command:
        return 2, b"", "invalid_limit"
    try:
        process = subprocess.Popen(
            command, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, bufsize=0
        )
    except OSError:
        return 127, b"", "command_start_failure"

    captured = bytearray()
    overflow = False
    try:
        assert process.stdout is not None
        while chunk := process.stdout.read(64 * 1024):
            remaining = max_bytes - len(captured)
            if remaining > 0:
                captured.extend(chunk[:remaining])
            overflow |= len(chunk) > remaining
    except OSError:
        status = process.poll()
        if status is None:
            killed = False
            try:
                process.kill()
                killed = True
            except OSError:
                pass
            status = process.wait()
            if killed and status < 0:
                return 2, b"", "wrapper_terminated"
        # Capture loss cannot be reported as a successful build.
        if status is None or status == 0:
            status = 2
        return _normalize_exit_status(status), b"", "capture_failure"
    finally:
        if process.stdout is not None:
            process.stdout.close()

    status = _normalize_exit_status(process.wait())
    return status, bytes(captured), "log_too_large" if overflow else None


def _write_summary(path: Path, summary: Mapping[str, object]) -> None:
    """Atomically write only the fixed diagnostic object."""
    temporary = path.with_name(path.name + ".tmp")
    try:
        encoded = json.dumps(summary, sort_keys=True, separators=(",", ":")) + "\n"
        temporary.write_bytes(encoded.encode("utf-8"))
        temporary.replace(path)
    except OSError:
        for candidate in (path, temporary):
            try:
                candidate.unlink(missing_ok=True)
            except OSError:
                pass
        raise


def run_build_command(
    env: Mapping[str, str],
    command: list[str],
    *,
    summary_output: Path | None = None,
    build_attempt: int,
    max_log_bytes: int = _MAX_LOG_BYTES,
) -> int:
    """Run a build silently, writing a sanitized failure summary if requested."""
    status, captured, unavailable_reason = capture_command(
        command, max_bytes=max_log_bytes
    )
    if status == 0:
        return status

    # Overflow still drains and waits for the child. Other capture errors may
    # return wrapper-generated statuses rather than the child's own status.
    normalized_exit_status = status if unavailable_reason in (None, "log_too_large") else None
    log: str | None = None
    if unavailable_reason is None:
        try:
            log = captured.decode("utf-8")
        except UnicodeDecodeError:
            unavailable_reason = "invalid_encoding"
    if summary_output is None:
        if log is not None:
            classify_dependency_resolution_429(log, report_provider=True)
        return status
    try:
        summary = build_diagnostic_summary(
            env,
            report_provider=True,
            log=log,
            build_attempt=build_attempt,
            max_log_bytes=max_log_bytes,
            unavailable_reason=unavailable_reason,
            normalized_exit_status=normalized_exit_status,
        )
        _write_summary(summary_output, summary)
    except (OSError, ValueError):
        print("android_gradle_429: summary_write_failure", file=sys.stderr)
    return status


_INSTRUMENTATION_SCHEMA_VERSION = 2
_INSTRUMENTATION_SUITES = frozenset({
    "android-existing", "android-draft-restore", "android-protected-key", "android-draft-cipher",
})
_INSTRUMENTATION_CATEGORIES = frozenset({
    "android_test_java_file_descriptor_mismatch",
    "android_test_java_compile_failed",
    "android_test_kotlin_compile_failed",
    "dependency_resolution_http_429",
    "gradle_invocation_failed",
    "unknown",
})
_ANDROID_TEST_COMPILER_TASKS = {
    ":app:compileDebugAndroidTestJavaWithJavac": "android_test_java_compile_failed",
    ":app:compileDebugAndroidTestKotlin": "android_test_kotlin_compile_failed",
}
_ANDROID_TEST_JAVA_MISMATCHES = frozenset({
    "FileDescriptor cannot be converted to int",
    "int cannot be converted to FileDescriptor",
})
_ANDROID_JAVAC_TYPE_DIAGNOSTIC = re.compile(
    r"^(?:##\[error\])?.+\.java:\d+: error: incompatible types: (.+)$"
)
_INSTRUMENTATION_UNKNOWN = "unknown"

_JAVAC_ERROR = re.compile(
    r"^(?:##\[error\])?(?:>\s*)?(?:.*[/\\])?([A-Za-z0-9_.$]+\.java):(\d+): error: (.*)$"
)
_JAVAC_SYMBOL = re.compile(
    r"^\s*symbol:\s*([A-Za-z]+)\s+([A-Za-z_$][A-Za-z0-9_$<>.-]*)"
)

# Canonical javac diagnostic heads. Only these established messages are
# emitted; any other compiler/processor text produces no diagnostic entry,
# so free-form payload text can never leave the wrapper via a kind field.
_JAVAC_KIND_HEADS = frozenset({
    "cannot find symbol",
    "incompatible types",
    "cannot access",
    "cannot infer type arguments",
    "method does not override or implement a method from a supertype",
    "no suitable method found for",
    "no suitable constructor found for",
    "no suitable interface found for",
    "unreported exception",
    "already defined",
    "ambiguous method call",
    "class, interface, enum, or record expected",
    "illegal start of expression",
    "not a statement",
    "missing return statement",
    "unreachable statement",
    "duplicate class",
    "interface expected",
    "class expected",
    "incompatible return type",
    "variable expected",
    "method expected",
    "invalid method declaration",
    "bad operand types",
    "bad return type",
    "element value must be a constant expression",
    "cannot apply",
    "inconvertible types",
    "lossy conversion",
    "unclosed character literal",
    "unclosed string literal",
    "cannot assign a value to final variable",
})
_JAVAC_KIND_PREFIXES = (
    "package ",
    "reference to ",
    "inference variable ",
    "exception ",
    "constructor ",
    "functional interfaces cannot have ",
    "cannot find symbol: ",
)


def _javac_kind(message: str) -> str | None:
    """Canonical established javac head for a message, or None."""
    message = message.strip()
    for head in sorted(_JAVAC_KIND_HEADS, key=len, reverse=True):
        if message == head or any(
            message.startswith(head + suffix) for suffix in (" ", "(", ":", ";")
        ):
            return head
    if message.startswith("package ") and " does not exist" in message:
        return "package does not exist"
    for prefix in (
        "reference to",
        "inference variable",
        "exception",
        "constructor",
        "non-static variable",
        "non-static method",
    ):
        if message == prefix or message.startswith(prefix + " "):
            return prefix
    return None


def _java_compile_diagnostics(log: str) -> list[dict[str, object]]:
    """Bounded structured javac sites for androidTest compile failures.

    Emits only a source basename, line number, a canonical allowlisted
    diagnostic kind (a canonical allowlisted head, or "other"), and an
    optional symbol identifier per diagnostic (capped). Directory prefixes
    and unrecognized message text never leave the wrapper.
    """
    lines = _normalized_lines(log)
    diagnostics: list[dict[str, object]] = []
    seen: set[tuple[str, int, str]] = set()
    for index, line in enumerate(lines):
        match = _JAVAC_ERROR.match(line)
        if match is None:
            continue
        file_name, line_number, kind = (
            match.group(1),
            int(match.group(2)),
            match.group(3).strip(),
        )
        # Unrecognized messages keep their site under a fixed generic kind;
        # no free-form compiler text is ever emitted.
        kind = _javac_kind(kind) or "other"
        key = (file_name, line_number, kind)
        if key in seen:
            continue
        seen.add(key)
        symbol = None
        for following in lines[index + 1:index + 4]:
            if _JAVAC_ERROR.match(following) is not None:
                break
            symbol_match = _JAVAC_SYMBOL.match(following)
            if symbol_match is not None:
                symbol = f"{symbol_match.group(1)} {symbol_match.group(2)}"[:80]
                break
        entry: dict[str, object] = {
            "file": file_name,
            "line": line_number,
            "kind": kind,
        }
        if symbol is not None:
            entry["symbol"] = symbol
        diagnostics.append(entry)
        if len(diagnostics) >= 8:
            break
    return diagnostics



def _classify_android_test_compile_failure(lines: list[str]) -> str | None:
    """Classify one complete, exact Android test-compiler failure shape."""
    task_failures = [
        (index, match.group(1))
        for index, line in enumerate(lines)
        if (match := _TASK_FAILURE.fullmatch(line)) is not None
    ]
    sections = _section_indices(lines)
    executions = [
        (index, match.group(1))
        for index, line in enumerate(lines)
        if (match := _EXECUTION_FAILURE.fullmatch(line)) is not None
    ]
    build_failures = _build_failure_indices(lines)
    if (
        len(task_failures) != 1
        or len(sections) != 1
        or len(executions) != 1
        or len(build_failures) != 1
    ):
        return None
    task_index, task = task_failures[0]
    if task not in _ANDROID_TEST_COMPILER_TASKS:
        return None
    section = sections[0]
    execution_index, execution_task = executions[0]
    if (
        execution_task != task
        or not _task_failure_precedes_summary(lines, task_index, section)
        or not section < execution_index < build_failures[0]
    ):
        return None
    category = _ANDROID_TEST_COMPILER_TASKS[task]
    if task == ":app:compileDebugAndroidTestJavaWithJavac":
        type_diagnostics = {
            match.group(1)
            for line in lines[:build_failures[0]]
            if (match := _ANDROID_JAVAC_TYPE_DIAGNOSTIC.fullmatch(line)) is not None
            and match.group(1) in _ANDROID_TEST_JAVA_MISMATCHES
        }
        if type_diagnostics == _ANDROID_TEST_JAVA_MISMATCHES:
            return "android_test_java_file_descriptor_mismatch"
    return category


def _classify_instrumentation_category(log: str, *, report_provider: bool = False) -> str:
    """Map bounded captured output to a fixed allowlisted category.

    Never returns log text, paths, identifiers, or payload data; only one
    fixed enum. Unmatched or incomplete evidence maps to ``unknown``.
    """
    if classify_dependency_resolution_429(log, report_provider=report_provider)[0]:
        return "dependency_resolution_http_429"
    lines = _normalized_lines(log)
    if not any(line for line in lines):
        return _INSTRUMENTATION_UNKNOWN
    compiler_failure = _classify_android_test_compile_failure(lines)
    if compiler_failure is not None:
        return compiler_failure
    for line in lines:
        if (
            line == "FAILURE: Build failed with an exception."
            or _BUILD_FAILURE.fullmatch(line) is not None
            or _TASK_FAILURE.fullmatch(line) is not None
        ):
            return "gradle_invocation_failed"
    return _INSTRUMENTATION_UNKNOWN


def build_instrumentation_failure_summary(
    env: Mapping[str, str],
    *,
    suite: str,
    log: str | None = None,
    unavailable_reason: str | None = None,
) -> dict[str, object]:
    """Build a minimal fixed-field instrumentation failure summary.

    Only fixed fields are emitted: schema version, run ID, attempt, SHA,
    suite ID, and an allowlisted category. Raw log text, paths, source
    identifiers, test payload, package data, and user data are never
    emitted. Unmatched or incomplete evidence maps to ``unknown``. The
    sole structured exception is ``java_diagnostics`` on an androidTest
    javac failure: capped basename/line/kind/symbol sites with directory
    prefixes stripped (see ``_java_compile_diagnostics``).
    """
    if suite not in _INSTRUMENTATION_SUITES:
        raise ValueError
    if unavailable_reason is not None and unavailable_reason not in _UNAVAILABLE_REASONS:
        raise ValueError
    common = {
        "schema_version": _INSTRUMENTATION_SCHEMA_VERSION,
        **run_metadata(env),
        "suite": suite,
    }
    if unavailable_reason is not None or not isinstance(log, str):
        return {**common, "category": _INSTRUMENTATION_UNKNOWN}
    category = _classify_instrumentation_category(log)
    if category not in _INSTRUMENTATION_CATEGORIES:
        category = _INSTRUMENTATION_UNKNOWN
    summary: dict[str, object] = {**common, "category": category}
    if category == "android_test_java_compile_failed":
        diagnostics = _java_compile_diagnostics(log)
        if diagnostics:
            summary["java_diagnostics"] = diagnostics
    return summary


def _write_instrumentation_summary(
    env: Mapping[str, str],
    summary_output: Path | None,
    *,
    suite: str,
    log: str | None,
    unavailable_reason: str | None,
) -> None:
    """Atomically write only the fixed instrumentation failure object."""
    if summary_output is None:
        return
    try:
        summary = build_instrumentation_failure_summary(
            env,
            suite=suite,
            log=log,
            unavailable_reason=unavailable_reason,
        )
        _write_summary(summary_output, summary)
    except (OSError, ValueError):
        print("android_gradle_429: summary_write_failure", file=sys.stderr)


def run_instrumentation_with_429_retries(
    command: list[str],
    *,
    max_attempts: int,
    retry_backoff_seconds: int,
    max_log_bytes: int,
    env: Mapping[str, str] | None = None,
    suite: str | None = None,
    summary_output: Path | None = None,
) -> int:
    """Run instrumentation silently, retrying only a complete pure HTTP-429 failure."""
    if not command or max_attempts < 1 or retry_backoff_seconds < 0 or max_log_bytes < 1:
        print(
            "android_gradle_429: invalid instrumentation configuration",
            file=sys.stderr,
        )
        return 2
    if summary_output is not None:
        if env is None or suite not in _INSTRUMENTATION_SUITES:
            print(
                "android_gradle_429: invalid instrumentation configuration",
                file=sys.stderr,
            )
            return 2

    for attempt in range(1, max_attempts + 1):
        status, captured, unavailable_reason = capture_command(
            command, max_bytes=max_log_bytes
        )
        if status == 0:
            return 0
        if unavailable_reason is not None:
            print(
                "android_gradle_429: instrumentation capture unavailable; not retrying",
                file=sys.stderr,
            )
            if summary_output is not None:
                assert env is not None and suite is not None
                _write_instrumentation_summary(
                    env,
                    summary_output,
                    suite=suite,
                    log=None,
                    unavailable_reason=unavailable_reason,
                )
            return status
        try:
            log = captured.decode("utf-8")
        except UnicodeDecodeError:
            print(
                "android_gradle_429: instrumentation output encoding unavailable; not retrying",
                file=sys.stderr,
            )
            if summary_output is not None:
                assert env is not None and suite is not None
                _write_instrumentation_summary(
                    env,
                    summary_output,
                    suite=suite,
                    log=None,
                    unavailable_reason="invalid_encoding",
                )
            return status
        category = _classify_instrumentation_category(log, report_provider=True)
        if category != "dependency_resolution_http_429":
            print(
                f"android_gradle_429: instrumentation failure category={category}; not retrying",
                file=sys.stderr,
            )
            if summary_output is not None:
                assert env is not None and suite is not None
                _write_instrumentation_summary(
                    env, summary_output, suite=suite, log=log, unavailable_reason=None
                )
            return status
        if attempt == max_attempts:
            print(
                "android_gradle_429: pure dependency-resolution HTTP 429 retry limit reached",
                file=sys.stderr,
            )
            if summary_output is not None:
                assert env is not None and suite is not None
                _write_instrumentation_summary(
                    env, summary_output, suite=suite, log=log, unavailable_reason=None
                )
            return status
        print(
            "android_gradle_429: pure dependency-resolution HTTP 429; retrying after backoff",
            file=sys.stderr,
        )
        time.sleep(retry_backoff_seconds * attempt)
    return 2


def _instrumentation_main(argv: list[str]) -> int:
    parser = argparse.ArgumentParser(
        description="Run Android instrumentation with bounded, non-forwarding capture",
        allow_abbrev=False,
    )
    parser.add_argument("--max-attempts", type=int, required=True)
    parser.add_argument("--retry-backoff-seconds", type=int, required=True)
    parser.add_argument("--max-log-bytes", type=int, required=True)
    parser.add_argument("--suite", choices=sorted(_INSTRUMENTATION_SUITES))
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
    if args.suite is not None and args.suite not in _INSTRUMENTATION_SUITES:
        parser.error("--suite must be an allowlisted instrumentation suite")
    return run_instrumentation_with_429_retries(
        command,
        max_attempts=args.max_attempts,
        retry_backoff_seconds=args.retry_backoff_seconds,
        max_log_bytes=args.max_log_bytes,
        env=os.environ if args.summary_output is not None else None,
        suite=args.suite,
        summary_output=args.summary_output,
    )


def _run_main(argv: list[str]) -> int:
    parser = argparse.ArgumentParser(
        description="Run a build with bounded, non-forwarding diagnostic capture",
        allow_abbrev=False,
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
        os.environ,
        command,
        summary_output=args.summary_output,
        build_attempt=args.build_attempt,
        max_log_bytes=args.max_log_bytes,
    )


def _diagnostic_family(log: str, failure_class: str) -> str:
    """Derive a fixed family from bounded failure structure, never log content."""
    if failure_class != "unknown":
        return _DIAGNOSTIC_FAMILY_RECOGNIZED
    lines = _normalized_lines(log)
    task_markers, markers = _collect_failure_markers(lines)
    if task_markers:
        return _DIAGNOSTIC_FAMILY_TASKFUL_UNRECOGNIZED
    if not markers:
        return _DIAGNOSTIC_FAMILY_NO_MARKER

    sections = _section_indices(lines)
    if len(sections) != 1:
        return _DIAGNOSTIC_FAMILY_TASKLESS_GENERIC
    section = sections[0]
    cause_lines = _cause_lines_after(lines, section)
    if not cause_lines:
        return _DIAGNOSTIC_FAMILY_TASKLESS_GENERIC
    if _CONFIGURATION_LIKE.match(cause_lines[0]):
        if any(not line.startswith("> ") for line in cause_lines[1:]):
            return _DIAGNOSTIC_FAMILY_TASKLESS_GENERIC
        return _DIAGNOSTIC_FAMILY_TASKLESS_CONFIG
    if _EXECUTION_LIKE.match(cause_lines[0]):
        hint = _classify_taskless_execution(lines, markers)
        if hint is not None:
            return hint
        return _DIAGNOSTIC_FAMILY_TASKLESS_EXECUTION
    return _DIAGNOSTIC_FAMILY_TASKLESS_GENERIC


# Bounded path signal for failure causes: single/double-quoted POSIX absolute
# paths (spaces allowed, closing quote required on the same line), POSIX
# absolute with at least two segments, ~/ with at least one segment after,
# or a Windows drive path; preceded by start or whitespace/quote/paren/equals/
# colon. Relative paths (a/b), task paths (:app:assembleDebug), and plain
# words never match.
_FAILURE_CAUSE_PATH = re.compile(
    r"(?:^|[\s'\"(=:])(?:'/[^'\n]*'|\"/[^\n\"]*\"|/[^\s/'\":]+(?:/[^\s/'\":]+)+|~/[^\s/'\":]+(?:/[^\s/'\":]+)*|[A-Za-z]:\\[^\s'\"]+)"
)


def _failure_summary_shape(log: str) -> dict[str, object]:
    """Return a bounded failure-summary shape, never task names or log text.

    Only fixed enums, counts, and flags are emitted; no raw log text, task
    names, or paths leave this helper.
    """
    lines = _normalized_lines(log)
    sections = _section_indices(lines)
    if not sections:
        return {
            "what_went_wrong_present": False,
            "cause_detail_lines": 0,
            "cause_shape": "none",
            "cause_contains_path": False,
            "nested_cause_present": False,
        }
    section = sections[-1]
    cause_lines: list[str] = []
    for line in lines[section + 1 :]:
        if line == "* Try:" or _BUILD_FAILURE.fullmatch(line):
            break
        if line:
            cause_lines.append(line)
    if not cause_lines:
        return {
            "what_went_wrong_present": True,
            "cause_detail_lines": 0,
            "cause_shape": "empty",
            "cause_contains_path": False,
            "nested_cause_present": False,
        }
    first = cause_lines[0]
    if first.startswith("Execution failed for task"):
        shape = "execution_failed_for_task"
    elif first.startswith("Could not resolve") or first.startswith("Could not determine"):
        shape = "could_not_resolve"
    elif first.startswith("Failed"):
        shape = "failed"
    elif first.startswith("A problem occurred"):
        shape = "problem_evaluating"
    else:
        shape = "other"
    contains_path = any(
        _FAILURE_CAUSE_PATH.search(line) is not None for line in cause_lines
    )
    nested = any(
        line.startswith("> ") or "Caused by:" in line for line in cause_lines
    )
    return {
        "what_went_wrong_present": True,
        "cause_detail_lines": len(cause_lines),
        "cause_shape": shape,
        "cause_contains_path": contains_path,
        "nested_cause_present": nested,
    }


def _diagnostic_signals(log: str) -> list[str]:
    """Return bounded fixed enums from canonical Kotlin compiler error lines."""
    found: set[str] = set()
    for line in _iter_normalized_lines(log):
        if not line.startswith("e:"):
            continue
        found.add(_DIAGNOSTIC_SIGNAL_GENERIC)
        payload = line[2:].strip().lower()
        location_end = None
        for location in _KOTLIN_DIAGNOSTIC_LOCATION.finditer(payload):
            location_end = location.end()
        message = payload[location_end:].strip() if location_end is not None else payload
        if re.match(r"^unresolved reference\b", message):
            found.add(_DIAGNOSTIC_SIGNAL_UNRESOLVED_REFERENCE)
        if re.match(r"^(?:argument )?type mismatch\b", message):
            found.add(_DIAGNOSTIC_SIGNAL_TYPE_MISMATCH)
        if (
            "overload resolution ambiguity" in message
            or message.startswith("no applicable candidate")
            or (
                message.startswith("none of the following")
                and ("applicable" in message or "can be called" in message)
            )
        ):
            found.add(_DIAGNOSTIC_SIGNAL_OVERLOAD_RESOLUTION)
        if any(
            marker in message
            for marker in (
                "incompatible classes were found in dependencies",
                "pre-release version",
                "prerelease version",
                "binary version of its metadata",
                "incompatible version of kotlin",
            )
        ):
            found.add(_DIAGNOSTIC_SIGNAL_METADATA_INCOMPATIBILITY)
        if message.startswith("syntax error") or message.startswith("expecting"):
            found.add(_DIAGNOSTIC_SIGNAL_SYNTAX_ERROR)
        if any(
            marker in message
            for marker in (
                "internal compiler error",
                "exception while analyzing",
                "compiler crashed",
                "compiler crash:",
            )
        ):
            found.add(_DIAGNOSTIC_SIGNAL_COMPILER_CRASH)
    return sorted(signal for signal in found if signal in _DIAGNOSTIC_SIGNALS_ALLOWED)


def _has_path_sequence(parts: list[str], sequence: tuple[str, ...]) -> bool:
    """Return True when `sequence` appears as consecutive path components."""
    if len(sequence) > len(parts):
        return False
    return any(
        parts[index : index + len(sequence)] == list(sequence)
        for index in range(len(parts) - len(sequence) + 1)
    )


def _normalize_kotlin_path(path_part: str) -> tuple[str, list[str]] | None:
    """Normalize one Kotlin diagnostic path or return None when redacted."""
    if not path_part:
        return None
    lowered_full = path_part.lower()
    if lowered_full.startswith("file:"):
        path_remainder = path_part[len("file:"):].strip()
        if not path_remainder:
            return None
        normalized = path_remainder.lower().replace("\\", "/").strip().strip("'\"").strip()
    else:
        if "://" in path_part:
            return None
        normalized = lowered_full.replace("\\", "/").strip().strip("'\"").strip()
    if not normalized:
        return None
    # Split into exact components so that `myapp` never matches the
    # Android `app` root via a substring. Empty and `.` segments (from a
    # leading `/` or `./` prefix, or a `file:///` remainder) are ignored.
    parts = [segment for segment in normalized.split("/") if segment not in ("", ".")]
    return (normalized, parts)


def _parse_kotlin_diagnostic_line(location_text: str) -> int | None:
    """Return the bounded 1-based line from a location match or None."""
    match = re.search(r"\d+", location_text)
    if match is None:
        return None
    try:
        line_no = int(match.group(0))
    except ValueError:
        return None
    if not 1 <= line_no <= _MAX_DIAGNOSTIC_SOURCE_LINE:
        return None
    return line_no


def _source_id_for_kotlin_parts(normalized: str, parts: list[str]) -> str:
    """Map normalized Kotlin parts to a fixed allowlisted source ID."""
    if normalized.endswith(".kt") and _has_path_sequence(
        parts, ("app", "src", "main", "kotlin")
    ):
        basename = parts[-1] if parts else normalized.rsplit("/", 1)[-1]
        mapped = _DIAGNOSTIC_SOURCE_BASENAME_TO_ID.get(basename)
        canonical_path = (*_DIAGNOSTIC_MAIN_SOURCE_PATH, basename)
        if mapped is not None and _has_path_sequence(parts, canonical_path):
            return mapped
    return _DIAGNOSTIC_SOURCE_ID_UNKNOWN


def _parse_kotlin_e_location(
    payload: str,
) -> tuple[str | None, list[str] | None, int | None, str] | None:
    """Share canonical `e:` location parsing across scope/site/kind signals.

    Return `(normalized_or_None, parts_or_None, line_or_None, message)` for a
    payload containing a canonical Kotlin location separator, or None when no
    canonical separator exists. A valid separator with an unparseable path
    yields `(None, None, line_or_None, message)`; an out-of-bounds or missing
    line yields `line_or_None=None` so callers needing bounded lines can
    fail closed while scope-only callers still classify the path.
    """
    location = _KOTLIN_DIAGNOSTIC_LOCATION.search(payload)
    if location is None:
        return None
    path_part = payload[:location.start()].strip().strip("'\"").strip()
    message = payload[location.end():].strip()
    line_no = _parse_kotlin_diagnostic_line(location.group(0))
    normalized_parts = _normalize_kotlin_path(path_part)
    if normalized_parts is None:
        return (None, None, line_no, message)
    normalized, parts = normalized_parts
    return (normalized, parts, line_no, message)


def _classify_unresolved_reference_kind(message: str) -> str | None:
    """Return a fixed kind for a bounded legacy or Kotlin 2 message form."""
    normalized = message.strip().lower()
    match = re.fullmatch(
        r"unresolved reference:\s*([a-z_][a-z0-9_]*)", normalized
    )
    if match is None:
        match = re.fullmatch(
            r"unresolved reference\s+'([a-z_][a-z0-9_]*)'\.", normalized
        )
    if match is None:
        return None
    return _DIAGNOSTIC_REFERENCE_TOKEN_TO_KIND.get(
        match.group(1), _DIAGNOSTIC_REFERENCE_KIND_OTHER
    )


def _diagnostic_source_scopes(log: str) -> list[str]:
    """Return bounded fixed scopes from canonical Kotlin `e:` locations only."""
    found: set[str] = set()
    for line in _iter_normalized_lines(log):
        if not line.startswith("e:"):
            continue
        payload = line[2:].strip()
        if not payload:
            found.add(_DIAGNOSTIC_SCOPE_UNKNOWN)
            continue
        parsed = _parse_kotlin_e_location(payload)
        if parsed is None:
            found.add(_DIAGNOSTIC_SCOPE_UNKNOWN)
            continue
        normalized, parts, _line_no, _message = parsed
        if normalized is None or parts is None:
            found.add(_DIAGNOSTIC_SCOPE_UNKNOWN)
            continue
        normalized, parts = normalized, parts
        if normalized.endswith(".kts"):
            # Only plausible Gradle Kotlin-DSL filenames count as Gradle
            # scripts: any `*.gradle.kts` basename (covers
            # `build.gradle.kts`, `settings.gradle.kts`, convention plugins,
            # init scripts). Any other `.kts` is a plain Kotlin script and is
            # classified conservatively without leaking its path.
            basename = parts[-1] if parts else normalized.rsplit("/", 1)[-1]
            if basename.endswith(".gradle.kts"):
                found.add(_DIAGNOSTIC_SCOPE_GRADLE_SCRIPT)
            else:
                found.add(_DIAGNOSTIC_SCOPE_OTHER_KOTLIN)
        elif normalized.endswith(".kt"):
            if _has_path_sequence(parts, ("app", "src", "androidtest", "kotlin")):
                found.add(_DIAGNOSTIC_SCOPE_ANDROID_TEST_KOTLIN)
            elif _has_path_sequence(parts, ("app", "src", "test", "kotlin")):
                found.add(_DIAGNOSTIC_SCOPE_TEST_KOTLIN)
            elif _has_path_sequence(parts, ("app", "src", "main", "kotlin")):
                found.add(_DIAGNOSTIC_SCOPE_MAIN_KOTLIN)
            else:
                found.add(_DIAGNOSTIC_SCOPE_OTHER_KOTLIN)
        else:
            found.add(_DIAGNOSTIC_SCOPE_UNKNOWN)
    return sorted(scope for scope in found if scope in _DIAGNOSTIC_SCOPES_ALLOWED)


def _diagnostic_source_sites(log: str) -> list[dict[str, object]]:
    """Return capped, deduped, sorted redacted sites from `e:` locations."""
    found: set[tuple[str, int]] = set()
    for line in _iter_normalized_lines(log):
        if not line.startswith("e:"):
            continue
        payload = line[2:].strip()
        if not payload:
            continue
        parsed = _parse_kotlin_e_location(payload)
        if parsed is None:
            continue
        normalized, parts, line_no, _message = parsed
        if line_no is None:
            continue
        if normalized is None or parts is None:
            found.add((_DIAGNOSTIC_SOURCE_ID_UNKNOWN, line_no))
            continue
        found.add((_source_id_for_kotlin_parts(normalized, parts), line_no))
    ordered = sorted(found)
    capped = ordered[:_MAX_DIAGNOSTIC_SOURCE_SITES]
    return [
        {"source_id": source_id, "line": line_no}
        for source_id, line_no in capped
        if source_id in _DIAGNOSTIC_SOURCE_IDS_ALLOWED
    ]


def _diagnostic_reference_kinds(log: str) -> list[dict[str, object]]:
    """Return capped, deduped, sorted redacted unresolved-reference kinds.

    Only canonical Kotlin `e:` lines with a valid bounded location and a
    canonical unresolved-reference message contribute records. The emitted
    `kind` is always a fixed allowlisted enum; raw identifiers, paths,
    message text, and logs are never emitted.
    """
    found: set[tuple[str, int, str]] = set()
    for line in _iter_normalized_lines(log):
        if not line.startswith("e:"):
            continue
        payload = line[2:].strip()
        if not payload:
            continue
        parsed = _parse_kotlin_e_location(payload)
        if parsed is None:
            continue
        normalized, parts, line_no, message = parsed
        if line_no is None:
            continue
        kind = _classify_unresolved_reference_kind(message)
        if kind is None:
            continue
        if kind not in _DIAGNOSTIC_REFERENCE_KINDS_ALLOWED:
            continue
        if normalized is None or parts is None:
            source_id = _DIAGNOSTIC_SOURCE_ID_UNKNOWN
        else:
            source_id = _source_id_for_kotlin_parts(normalized, parts)
        if source_id not in _DIAGNOSTIC_SOURCE_IDS_ALLOWED:
            continue
        found.add((source_id, line_no, kind))
    ordered = sorted(found)
    capped = ordered[:_MAX_DIAGNOSTIC_REFERENCE_KINDS]
    return [
        {"source_id": source_id, "line": line_no, "kind": kind}
        for source_id, line_no, kind in capped
        if source_id in _DIAGNOSTIC_SOURCE_IDS_ALLOWED
        and kind in _DIAGNOSTIC_REFERENCE_KINDS_ALLOWED
    ]


def build_diagnostic_summary(
    env: Mapping[str, str], *, log: str | None, build_attempt: int, max_log_bytes: int = _MAX_LOG_BYTES,
    unavailable_reason: str | None = None, normalized_exit_status: int | None = None,
    report_provider: bool = False,
) -> dict[str, object]:
    """Build a fixed-schema (v8) summary; never return task names or log text.

    The available branch adds only a bounded failure-summary shape (fixed
    enums, counts, and flags); no raw log text, task names, or paths are
    ever returned.
    """
    if (not isinstance(build_attempt, int) or build_attempt < 1
            or not isinstance(max_log_bytes, int) or max_log_bytes < 1):
        raise ValueError
    if unavailable_reason is not None and unavailable_reason not in _UNAVAILABLE_REASONS:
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
            **common,
            "availability": "unavailable",
            "reason": unavailable_reason,
            "failure_class": "unknown",
            "classification_basis": "unavailable",
            "diagnostic_family": _DIAGNOSTIC_FAMILY_UNAVAILABLE,
            "diagnostic_signals": [],
            "diagnostic_source_scopes": [],
            "diagnostic_source_sites": [],
            "diagnostic_reference_kinds": [],
            "retryable_http_429": False,
        }
    if not isinstance(log, str):
        raise ValueError
    retryable, _ = classify_dependency_resolution_429(log, report_provider=report_provider)
    failure_class, basis = classify_build_failure(log)
    shape = _failure_summary_shape(log)
    return {
        **common,
        "availability": "available",
        "reason": None if failure_class != "unknown" else "unclassified_failure",
        "failure_class": failure_class,
        "classification_basis": basis,
        "diagnostic_family": _diagnostic_family(log, failure_class),
        "diagnostic_signals": _diagnostic_signals(log),
        "diagnostic_source_scopes": _diagnostic_source_scopes(log),
        "diagnostic_source_sites": _diagnostic_source_sites(log),
        "diagnostic_reference_kinds": _diagnostic_reference_kinds(log),
        "retryable_http_429": retryable,
        "what_went_wrong_present": shape["what_went_wrong_present"],
        "cause_detail_lines": shape["cause_detail_lines"],
        "cause_shape": shape["cause_shape"],
        "cause_contains_path": shape["cause_contains_path"],
        "nested_cause_present": shape["nested_cause_present"],
    }


def is_dependency_resolution_429(log: str) -> bool:
    """Return true only for a single, fully classified Gradle HTTP-429 failure."""
    return classify_dependency_resolution_429(log)[0]


def _retryable_main(argv: list[str]) -> int:
    parser = argparse.ArgumentParser(allow_abbrev=False)
    parser.add_argument("--build-attempt", type=int, required=True)
    parser.add_argument("--min-mtime", type=int, default=None,
                        help="require the summary to have been written at or after this epoch second")
    parser.add_argument("summary", type=Path)
    args = parser.parse_args(argv)
    try:
        if args.min_mtime is not None and args.summary.stat().st_mtime < args.min_mtime:
            return 1
        report = json.loads(args.summary.read_text(encoding="utf-8"))
        metadata = run_metadata(os.environ)
    except (OSError, ValueError):
        return 1
    if not isinstance(report, dict):
        return 1
    return int(not (
        report.get("schema_version") == _SUMMARY_SCHEMA_VERSION
        and report.get("build_attempt") == args.build_attempt
        and all(report.get(key) == value for key, value in metadata.items())
        and report.get("availability") == "available"
        and report.get("retryable_http_429") is True
    ))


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
        try:
            summary = build_diagnostic_summary(
                os.environ,
                log=log,
                build_attempt=args.build_attempt,
                max_log_bytes=args.max_log_bytes,
                unavailable_reason=unavailable_reason,
            )
            _write_summary(args.summary_output, summary)
        except (OSError, ValueError):
            print("android_gradle_429: summary_write_failure", file=sys.stderr)
            return 2

    if unavailable_reason is not None:
        print(f"android_gradle_429: {reason}", file=sys.stderr)
        return 2
    print(f"android_gradle_429: {reason}")
    return 0 if retryable else 1


if __name__ == "__main__":
    raise SystemExit(main(sys.argv))
