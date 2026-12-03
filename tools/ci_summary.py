"""Write the fixed schema for sanitized CI stage outcomes without reading logs."""
from __future__ import annotations

import argparse
import json
import os
import re
from pathlib import Path
from typing import Mapping, Sequence

STATUSES = frozenset({"success", "failure", "cancelled", "skipped", "unknown"})


def _positive_integer(value: str) -> int:
    if not re.fullmatch(r"[1-9][0-9]{0,19}", value):
        raise ValueError
    return int(value)


def _status(value: str) -> str:
    if value == "":
        return "unknown"
    if value not in STATUSES:
        raise ValueError
    return value


def run_metadata(env: Mapping[str, str]) -> dict[str, object]:
    """Validate the run identity shared by CI summaries."""
    sha = env.get("KOTOHA_GITHUB_SHA", "")
    if not re.fullmatch(r"(?:[0-9a-f]{40}|[0-9a-f]{64})", sha):
        raise ValueError
    return {
        "run_id": _positive_integer(env.get("KOTOHA_GITHUB_RUN_ID", "")),
        "attempt": _positive_integer(env.get("KOTOHA_GITHUB_RUN_ATTEMPT", "")),
        "sha": sha,
    }


def build_summary(
    env: Mapping[str, str], *, stages: Sequence[str], stage_prefix: str, job_status_env: str
) -> dict[str, object]:
    """Return only validated metadata and outcomes for the configured stages."""
    return {
        "schema_version": 1,
        **run_metadata(env),
        "job_status_at_capture": _status(env.get(job_status_env, "")),
        "stages": {
            stage: _status(env.get(f"{stage_prefix}{stage.upper()}", ""))
            for stage in stages
        },
    }


def main(*, stages: Sequence[str], stage_prefix: str, job_status_env: str) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--output", required=True)
    args = parser.parse_args()
    try:
        summary = build_summary(
            os.environ, stages=stages, stage_prefix=stage_prefix, job_status_env=job_status_env
        )
        encoded = json.dumps(summary, sort_keys=True, separators=(",", ":")) + "\n"
        Path(args.output).write_bytes(encoded.encode("utf-8"))
    except (OSError, ValueError):
        parser.exit(2, "Unable to write sanitized CI stage summary\n")
    return 0
