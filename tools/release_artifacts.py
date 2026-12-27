#!/usr/bin/env python3
"""Validate release tags and record unsigned CI artifact provenance."""

from __future__ import annotations

import argparse
import hashlib
import json
import os
from pathlib import Path
import posixpath
import re
import stat
import subprocess
import sys
from typing import BinaryIO
import unicodedata
from urllib.parse import urlsplit
from urllib.request import url2pathname
from zipfile import BadZipFile, ZipFile
import zlib

PROJECT = Path(__file__).resolve().parents[1]
# Reviewed nested archive, not the Pub package (design/distribution_evidence.md).
SODIUM_ARCHIVE_SHA256 = "d7554ece208ff9a49b27ec9c82fd2c88058655fb8fbed2eebea6011048a24dfd"
VERSION_RE = re.compile(
    r"(?:0|[1-9][0-9]*)\.(?:0|[1-9][0-9]*)\.(?:0|[1-9][0-9]*)"
    r"(?:-[0-9A-Za-z-]+(?:\.[0-9A-Za-z-]+)*)?\Z"
)
GIT_SHA_RE = re.compile(r"(?:[0-9a-f]{40}|[0-9a-f]{64})\Z")
CI_INTEGER_RE = re.compile(r"[1-9][0-9]{0,19}\Z")
SHARED_VALIDATION_JOBS = {"design-contracts", "flutter-tests", "linux-portal-runtime-probe"}
PLATFORM_VALIDATION_JOBS = {
    "android": {"android"},
    "ios": {"ios", "ios-xcui-runtime"},
    "macos": {"macos", "macos-export-permissions"},
    "windows": {"windows"},
}
PLATFORM_RUNNERS = {
    "android": "ubuntu-latest",
    "ios": "macos-latest",
    "macos": "macos-latest",
    "windows": "windows-latest",
}
TAG_VALIDATION_JOBS = SHARED_VALIDATION_JOBS.union(
    *PLATFORM_VALIDATION_JOBS.values(), {"release-tag"}
)
DISCLOSURES = {
    "android": (
        "Unsigned Android APK; installation is not verified and requires signing "
        "with a user-controlled key. This CI artifact is not a consumer release."
    ),
    "ios": (
        "No publisher identity: iOS code may be unsigned or ad-hoc signed without "
        "authority or team metadata, and the bundle has no provisioning profile; "
        "device installation and distribution are not verified. This CI artifact "
        "is not a consumer release."
    ),
    "macos": (
        "No publisher identity: macOS code may be unsigned or ad-hoc signed without "
        "authority or team metadata. The app is not notarized; normal launch and "
        "distribution behavior are not verified. This CI artifact is not a consumer release."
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


def tag_evidence_route(source_ref: str, event_name: str) -> bool:
    is_tag = source_ref.startswith("refs/tags/v")
    if not (is_tag or source_ref.startswith("refs/heads/")) or subprocess.run(
        ["git", "check-ref-format", source_ref], check=False
    ).returncode:
        raise ValueError("source ref must be a full branch or v* tag ref")
    if event_name != ("push" if is_tag else "workflow_dispatch"):
        raise ValueError("unsigned evidence requires a v* tag push or manual branch dispatch")
    return is_tag


def read_validation_jobs(raw: str) -> dict[str, object]:
    def unique_object(pairs: list[tuple[str, object]]) -> dict[str, object]:
        result = dict(pairs)
        if len(result) != len(pairs):
            raise ValueError("validation job results contain duplicate JSON keys")
        return result

    try:
        values = json.loads(raw, object_pairs_hook=unique_object)
    except json.JSONDecodeError as error:
        raise ValueError("validation job results are not valid JSON") from error
    if not isinstance(values, dict):
        raise ValueError("validation job results must be a JSON object")
    return values


def parse_ci_integer(value: str, name: str) -> int:
    if not isinstance(value, str) or not CI_INTEGER_RE.fullmatch(value):
        raise ValueError(f"{name} must be a positive integer")
    return int(value)


def passed_validation_jobs(
    values: dict[str, object], platform: str, is_tag: bool
) -> dict[str, str]:
    if platform not in PLATFORM_VALIDATION_JOBS:
        raise ValueError(f"unsupported artifact platform: {platform}")
    if values.keys() - TAG_VALIDATION_JOBS:
        raise ValueError("validation job results contain an unknown job")
    required = (
        TAG_VALIDATION_JOBS if is_tag
        else SHARED_VALIDATION_JOBS | PLATFORM_VALIDATION_JOBS[platform]
    )
    results = {}
    for name in sorted(required):
        value = values.get(name)
        if not isinstance(value, dict) or value.get("result") != "success":
            raise ValueError(f"required validation job has no successful result: {name}")
        results[name] = "success"
    return results


def file_identity(stream: BinaryIO, prefix: bytes = b"") -> dict[str, object]:
    digest = hashlib.sha256(prefix)
    size = len(prefix)
    while chunk := stream.read(1024 * 1024):
        digest.update(chunk)
        size += len(chunk)
    return {"sha256": digest.hexdigest(), "size_bytes": size}


APPLE_MAIN = {"ios": "Runner.app/Runner", "macos": "Kotoha.app/Contents/MacOS/Kotoha"}
MACH_O_MAGIC = {
    magic.to_bytes(4, order)
    for magic in (0xFEEDFACE, 0xFEEDFACF, 0xCAFEBABE, 0xCAFEBABF)
    for order in ("big", "little")
}

FLUTTER_ASSETS = {
    "android": "assets/flutter_assets/",
    "ios": "Runner.app/Frameworks/App.framework/flutter_assets/",
    "macos": "Kotoha.app/Contents/Frameworks/App.framework/Versions/A/Resources/flutter_assets/",
    "windows": "Release/data/flutter_assets/",
}


def tracked_notices(assets: str) -> dict[str, str]:
    """Map exact ZIP paths to committed blobs, not generated or modified files."""
    tree = subprocess.check_output(
        ["git", "ls-tree", "-rz", "HEAD", "--", "assets/licenses/"],
        cwd=PROJECT,
    )
    notices = {}
    for record in tree.decode().split("\0"):
        if not record:
            continue
        metadata, name = record.split("\t", 1)
        mode, _, blob = metadata.split()
        if mode not in ("100644", "100755"):
            raise ValueError("expected regular tracked notice files")
        notices[assets + name] = blob
    if not notices:
        raise ValueError("no tracked supplemental notices")
    return notices


def notice_identity(member: BinaryIO, blob: str, platform: str, path: str) -> dict:
    source = subprocess.check_output(["git", "cat-file", "blob", blob], cwd=PROJECT)
    if member.read(len(source) + 1) != source:
        raise ValueError(f"changed {platform} notice: {path!r}")
    return {"size_bytes": len(source), "sha256": hashlib.sha256(source).hexdigest()}


WINDOWS_AOT = "Release/data/app.so"


def windows_path(name: str) -> str:
    path = name.replace("\\", "/")
    parts = path.removesuffix("/").split("/")
    if any(
        not part or part.endswith((".", " "))
        or re.search(r'[\x00-\x1f<>:"|?*]', part)
        or re.match(r"(?i)^(con|prn|aux|nul|com[1-9]|lpt[1-9])(\.|$)", part)
        for part in parts
    ):
        raise ValueError(f"unsafe Windows ZIP path: {path!r}")
    return path


def required_notice_packages() -> dict[str, str]:
    # Read only Pub's generated package headings and source fields, not general YAML.
    lock = (PROJECT / "pubspec.lock").read_text(encoding="utf-8")
    packages, end, _ = lock.partition("\nsdks:\n")
    records = re.split(r"^  (?=\S)", packages, flags=re.M)
    if not end or not records[0].endswith("packages:\n"):
        raise ValueError("unexpected Pub lock format")
    required = {}
    for record in records[1:]:
        name, _, fields = record.partition(":\n")
        sources = re.findall(r"^    source: (\w+)$", fields, re.M)
        if not re.fullmatch(r"\w+", name) or len(sources) != 1:
            raise ValueError("unexpected Pub package record")
        if sources != ["sdk"]:
            required[name] = fields
    if not required:
        raise ValueError("no external Pub packages")
    return required


def notice_reviews() -> dict:
    return json.loads((PROJECT / "tools/notice_reviews.json").read_text(encoding="utf-8"))


def notice_fingerprint(name: str, fields: str, digest: str) -> str:
    # Only Pub-generated hosted records. Pub may quote a hexadecimal scalar.
    def field(key):
        value, = re.findall(rf"^{key}: (.+)$", fields, re.M)
        return json.loads(value) if value.startswith('"') else value

    identity = [name, field("    source"), field("      url"), field("    version"),
                field("      sha256"), digest]
    return hashlib.sha256(json.dumps(identity, separators=(",", ":")).encode()).hexdigest()


def check_flutter_notices(member: BinaryIO) -> None:
    policy = json.loads((PROJECT / "tools/flutter_notices.json").read_text(encoding="utf-8"))
    compressed, expanded = policy["max_gzip_bytes"], policy["max_text_bytes"]
    labels = policy["required_sdk_labels"]
    if (any(type(n) is not int or n <= 0 for n in (compressed, expanded))
            or not isinstance(labels, list) or not labels):
        raise ValueError("invalid Flutter notice policy")
    data = member.read(compressed + 1)
    if len(data) > compressed:
        raise ValueError("oversized compressed Flutter notices")
    decoder = zlib.decompressobj(wbits=16 + zlib.MAX_WBITS)
    raw = decoder.decompress(data, expanded + 1)
    if len(raw) > expanded or not decoder.eof or decoder.unused_data:
        raise ValueError("invalid or oversized Flutter notices")
    locked = required_notice_packages()
    reviews = notice_reviews()
    hosted = reviews["hosted"]
    if hosted.keys() != locked.keys() or not reviews["flutter"]:
        raise ValueError("invalid Flutter notice reviews")
    missing = set(locked).union(labels, {"libsodium"})
    flutter = []
    # Match ServicesBinding._parseLicenses, including shared license bodies.
    for section in raw.decode("utf-8").split("\n" + "-" * 80 + "\n"):
        header, _, body = section.partition("\n\n")
        if not header.strip() or "\0" in section:
            raise ValueError("malformed Flutter notice section")
        packages = header.split("\n")
        # Dart RegExp whitespace: include BOM, exclude Python-only controls.
        normalized = re.sub(r"[\t-\r \u00a0\u1680\u2000-\u200a\u2028\u2029\u202f\u205f\u3000\ufeff]+",
                            " ", body).strip(" ")
        if not normalized:
            raise ValueError("empty Flutter notice body")
        digest = hashlib.sha256(normalized.encode()).hexdigest()
        for name in packages:
            if name == "flutter":
                flutter.append(digest)
            elif name in hosted or name == "libsodium":
                if name not in missing:
                    raise ValueError(f"duplicate Flutter notice: {name}")
                if name in hosted:
                    matches = notice_fingerprint(name, locked[name], digest) == hosted[name]["fingerprint"]
                else:
                    matches = digest == reviews[name]
                if not matches:
                    raise ValueError(f"changed Flutter notice: {name}")
            missing.discard(name)
    if sorted(flutter) != sorted(reviews["flutter"]):
        raise ValueError("changed Flutter SDK notices")
    if missing:
        raise ValueError("incomplete Flutter notice coverage")


def android_code_kind(path: str) -> str | None:
    # Detect aliases, but never use a repaired name as evidence.
    name = path.partition("\0")[0].replace("\\", "/")
    suffix = name.rstrip("/").lower()
    if not suffix.endswith((".so", ".dex")):
        return None
    canonical = posixpath.normpath("/" + name).lstrip("/")
    if suffix.endswith(".dex"):
        if not re.fullmatch(r"classes\d*\.dex", canonical.lower()):
            return None
        if not re.fullmatch(r"classes(?:[2-9]|[1-9][0-9]+)?\.dex", path):
            raise ValueError(f"invalid Android DEX path: {path!r}")
        return "DEX"
    if not (name.startswith("lib/") or canonical.startswith("lib/")):
        return None
    if not re.fullmatch(r"lib/[A-Za-z0-9][A-Za-z0-9_-]*/[A-Za-z0-9_+.-]+\.so", path):
        raise ValueError(f"invalid Android library path: {path!r}")
    return "library"


def check_apple_paths(archive: ZipFile) -> None:
    # Include non-code entries: an alias or plain file can shadow code in either order.
    seen, leaves = set(), set()
    for entry in archive.infolist():
        path = entry.orig_filename
        decomposed = unicodedata.normalize("NFD", path.removesuffix("/"))
        key = unicodedata.normalize("NFD", decomposed.casefold())
        if "\x00" in path or "\\" in path or any(p in ("", ".", "..") for p in key.split("/")):
            raise ValueError(f"unsafe Apple ZIP path: {path!r}")
        if key in seen:
            raise ValueError(f"duplicate Apple ZIP path: {path!r}")
        seen.add(key)
        kind = stat.S_IFMT(entry.external_attr >> 16)
        if entry.is_dir():
            if kind not in (0, stat.S_IFDIR) or entry.file_size:
                raise ValueError(f"invalid Apple ZIP directory: {path!r}")
        else:
            leaves.add(key)
    for key in seen:
        parent = posixpath.dirname(key)
        while parent:
            if parent in leaves:
                raise ValueError(f"blocked Apple ZIP directory: {parent!r}")
            parent = posixpath.dirname(parent)


def archive_inventory(stream: BinaryIO, platform: str) -> dict[str, list[dict[str, object]]]:
    assets = FLUTTER_ASSETS[platform]
    expected = tracked_notices(assets)
    main = APPLE_MAIN.get(platform)
    windows = platform == "windows"
    path_key = str.casefold if windows else str
    generated = assets + "NOTICES.Z"
    found_generated = False
    licenses = path_key(assets + "assets/licenses/")
    directories = {path_key(parent.as_posix()) for name in expected
                   for parent in Path(name).parents}
    code, dex, notices = {}, {}, {}
    blocked = set()
    try:
        with ZipFile(stream) as archive:
            if main:
                check_apple_paths(archive)
            for entry in archive.infolist():
                path = windows_path(entry.orig_filename) if windows else entry.orig_filename
                key = path_key(path.removesuffix("/"))
                if platform == "android" and (key == "lib" or key.startswith("lib/")):
                    if key.count("/") < 2 and (
                        not entry.is_dir() or stat.S_IFMT(entry.external_attr >> 16) not in (0, stat.S_IFDIR)
                    ):
                        blocked.add(key)
                if key in directories:
                    if not path.endswith("/"):
                        raise ValueError(f"blocked {platform} notice directory: {path!r}")
                    continue
                if key == path_key(generated):
                    if path != generated or found_generated:
                        raise ValueError("unexpected or duplicate Flutter notice file")
                    files = None
                elif key.startswith(licenses):
                    if path not in expected:
                        raise ValueError(f"unexpected {platform} notice path: {path!r}")
                    files = notices
                elif platform == "android" and (kind := android_code_kind(path)):
                    if not entry.file_size:
                        raise ValueError(f"empty Android {kind}: {path!r}")
                    files = dex if kind == "DEX" else code
                elif main:
                    if (entry.is_dir() or stat.S_ISLNK(entry.external_attr >> 16)
                            or path.startswith("__MACOSX/")):
                        continue
                    files = code
                elif windows and key == WINDOWS_AOT.casefold():
                    if path.endswith("/") or not entry.file_size:
                        raise ValueError(f"expected nonempty Windows AOT file: {path!r}")
                    files = code
                elif windows and path.casefold().endswith((".exe", ".dll")):
                    files = code
                else:
                    continue
                mode = entry.external_attr >> 16
                if entry.external_attr & 0x10 or stat.S_IFMT(mode) not in (0, stat.S_IFREG):
                    raise ValueError(f"not a regular {platform} ZIP file")
                if files is None:
                    with archive.open(entry) as member:
                        check_flutter_notices(member)
                    found_generated = True
                    continue
                if key in files:
                    raise ValueError(f"duplicate {platform} ZIP path: {path!r}")
                with archive.open(entry) as member:
                    if files is notices:
                        identity = notice_identity(member, expected[path], platform, path)
                    else:
                        prefix = member.read(4) if main else b""
                        if main and prefix not in MACH_O_MAGIC:
                            continue
                        identity = file_identity(member, prefix)
                if identity["size_bytes"] != entry.file_size:
                    raise ValueError(f"wrong {platform} ZIP member size: {path!r}")
                files[key] = {"path": path, **identity}
    except (BadZipFile, EOFError, RuntimeError, zlib.error) as error:
        raise ValueError(f"invalid {platform} ZIP artifact") from error
    if not found_generated:
        raise ValueError("missing Flutter notice file")
    if len(notices) != len(expected):
        raise ValueError(f"missing {platform} supplemental notices")
    inventory = {"notice_files": [notices[key] for key in sorted(notices)]}
    if main and main not in code:
        raise ValueError(f"{platform} ZIP must contain a Mach-O candidate at {main}")
    if windows:
        for required in ("Release/kotoha.exe", WINDOWS_AOT):
            if required.casefold() not in code:
                raise ValueError(f"Windows ZIP must contain {required}")
    if platform == "android":
        if not code:
            raise ValueError("APK has no native libraries")
        if "lib" in blocked or any(path.rpartition("/")[0] in blocked for path in code):
            raise ValueError("blocked Android library directory")
        if "classes.dex" not in dex:
            raise ValueError("APK must contain classes.dex")
        inventory["android_dex_files"] = [dex[key] for key in sorted(dex)]
    if code:
        inventory[f"{platform}_code_files"] = [code[key] for key in sorted(code)]
    return inventory


def staged_sodium(project: Path) -> dict:
    config = project / ".dart_tool/package_config.json"
    try:
        packages = json.loads(config.read_text(encoding="utf-8"))["packages"]
        root, = (p["rootUri"] for p in packages if p["name"] == "sodium")
        uri = urlsplit(root)
        if not root or uri.scheme not in ("", "file") or uri.netloc or uri.query or uri.fragment:
            raise ValueError
        package = Path(url2pathname(uri.path))
        if package.is_absolute() != bool(uri.scheme):
            raise ValueError
        archive = config.parent / package / "3rdparty/libsodium-1.0.21-stable.tar.gz"
        with archive.open("rb") as source:
            digest = file_identity(source)["sha256"]
    except (OSError, ValueError, TypeError, KeyError, AttributeError):
        raise ValueError("cannot resolve or read sodium source archive") from None
    if digest != SODIUM_ARCHIVE_SHA256:
        raise ValueError("sodium source archive differs from reviewed input")
    try:
        with (project / "build/native_assets/windows/libsodium.dll").open("rb") as dll:
            return file_identity(dll)
    except OSError:
        raise ValueError("cannot read staged libsodium.dll") from None


def bind_windows(stream: BinaryIO, imports: dict, runtime: dict, *, project: Path = PROJECT) -> str:
    """Bind the transfer digest to Windows probes and the sodium handoff."""
    digest = file_identity(stream)["sha256"]
    inventory = archive_inventory(stream, "windows")
    files = {item["path"].casefold(): item for item in inventory["windows_code_files"]}

    staged = staged_sodium(project)
    path = "Release/libsodium.dll"
    if not staged["size_bytes"] or files.get(path.casefold()) != {"path": path, **staged}:
        raise ValueError("Windows ZIP does not match staged libsodium.dll")

    def match(relative, record):
        member = files.get("release/" + relative.casefold())
        if (not member or type(record.get("size")) is not int
                or member["size_bytes"] != record["size"]
                or member["sha256"] != record.get("sha256")):
            raise ValueError(f"Windows ZIP does not match probe for {relative}")

    try:
        exe = runtime["exe"]
        if (imports["exe"] != "kotoha.exe" or exe["basename"] != "kotoha.exe"
                or exe["classified_path"] != "app/kotoha.exe"):
            raise ValueError("unexpected Windows probe executable")
        match("kotoha.exe", imports)
        match("kotoha.exe", exe)
        providers = runtime["providers"]
        if not isinstance(providers, list) or len(providers) != runtime["counts"]["providers"]:
            raise ValueError("incomplete Windows provider list")
        for provider in providers:
            root, _, relative = provider["classified_path"].partition("/")
            if root == "app":
                match(relative, provider)
            elif root not in ("windows", "redacted"):
                raise ValueError("unknown Windows provider classification")
    except (KeyError, TypeError, AttributeError) as error:
        raise ValueError("malformed Windows probe evidence") from error
    return digest


def build_manifest(
    *,
    artifact: Path,
    platform: str,
    architecture: str | None = None,
    source_ref: str,
    event_name: str,
    source_revision: str,
    run_id: str,
    run_attempt: str,
    run_url: str,
    retention_days: int,
    validation_jobs: dict[str, object],
    builder_architecture: str,
    windows_zip_sha256: str | None = None,
) -> dict[str, object]:
    is_tag = tag_evidence_route(source_ref, event_name)
    if not GIT_SHA_RE.fullmatch(source_revision):
        raise ValueError("source revision must be a full lowercase Git object ID")
    if not artifact.is_file() or artifact.is_symlink() or artifact.stat().st_size == 0:
        raise ValueError("artifact must be a nonempty regular file")
    if platform == "android" and architecture is not None:
        raise ValueError("Android architecture is derived from the APK")
    if (
        not builder_architecture
        or builder_architecture == "unknown"
        or not re.fullmatch(r"[A-Za-z0-9][A-Za-z0-9._,+ -]{0,63}", builder_architecture)
    ):
        raise ValueError("builder architecture is missing or invalid")
    run_id_number = parse_ci_integer(run_id, "CI run ID")
    run_attempt_number = parse_ci_integer(run_attempt, "CI run attempt")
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
    results = passed_validation_jobs(validation_jobs, platform, is_tag)

    with artifact.open("rb") as stream:
        package = {"filename": artifact.name, **file_identity(stream)}
        if platform == "windows" and package["sha256"] != windows_zip_sha256:
            raise ValueError("Windows ZIP digest does not match the probed build")
        inventory = archive_inventory(stream, platform)

    if platform == "android":
        libraries = inventory["android_code_files"]
        architecture = ",".join(sorted({item["path"].split("/")[1] for item in libraries}))
    if not architecture or not re.fullmatch(r"[A-Za-z0-9][A-Za-z0-9._,+ -]{0,63}", architecture):
        raise ValueError("artifact architecture is missing or invalid")
    notarization_status = "not_notarized" if platform == "macos" else "not_applicable"
    return {
        "schema_version": 8,
        "product": "Kotoha",
        "artifact_kind": "unsigned_ci_evidence_only",
        "source_ref": source_ref,
        "source_revision": source_revision,
        "platform": platform,
        "architecture": architecture,
        "builder_architecture": builder_architecture,
        "artifact": package,
        **inventory,
        "ci": {
            "run_id": run_id_number,
            "run_attempt": run_attempt_number,
            "run_url": run_url,
            "validation_jobs": results,
            "artifact_retention_days": retention_days,
        },
        "signing_status": "unsigned_or_adhoc" if platform in {"ios", "macos"} else "unsigned",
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
        f"Signature status: {manifest['signing_status']}; publisher identity: none. "
        "This is not a consumer release or an acceptance result.\n"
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


def plan_command() -> None:
    is_tag = tag_evidence_route(os.environ["GITHUB_REF"], os.environ["GITHUB_EVENT_NAME"])
    validation_jobs = read_validation_jobs(os.environ["VALIDATION_RESULTS"])
    include = []
    for platform in PLATFORM_VALIDATION_JOBS:
        try:
            passed = passed_validation_jobs(validation_jobs, platform, is_tag)
        except ValueError as error:
            print(f"Skipping unsigned {platform} CI evidence: {error}")
        else:
            include.append({
                "platform": platform,
                "runner": PLATFORM_RUNNERS[platform],
                "validation_results": json.dumps({
                    name: {"result": result} for name, result in passed.items()
                }),
            })
    # No output means no build jobs, not a successful no-op artifact job.
    if include:
        with open(os.environ["GITHUB_OUTPUT"], "a", encoding="utf-8") as output:
            output.write("matrix=" + json.dumps({"include": include}) + "\n")


def manifest_command(args: argparse.Namespace) -> None:
    server_url = os.environ["GITHUB_SERVER_URL"].rstrip("/")
    repository = os.environ["GITHUB_REPOSITORY"]
    run_id = os.environ["GITHUB_RUN_ID"]
    run_attempt = os.environ["GITHUB_RUN_ATTEMPT"]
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
        event_name=os.environ["GITHUB_EVENT_NAME"],
        source_revision=os.environ["GITHUB_SHA"],
        run_id=run_id,
        run_attempt=run_attempt,
        run_url=run_url,
        retention_days=args.retention_days,
        validation_jobs=validation_jobs,
        builder_architecture=builder_architecture,
        windows_zip_sha256=os.environ.get("WINDOWS_ZIP_SHA256"),
    )
    write_manifest_files(manifest, Path(args.artifact), Path(args.output_dir))


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    subparsers = parser.add_subparsers(dest="command", required=True)
    subparsers.add_parser("validate-tag", help="check a tag's version and main ancestry")
    subparsers.add_parser("plan", help="emit a matrix of eligible unsigned CI artifact builds")
    bind = subparsers.add_parser("bind-windows", help="compare ZIP with Windows probes")
    for name in ("artifact", "imports", "runtime"):
        bind.add_argument(f"--{name}", type=Path, required=True)
    manifest_parser = subparsers.add_parser("manifest", help="write artifact hash and disclosure records")
    manifest_parser.add_argument("--artifact", required=True)
    manifest_parser.add_argument("--platform", choices=sorted(PLATFORM_VALIDATION_JOBS), required=True)
    manifest_parser.add_argument("--architecture", help="required except on Android (derived from APK)")
    manifest_parser.add_argument("--output-dir", required=True)
    manifest_parser.add_argument("--retention-days", type=int, required=True)
    args = parser.parse_args()
    try:
        if args.command == "validate-tag":
            validate_tag_command()
        elif args.command == "plan":
            plan_command()
        elif args.command == "bind-windows":
            with args.artifact.open("rb") as stream:
                digest = bind_windows(stream, json.loads(args.imports.read_text(encoding="utf-8")),
                                      json.loads(args.runtime.read_text(encoding="utf-8")))
            with open(os.environ["GITHUB_OUTPUT"], "a", encoding="utf-8") as output:
                output.write(f"sha256={digest}\n")
        else:
            manifest_command(args)
    except (OSError, ValueError, KeyError, subprocess.CalledProcessError) as error:
        print(f"Unsigned CI artifact evidence refused: {error}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
