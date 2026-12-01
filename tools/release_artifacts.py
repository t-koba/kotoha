#!/usr/bin/env python3
"""Validate release tags and record unsigned CI artifact provenance."""

from __future__ import annotations

import argparse
import hashlib
import json
import os
from pathlib import Path
import re
import subprocess
import sys
from urllib.parse import urlsplit

VERSION_RE = re.compile(
    r"(?:0|[1-9][0-9]*)\.(?:0|[1-9][0-9]*)\.(?:0|[1-9][0-9]*)"
    r"(?:-[0-9A-Za-z-]+(?:\.[0-9A-Za-z-]+)*)?\Z"
)
GIT_SHA_RE = re.compile(r"(?:[0-9a-f]{40}|[0-9a-f]{64})\Z")
PLATFORMS = {"android", "ios", "macos", "windows"}
DISCLOSURES = {
    "android": (
        "Unsigned Android APK; installation is not verified and requires signing "
        "with a user-controlled key. This CI artifact is not a consumer release."
    ),
    "ios": (
        "Unsigned iOS app bundle with no provisioning profile; device installation "
        "and distribution are not verified. This CI artifact is not a consumer release."
    ),
    "macos": (
        "Unsigned and not notarized macOS app bundle; normal launch and distribution "
        "behavior are not verified. This CI artifact is not a consumer release."
    ),
    "windows": (
        "Unsigned Windows app bundle with no publisher signature; installation and "
        "execution outside CI are not verified. This CI artifact is not a consumer release."
    ),
}


def validate_release_tag(
    tag: str, source_revision: str, package_version: str, commit_on_main: bool
) -> str:
    """Return the package version only when the release tag is valid and on main."""
    if not GIT_SHA_RE.fullmatch(source_revision):
        raise ValueError("source revision must be a full lowercase Git object ID")
    release_version = package_version.split("+", 1)[0]
    if not VERSION_RE.fullmatch(release_version):
        raise ValueError("pubspec.yaml version must be a semantic version")
    expected_tag = f"v{release_version}"
    if tag != expected_tag:
        raise ValueError(f"release tag must match the package version ({expected_tag})")
    if not commit_on_main:
        raise ValueError("release tag commit is not reachable from origin/main")
    return release_version


def read_package_version(path: Path = Path("pubspec.yaml")) -> str:
    for line in path.read_text(encoding="utf-8").splitlines():
        match = re.fullmatch(
            r"version:\s*['\"]?([0-9A-Za-z.+-]+)['\"]?(?:\s+#.*)?", line
        )
        if match:
            return match.group(1)
    raise ValueError("pubspec.yaml has no top-level version field")


def read_validation_jobs(raw: str) -> dict[str, str]:
    try:
        values = json.loads(raw)
    except json.JSONDecodeError as error:
        raise ValueError("validation job results are not valid JSON") from error
    if not isinstance(values, dict) or not values:
        raise ValueError("validation job results are missing")
    results: dict[str, str] = {}
    for name, value in sorted(values.items()):
        if not isinstance(name, str) or not isinstance(value, dict):
            raise ValueError("validation job result has an invalid shape")
        result = value.get("result")
        if result != "success":
            raise ValueError(f"validation job did not pass: {name}")
        results[name] = result
    return results


def build_manifest(
    *,
    artifact: Path,
    platform: str,
    architecture: str,
    source_ref: str,
    source_revision: str,
    run_id: str,
    run_url: str,
    retention_days: int,
    validation_jobs: dict[str, str],
    builder_architecture: str,
) -> dict[str, object]:
    if platform not in PLATFORMS:
        raise ValueError(f"unsupported artifact platform: {platform}")
    is_tag = source_ref.startswith("refs/tags/v")
    if not (is_tag or source_ref.startswith("refs/heads/")) or subprocess.run(
        ["git", "check-ref-format", source_ref], check=False
    ).returncode:
        raise ValueError("source ref must be a full branch or v* tag ref")
    if not GIT_SHA_RE.fullmatch(source_revision):
        raise ValueError("source revision must be a full lowercase Git object ID")
    if not artifact.is_file() or artifact.is_symlink() or artifact.stat().st_size == 0:
        raise ValueError("artifact must be a nonempty regular file")
    if not architecture or not re.fullmatch(r"[A-Za-z0-9][A-Za-z0-9._,+ -]{0,63}", architecture):
        raise ValueError("artifact architecture is missing or invalid")
    if (
        not builder_architecture
        or builder_architecture == "unknown"
        or not re.fullmatch(r"[A-Za-z0-9][A-Za-z0-9._,+ -]{0,63}", builder_architecture)
    ):
        raise ValueError("builder architecture is missing or invalid")
    if not run_id.isdigit() or int(run_id) < 1:
        raise ValueError("CI run ID must be a positive integer")
    parsed_url = urlsplit(run_url)
    if (
        parsed_url.scheme != "https"
        or not parsed_url.netloc
        or parsed_url.username is not None
        or parsed_url.password is not None
    ):
        raise ValueError("CI run URL must be an HTTPS URL")
    if retention_days < 1:
        raise ValueError("artifact retention must be a positive number of days")
    if not validation_jobs or any(result != "success" for result in validation_jobs.values()):
        raise ValueError("all required validation jobs must pass before recording an artifact")
    if is_tag and "release-tag" not in validation_jobs:
        raise ValueError("tag artifact requires passed release-tag validation")

    digest = hashlib.sha256()
    size_bytes = 0
    with artifact.open("rb") as stream:
        while chunk := stream.read(1024 * 1024):
            digest.update(chunk)
            size_bytes += len(chunk)

    notarization_status = "not_notarized" if platform == "macos" else "not_applicable"
    return {
        "schema_version": 2,
        "product": "Kotoha",
        "artifact_kind": "unsigned_ci_evidence_only",
        "source_ref": source_ref,
        "source_revision": source_revision,
        "platform": platform,
        "architecture": architecture,
        "builder_architecture": builder_architecture,
        "artifact": {
            "filename": artifact.name,
            "sha256": digest.hexdigest(),
            "size_bytes": size_bytes,
        },
        "ci": {
            "run_id": int(run_id),
            "run_url": run_url,
            "validation_jobs": validation_jobs,
            "artifact_retention_days": retention_days,
        },
        "signing_status": "unsigned",
        "signing_identity": "none",
        "notarization_status": notarization_status,
        "installability_status": "not_verified",
        "platform_support_status": "not_established",
        "product_acceptance_status": "not_established",
        "user_disclosure": DISCLOSURES[platform],
    }


