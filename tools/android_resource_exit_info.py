"""Classify one Android process-exit record without retaining device text."""
from __future__ import annotations

import re

_MAX_EXIT_INFO_BYTES = 128 * 1024
_ENTRY = re.compile(
    r"(?ms)^\s*ApplicationExitInfo\s+#\d+:\s*(.*?)(?=^\s*ApplicationExitInfo\s+#\d+:|\Z)"
)
_PID = re.compile(r"\bpid\s*=\s*(\d+)\b")
_REASON = re.compile(r"\breason\s*=\s*(\d{1,3})\b")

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


def summarize_process_exit(output: str, process_id: int) -> str:
    """Return a fixed reason only for a record matching the failed test PID.

    Android's `dumpsys activity exit-info` includes descriptions and other
    mutable device text. This parser uses only the PID and numeric reason code,
    returning no source text or process details.
    """
    if type(output) is not str or type(process_id) is not int or process_id <= 0:
        return "unknown"
    try:
        if len(output.encode("utf-8")) > _MAX_EXIT_INFO_BYTES:
            return "unknown"
    except UnicodeEncodeError:
        return "unknown"

    for match in _ENTRY.finditer(output):
        record = match.group(1)
        pid = _PID.search(record)
        if pid is None or int(pid.group(1)) != process_id:
            continue
        reason = _REASON.search(record)
        if reason is None:
            return "unknown"
        return _REASON_CODES.get(int(reason.group(1)), "unknown")
    return "unknown"
