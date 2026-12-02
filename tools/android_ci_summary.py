"""Write fixed-field Android CI stage outcomes without reading job logs."""
from __future__ import annotations

import argparse
import json
import os
import re
from pathlib import Path
from typing import Mapping

STATUSES = frozenset({"success", "failure", "cancelled", "skipped", "unknown"})
STAGE_ENV = {
    "checkout": "KOTOHA_ANDROID_STAGE_CHECKOUT",
    "flutter_setup": "KOTOHA_ANDROID_STAGE_FLUTTER_SETUP",
    "java_setup": "KOTOHA_ANDROID_STAGE_JAVA_SETUP",
    "gradle_dependency_cache_restore": "KOTOHA_ANDROID_STAGE_GRADLE_DEPENDENCY_CACHE_RESTORE",
    "gradle_wrapper_cache_restore": "KOTOHA_ANDROID_STAGE_GRADLE_WRAPPER_CACHE_RESTORE",
    "dependencies": "KOTOHA_ANDROID_STAGE_DEPENDENCIES",
    "build": "KOTOHA_ANDROID_STAGE_BUILD",
    "gradle_dependency_cache_save": "KOTOHA_ANDROID_STAGE_GRADLE_DEPENDENCY_CACHE_SAVE",
    "gradle_dependency_cache_partial_save": "KOTOHA_ANDROID_STAGE_GRADLE_DEPENDENCY_CACHE_PARTIAL_SAVE",
    "gradle_wrapper_cache_save": "KOTOHA_ANDROID_STAGE_GRADLE_WRAPPER_CACHE_SAVE",
    "gradle_wrapper_cache_partial_save": "KOTOHA_ANDROID_STAGE_GRADLE_WRAPPER_CACHE_PARTIAL_SAVE",
    "emulator_boot": "KOTOHA_ANDROID_STAGE_EMULATOR_BOOT",
    "existing_instrumentation": "KOTOHA_ANDROID_STAGE_EXISTING_INSTRUMENTATION",
    "protected_key_instrumentation": "KOTOHA_ANDROID_STAGE_PROTECTED_KEY_INSTRUMENTATION",
    "emulator_stop_step": "KOTOHA_ANDROID_STAGE_EMULATOR_STOP_STEP",
}


def _positive_integer(value: str | None) -> int:
    if value is None or not re.fullmatch(r"[1-9][0-9]{0,19}", value):
        raise ValueError
    return int(value)


def _status(value: str | None) -> str:
    if value is None or value == "":
        return "unknown"
    if value not in STATUSES:
        raise ValueError
    return value


def build_summary(env: Mapping[str, str]) -> dict[str, object]:
    """Return only validated, allowlisted CI metadata and stage outcomes."""
    run_id = _positive_integer(env.get("KOTOHA_GITHUB_RUN_ID"))
    attempt = _positive_integer(env.get("KOTOHA_GITHUB_RUN_ATTEMPT"))
    sha = env.get("KOTOHA_GITHUB_SHA", "")
    if not re.fullmatch(r"(?:[0-9a-f]{40}|[0-9a-f]{64})", sha):
        raise ValueError
    return {
        "schema_version": 1,
        "run_id": run_id,
        "attempt": attempt,
        "sha": sha,
        "job_status_at_capture": _status(env.get("KOTOHA_ANDROID_JOB_STATUS")),
        "stages": {
            name: _status(env.get(env_name))
            for name, env_name in STAGE_ENV.items()
        },
    }


def write_summary(output: str | Path, env: Mapping[str, str]) -> None:
    summary = build_summary(env)
    Path(output).write_text(
        json.dumps(summary, sort_keys=True, separators=(",", ":")) + "\n",
        encoding="utf-8",
    )


def main() -> int:
    parser = argparse.ArgumentParser(add_help=True)
    parser.add_argument("--output", required=True)
    args = parser.parse_args()
    try:
        write_summary(args.output, os.environ)
    except (OSError, ValueError):
        parser.exit(2, "Unable to write sanitized Android CI stage summary\n")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