def write_manifest_files(manifest: dict[str, object], artifact: Path, output_dir: Path) -> None:
    output_dir.mkdir(parents=True, exist_ok=True)
    if artifact.resolve().parent != output_dir.resolve():
        raise ValueError("artifact must be stored in the uploaded output directory")
    manifest_path = output_dir / "ci-artifact-manifest.json"
    manifest_path.write_text(
        json.dumps(manifest, indent=2, sort_keys=True) + "\n", encoding="utf-8"
    )
    artifact_record = manifest["artifact"]
    assert isinstance(artifact_record, dict)
    sha256 = artifact_record["sha256"]
    disclosure = manifest["user_disclosure"]
    source_ref = manifest["source_ref"]
    source_revision = manifest["source_revision"]
    (output_dir / "SHA256SUMS").write_text(
        f"{sha256}  {artifact.name}\n", encoding="utf-8"
    )
    (output_dir / "UNSIGNED-DISCLOSURE.txt").write_text(
        "Kotoha unsigned CI evidence artifact\n"
        "Signature status: unsigned. This is not a consumer release or an acceptance result.\n"
        f"Source ref: {source_ref}\n"
        f"Source revision: {source_revision}\n"
        f"SHA-256: {sha256}\n"
        f"{disclosure}\n",
        encoding="utf-8",
    )


def validate_tag_command() -> None:
    tag = os.environ["GITHUB_REF_NAME"]
    source_revision = os.environ["GITHUB_SHA"]
    result = subprocess.run(
        ["git", "merge-base", "--is-ancestor", source_revision, "refs/remotes/origin/main"],
        check=False,
        stdout=subprocess.DEVNULL,
        stderr=subprocess.DEVNULL,
    )
    if result.returncode not in {0, 1}:
        raise ValueError("could not establish whether the tag commit is on origin/main")
    validate_release_tag(
        tag,
        source_revision,
        read_package_version(),
        commit_on_main=result.returncode == 0,
    )
    print(f"Validated release tag {tag} against pubspec.yaml and origin/main")


def manifest_command(args: argparse.Namespace) -> None:
    server_url = os.environ["GITHUB_SERVER_URL"].rstrip("/")
    repository = os.environ["GITHUB_REPOSITORY"]
    run_id = os.environ["GITHUB_RUN_ID"]
    run_url = f"{server_url}/{repository}/actions/runs/{run_id}"
    validation_jobs = read_validation_jobs(os.environ["VALIDATION_RESULTS"])
    builder_architecture = (
        os.uname().machine
        if hasattr(os, "uname")
        else os.environ.get("PROCESSOR_ARCHITECTURE", "unknown")
    )
    manifest = build_manifest(
        artifact=Path(args.artifact),
        platform=args.platform,
        architecture=args.architecture,
        source_ref=os.environ["GITHUB_REF"],
        source_revision=os.environ["GITHUB_SHA"],
        run_id=run_id,
        run_url=run_url,
        retention_days=args.retention_days,
        validation_jobs=validation_jobs,
        builder_architecture=builder_architecture,
    )
    write_manifest_files(manifest, Path(args.artifact), Path(args.output_dir))


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    subparsers = parser.add_subparsers(dest="command", required=True)
    subparsers.add_parser("validate-tag", help="check a tag's version and main ancestry")
    manifest_parser = subparsers.add_parser("manifest", help="write artifact hash and disclosure records")
    manifest_parser.add_argument("--artifact", required=True)
    manifest_parser.add_argument("--platform", choices=sorted(PLATFORMS), required=True)
    manifest_parser.add_argument("--architecture", required=True)
    manifest_parser.add_argument("--output-dir", required=True)
    manifest_parser.add_argument("--retention-days", type=int, required=True)
    args = parser.parse_args()
    try:
        if args.command == "validate-tag":
            validate_tag_command()
        else:
            manifest_command(args)
    except (OSError, ValueError, KeyError) as error:
        print(f"Unsigned CI artifact evidence refused: {error}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
