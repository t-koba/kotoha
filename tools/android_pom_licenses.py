#!/usr/bin/env python3
"""Collect exact-version Maven POM license metadata for Android runtime modules.

Reads a coordinates JSON file listing resolved external modules as
[{"group": ..., "artifact": ..., "version": ...}], fetches each module's
exact-version POM from the configured Maven repository roots in order, and
writes a deterministic JSON report. Statuses only; nothing here infers
license membership, notice delivery, or any rights/approval conclusion.
"""

from __future__ import annotations

import argparse
import hashlib
import json
import re
import sys
import urllib.error
import urllib.request
import xml.etree.ElementTree as ET
from pathlib import Path

SCHEMA_VERSION = 1
DEFAULT_ROOTS = (
    "https://dl.google.com/dl/android/maven2",
    "https://repo1.maven.org/maven2",
)
FETCH_TIMEOUT_SECONDS = 30
MAX_POM_BYTES = 2 * 1024 * 1024

_COORDINATE_FIELD = re.compile(r"[A-Za-z0-9_.\-+]+")

STATUSES = ("collected", "missing", "ambiguous", "fetch_error")


def _check_field(value: str, label: str) -> str:
    if not isinstance(value, str) or not value:
        raise ValueError(f"{label} must be a non-empty string")
    if not _COORDINATE_FIELD.fullmatch(value) or value in (".", ".."):
        raise ValueError(f"invalid {label}: {value!r}")
    return value


def coordinate_path(group: str, artifact: str, version: str) -> str:
    """Return the repository-relative POM path for one Maven coordinate."""
    _check_field(group, "group")
    _check_field(artifact, "artifact")
    _check_field(version, "version")
    group_path = group.replace(".", "/")
    return f"{group_path}/{artifact}/{version}/{artifact}-{version}.pom"


def pom_url(root: str, group: str, artifact: str, version: str) -> str:
    """Join a repository root with a coordinate POM path."""
    if not isinstance(root, str) or not root.strip():
        raise ValueError("repository root must be a non-empty string")
    return root.rstrip("/") + "/" + coordinate_path(group, artifact, version)


def _localname(tag: str) -> str:
    if tag.startswith("{"):
        return tag.rsplit("}", 1)[1]
    return tag.rsplit(":", 1)[-1]


def _child_text(parent: ET.Element, name: str) -> str | None:
    for child in parent:
        if _localname(child.tag) == name and child.text and child.text.strip():
            return child.text.strip()
    return None


def _direct_children(parent: ET.Element, name: str) -> list[ET.Element]:
    return [child for child in parent if _localname(child.tag) == name]


def parse_pom(data: bytes) -> dict:
    """Parse POM bytes into identity plus license metadata (no network).

    Returns {"group_id": str|None, "artifact_id": str|None, "version": str|None,
    "licenses": [{"name": str, "url": str}], "has_licenses": bool}.
    Raises ValueError on oversize or malformed XML.
    """
    if not isinstance(data, (bytes, bytearray)):
        raise ValueError("POM data must be bytes")
    if len(data) > MAX_POM_BYTES:
        raise ValueError(f"POM exceeds {MAX_POM_BYTES} byte cap")
    if not data.strip():
        raise ValueError("empty POM")
    try:
        root = ET.fromstring(data)
    except ET.ParseError as exc:
        raise ValueError(f"malformed POM XML: {exc}") from exc
    if _localname(root.tag) != "project":
        raise ValueError("POM root is not <project>")

    group_id = _child_text(root, "groupId")
    artifact_id = _child_text(root, "artifactId")
    version = _child_text(root, "version")
    if group_id is None or version is None:
        parent = next(
            (c for c in root if _localname(c.tag) == "parent"), None
        )
        if parent is not None:
            if group_id is None:
                group_id = _child_text(parent, "groupId")
            if version is None:
                version = _child_text(parent, "version")

    licenses: list[dict[str, str]] = []
    licenses_el = next(
        (c for c in root if _localname(c.tag) == "licenses"), None
    )
    if licenses_el is not None:
        for entry in _direct_children(licenses_el, "license"):
            name = (_child_text(entry, "name") or "").strip()
            url = (_child_text(entry, "url") or "").strip()
            # An entry with neither name nor url carries no license
            # metadata; it must not count as a collected license.
            if name or url:
                licenses.append({"name": name, "url": url})

    return {
        "group_id": group_id,
        "artifact_id": artifact_id,
        "version": version,
        "licenses": licenses,
        "has_licenses": len(licenses) > 0,
    }


def matches_identity(parsed: dict, group: str, artifact: str, version: str) -> bool:
    """Check POM identity against the requested coordinate (no inference)."""
    return (
        parsed.get("group_id") == group
        and parsed.get("artifact_id") == artifact
        and parsed.get("version") == version
    )


def load_coordinates(path: str | Path) -> list[dict[str, str]]:
    """Load, validate, dedupe and sort coordinates from a JSON file."""
    raw = json.loads(Path(path).read_text(encoding="utf-8"))
    if not isinstance(raw, list):
        raise ValueError("coordinates file must hold a JSON list")
    seen: set[tuple[str, str, str]] = set()
    coords: list[dict[str, str]] = []
    for item in raw:
        if not isinstance(item, dict):
            raise ValueError("each coordinate must be an object")
        group = item.get("group")
        artifact = item.get("artifact")
        version = item.get("version")
        for label, value in (
            ("group", group),
            ("artifact", artifact),
            ("version", version),
        ):
            if not isinstance(value, str) or not value:
                raise ValueError(f"coordinate {label} must be a non-empty string")
        # Validates characters/path safety; raises ValueError when bad.
        coordinate_path(group, artifact, version)
        key = (group, artifact, version)
        if key in seen:
            raise ValueError(f"duplicate coordinate: {group}:{artifact}:{version}")
        seen.add(key)
        coords.append({"group": group, "artifact": artifact, "version": version})
    coords.sort(key=lambda c: (c["group"], c["artifact"], c["version"]))
    return coords


