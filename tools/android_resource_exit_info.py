"""Summarize Android process-exit facts without retaining device text."""
from __future__ import annotations

import re

_MAX_EXIT_INFO_BYTES = 128 * 1024
_ENTRY = re.compile(
    r"(?ms)^\s*ApplicationExitInfo\s+#\d+:\s*(.*?)(?=^\s*ApplicationExitInfo\s+#\d+:|\Z)"
)
_PID = re.compile(r"(?:^|\s)pid\s*=\s*(\d{1,10})(?=\s|$)")
_REASON = re.compile(r"(?:^|\s)reason\s*=\s*(\d{1,3})(?=\s|$)")
_STATUS = re.compile(r"(?:^|\s)status\s*=\s*(-?\d{1,10})(?=\s|$)")

# Android 15 DebugUtils.sizeValueToString suffixes used by exit-info dumps.
_SIZE_VALUE = r"\d{1,8}(?:\.\d{1,2})?(?:KB|MB|GB|TB|PB)?"

# ApplicationExitInfo reason constants. Keep display strings out of the parser:
# Android renders crash names such as "APP CRASH(NATIVE)" with nested parens.
_REASON_CODES = {
    1: "other",  # EXIT_SELF
    2: "other",  # SIGNALED
    3: "low_memory",
    4: "java_crash",
    5: "native_crash",
    6: "anr",
    7: "other",  # INITIALIZATION_FAILURE
    8: "other",  # PERMISSION_CHANGE
    9: "resource_limit",
    10: "other",  # USER_REQUESTED
    11: "other",  # USER_STOPPED
    12: "other",  # DEPENDENCY_DIED
    13: "other",  # OTHER
    14: "other",  # FREEZER
    15: "other",  # PACKAGE_STATE_CHANGE
    16: "other",  # PACKAGE_UPDATED
    17: "resource_limit",  # MEMORY_LIMITER
}


def _empty_summary() -> dict[str, str | int | None]:
    return {
        "reason": "unknown",
        "status_code": None,
        "pss_display": None,
        "rss_display": None,
    }


def _single_match(pattern: re.Pattern[str], record: str) -> re.Match[str] | None:
    matches = list(pattern.finditer(record))
    return matches[0] if len(matches) == 1 else None


def summarize_process_exit(output: str, process_id: int) -> dict[str, str | int | None]:
    """Return only fixed reason, numeric status, and bounded memory display values.

    Android's `dumpsys activity exit-info` includes descriptions and other
    mutable device text. PSS/RSS are rounded displays of Android's last sampled
    values, not exact measurements at process death.
    """
    if type(output) is not str or type(process_id) is not int or process_id <= 0:
        return _empty_summary()
    try:
        if len(output.encode("utf-8")) > _MAX_EXIT_INFO_BYTES:
            return _empty_summary()
    except UnicodeEncodeError:
        return _empty_summary()

    for match in _ENTRY.finditer(output):
        # Description is mutable free text and follows the structured fields.
        record = match.group(1).split(" description=", 1)[0]
        pid = _single_match(_PID, record)
        if pid is None or int(pid.group(1)) != process_id:
            continue
        reason = _single_match(_REASON, record)
        if reason is None:
            return _empty_summary()
        category = _REASON_CODES.get(int(reason.group(1)))
        if category is None:
            return _empty_summary()

        status_match = _single_match(_STATUS, record)
        status_code = None
        if status_match is not None:
            candidate = int(status_match.group(1))
            if -(2**31) <= candidate < 2**31:
                status_code = candidate

        def display_size(field: str) -> str | None:
            pattern = re.compile(rf"(?:^|\s){field}\s*=\s*({_SIZE_VALUE})(?=\s|$)")
            value = _single_match(pattern, record)
            return value.group(1) if value is not None else None

        return {
            "reason": category,
            "status_code": status_code,
            "pss_display": display_size("pss"),
            "rss_display": display_size("rss"),
        }
    return _empty_summary()
