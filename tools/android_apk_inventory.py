#!/usr/bin/env python3
"""Write a metadata-only inventory of Android APK native and license members."""

from __future__ import annotations

import argparse
import hashlib
import json
import re
import stat
import sys
from tempfile import NamedTemporaryFile
from pathlib import Path
from zipfile import BadZipFile, ZipFile

from tools.android_runtime_link import runtime_link
from tools.check_android_runtime_library import RUNTIME_LIBRARY

LICENSE_PREFIX = "assets/flutter_assets/assets/licenses/"
MAX_MEMBER_BYTES = 128 * 1024 * 1024


def _sha256(stream, copy=None) -> tuple[int, str]:
    digest = hashlib.sha256()
    size = 0
    while chunk := stream.read(1024 * 1024):
        size += len(chunk)
        digest.update(chunk)
        if copy is not None:
            copy.write(chunk)
    return size, digest.hexdigest()


def _member(archive: ZipFile, info, copy=None) -> dict[str, object]:
    mode = (info.external_attr >> 16) & 0xFFFF
    if stat.S_IFMT(mode) == stat.S_IFLNK or info.file_size > MAX_MEMBER_BYTES:
        raise ValueError(f"invalid selected APK member: {info.filename}")
    with archive.open(info) as stream:
        size, digest = _sha256(stream, copy)
    if size != info.file_size or size > MAX_MEMBER_BYTES:
        raise ValueError(f"invalid selected APK member: {info.filename}")
    return {"path": info.filename, "size_bytes": size, "sha256": digest}


def build_inventory(
    apk: Path, *, source_sha: str, run_id: str, run_attempt: str,
    required_license_assets: tuple[str, ...] = (), link_evidence: Path | None = None,
) -> dict:
    """Hash the APK and selected members without copying their bytes to the report."""
    if not apk.is_file() or apk.is_symlink():
        raise ValueError("APK must be a non-symlink regular file")
    if not re.fullmatch(r"(?:[0-9a-f]{40}|[0-9a-f]{64})", source_sha):
        raise ValueError("source SHA must be lowercase 40- or 64-character hex")
    if not run_id.isascii() or not run_id.isdigit():
        raise ValueError("run id must contain decimal digits only")
    if not run_attempt.isascii() or not run_attempt.isdigit() or run_attempt == "0":
        raise ValueError("run attempt must be a positive decimal integer")

    required = set()
    for relative in required_license_assets:
        parts = relative.split("/")
        if not relative.startswith("assets/") or any(
            p in ("", ".", "..") for p in parts
        ):
            raise ValueError(
                "required license asset must be relative to Flutter assets"
            )
        required.add(f"assets/flutter_assets/{relative}")

    native, licenses, seen = [], [], set()
    with ZipFile(apk) as archive:
        for info in archive.infolist():
            name = info.filename
            if info.is_dir():
                continue
            if name.startswith("lib/"):
                parts = name.split("/")
                if (
                    len(parts) != 3
                    or "\\" in name
                    or any(p in ("", ".", "..") for p in parts)
                    or not parts[2].endswith(".so")
                ):
                    raise ValueError(f"unexpected APK native member path: {name}")
                target = native
            elif name.startswith(LICENSE_PREFIX):
                target = licenses
            else:
                continue
            if name in seen:
                raise ValueError(f"duplicate selected APK member: {name}")
            seen.add(name)
            if target is native and parts[2] == RUNTIME_LIBRARY and link_evidence is not None:
                with NamedTemporaryFile() as copy:
                    record = _member(archive, info, copy)
                    copy.flush()
                    record["link"] = runtime_link(link_evidence / parts[1], Path(copy.name))
            else:
                record = _member(archive, info)
            target.append(record)

    missing = required - {row["path"] for row in licenses}
    if missing:
        raise ValueError(
            "required license asset missing: " + ", ".join(sorted(missing))
        )
    with apk.open("rb") as stream:
        apk_size, apk_sha256 = _sha256(stream)
    for rows in (native, licenses):
        rows.sort(key=lambda row: str(row["path"]))
    return {
        "schema_version": 2,
        "evidence_only": True,
        "source_sha": source_sha,
        "run_id": run_id,
        "run_attempt": run_attempt,
        "apk": {"filename": apk.name, "size_bytes": apk_size, "sha256": apk_sha256},
        "native_libraries": native,
        "license_assets": licenses,
        "limitations": (
            "The report contains no APK bytes, model bytes, or test text. "
            "Member identity does not establish complete dependency or notice closure, "
            "license applicability, distribution rights, installability, product support, "
            "or release acceptance."
        ),
    }


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--apk", required=True, type=Path)
    parser.add_argument("--output", required=True, type=Path)
    parser.add_argument("--link-evidence", type=Path)
    parser.add_argument("--source-sha", required=True)
    parser.add_argument("--run-id", required=True)
    parser.add_argument("--run-attempt", required=True)
    parser.add_argument("--require-license-asset", action="append", default=[])
    args = parser.parse_args(argv)
    try:
        report = build_inventory(
            args.apk, source_sha=args.source_sha, run_id=args.run_id,
            run_attempt=args.run_attempt, link_evidence=args.link_evidence,
            required_license_assets=tuple(args.require_license_asset),
        )
        payload = json.dumps(report, indent=2, sort_keys=True) + "\n"
        args.output.write_text(payload, encoding="utf-8")
    except OSError:
        print("FAIL: cannot read inventory inputs or write report", file=sys.stderr)
        return 1
    except (BadZipFile, RuntimeError, ValueError) as error:
        print(f"FAIL {args.apk.name}: {error}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