def fetch_bytes(url: str, timeout: int = FETCH_TIMEOUT_SECONDS) -> bytes:
    """Fetch one URL with a bounded read (raises on HTTP/network errors)."""
    request = urllib.request.Request(url, headers={"User-Agent": "kotoha-pom-collector"})
    with urllib.request.urlopen(request, timeout=timeout) as response:
        data = response.read(MAX_POM_BYTES + 1)
    if len(data) > MAX_POM_BYTES:
        raise ValueError(f"POM exceeds {MAX_POM_BYTES} byte cap: {url}")
    return bytes(data)


def collect_one(
    group: str,
    artifact: str,
    version: str,
    roots: list[str],
    fetcher=fetch_bytes,
    timeout: int = FETCH_TIMEOUT_SECONDS,
) -> dict:
    """Collect one coordinate; never raises for per-module fetch/parse issues."""
    not_found = 0
    last_error: str | None = None
    pom_bytes: bytes | None = None
    repository: str | None = None
    tried = 0
    for root in roots:
        tried += 1
        url = pom_url(root, group, artifact, version)
        try:
            if fetcher is fetch_bytes:
                pom_bytes = fetcher(url, timeout=timeout)
            else:
                pom_bytes = fetcher(url)
            repository = root.rstrip("/")
            break
        except urllib.error.HTTPError as exc:
            if exc.code == 404:
                not_found += 1
                last_error = f"HTTP 404: {url}"
                continue
            last_error = f"HTTP {exc.code}: {url}"
        except (urllib.error.URLError, TimeoutError, ValueError, OSError) as exc:
            last_error = f"{type(exc).__name__}: {exc}"
    if pom_bytes is None:
        if tried and not_found == tried:
            return {
                "group": group,
                "artifact": artifact,
                "version": version,
                "status": "missing",
                "repository": None,
                "licenses": [],
                "sha256": None,
                "response_sha256": None,
            }
        _ = last_error
        return {
            "group": group,
            "artifact": artifact,
            "version": version,
            "status": "fetch_error",
            "repository": None,
            "licenses": [],
            "sha256": None,
            "response_sha256": None,
        }
    digest = hashlib.sha256(bytes(pom_bytes)).hexdigest()
    try:
        parsed = parse_pom(bytes(pom_bytes))
    except ValueError:
        return {
            "group": group,
            "artifact": artifact,
            "version": version,
            "status": "fetch_error",
            "repository": repository,
            "licenses": [],
            "sha256": None,
            "response_sha256": digest,
        }
    if not matches_identity(parsed, group, artifact, version):
        return {
            "group": group,
            "artifact": artifact,
            "version": version,
            "status": "ambiguous",
            "repository": repository,
            "licenses": [],
            "sha256": None,
            "response_sha256": digest,
        }
    if not parsed["has_licenses"]:
        return {
            "group": group,
            "artifact": artifact,
            "version": version,
            "status": "ambiguous",
            "repository": repository,
            "licenses": [],
            "sha256": None,
            "response_sha256": digest,
        }
    return {
        "group": group,
        "artifact": artifact,
        "version": version,
        "status": "collected",
        "repository": repository,
        "licenses": parsed["licenses"],
        "sha256": digest,
        "response_sha256": digest,
    }


def collect(
    coordinates: list[dict[str, str]],
    roots: list[str],
    fetcher=fetch_bytes,
    timeout: int = FETCH_TIMEOUT_SECONDS,
) -> list[dict]:
    """Collect every coordinate and return rows sorted by (group, artifact, version)."""
    rows = [
        collect_one(c["group"], c["artifact"], c["version"], roots, fetcher, timeout)
        for c in coordinates
    ]
    rows.sort(key=lambda r: (r["group"], r["artifact"], r["version"]))
    return rows


def main(argv: list[str] | None = None) -> int:
    global MAX_POM_BYTES
    parser = argparse.ArgumentParser(
        description="Collect exact-version Maven POM licenses (statuses only)."
    )
    parser.add_argument("--coordinates", required=True, help="coordinates JSON file")
    parser.add_argument("--output", required=True, help="report JSON output path")
    parser.add_argument(
        "--root",
        action="append",
        default=[],
        help="repository base URL, repeatable (default: Google then Central)",
    )
    parser.add_argument("--timeout", type=int, default=FETCH_TIMEOUT_SECONDS)
    parser.add_argument("--max-bytes", type=int, default=MAX_POM_BYTES)
    args = parser.parse_args(argv)

    if args.timeout <= 0 or args.max_bytes <= 0:
        print("timeout and max-bytes must be positive", file=sys.stderr)
        return 2
    MAX_POM_BYTES = args.max_bytes
    roots = args.root or list(DEFAULT_ROOTS)

    coordinates = load_coordinates(args.coordinates)
    rows = collect(coordinates, roots, timeout=args.timeout)
    report = {"schema_version": SCHEMA_VERSION, "rows": rows}
    Path(args.output).write_text(
        json.dumps(report, indent=2, sort_keys=True) + "\n", encoding="utf-8"
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
