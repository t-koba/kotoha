"""Write Windows CI outcomes from allowlisted metadata, without reading logs."""
from __future__ import annotations

import argparse
import json
import os
import re
from pathlib import Path
from typing import Mapping

STATUSES = frozenset({"success", "failure", "cancelled", "skipped", "unknown"})
STAGES = (
    "checkout",
    "flutter_setup",
    "enable_desktop",
    "dependencies",
    "dpapi_test",
    "key_initializer_test",
    "draft_aead_test",
    "draft_file_backend_test",
    "text_export_test",
    "disk_read_decode_profile",
    "import_summary_test",
    "debug_build",
    "release_build",
    "import_capture",
    "import_upload",
    "runtime_provider_capture",
    "runtime_provider_upload",
)


def _positive_integer(value: str) -> int:
    if not re.fullmatch(r"[1-9][0-9]{0,19}", value):
        raise ValueError
    return int(value)


def _status(value: str) -> str:
    if value not in STATUSES:
        raise ValueError
    return value


def build_summary(env: Mapping[str, str]) -> dict[str, object]:
    sha = env.get("KOTOHA_GITHUB_SHA", "")
    if not re.fullmatch(r"(?:[0-9a-f]{40}|[0-9a-f]{64})", sha):
        raise ValueError
    return {
        "schema_version": 1,
        "run_id": _positive_integer(env.get("KOTOHA_GITHUB_RUN_ID", "")),
        "attempt": _positive_integer(env.get("KOTOHA_GITHUB_RUN_ATTEMPT", "")),
        "sha": sha,
        "job_status_at_capture": _status(env.get("KOTOHA_WINDOWS_JOB_STATUS", "")),
        "stages": {
            stage: _status(env.get(f"KOTOHA_WINDOWS_STAGE_{stage.upper()}") or "unknown")
            for stage in STAGES
        },
    }


def write_summary(output: str | Path, env: Mapping[str, str]) -> None:
    summary = build_summary(env)
    Path(output).write_text(
        json.dumps(summary, separators=(",", ":")) + "\n",
        encoding="utf-8",
    )


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--output", required=True)
    args = parser.parse_args()
    try:
        write_summary(args.output, os.environ)
    except (OSError, ValueError):
        parser.exit(2, "Unable to write sanitized Windows CI stage summary\n")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
