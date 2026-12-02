"""Capture metadata only for the installed r28c Clang source-info patch list."""
import argparse
import hashlib
import io
import json
import os
from pathlib import Path
import re
import shutil
import stat
import subprocess
import tempfile
import time


_REPOSITORY = "https://android.googlesource.com/toolchain/llvm_android"
_REVISION = "e727bfb014bd436f581a66a450c939a6983a1fc3"
_BASE_REVISION = "3b5e7c83a6e226d5bd7ed2e9b67449b64812074c"
_SOURCE_INFO = Path("toolchains/llvm/prebuilt/linux-x86_64/clang_source_info.md")
_SOURCE_INFO_SHA256 = "8ffa6ebc4941a0f0de492584444c08b65ce96ba32d824d674fd35aa0398f1454"
_PATCH_COUNT = 51
# The two packaged URLs that omit cherry/ at the pinned commit.
_RELOCATED = {
    f"patches/{name}": f"patches/cherry/{name}"
    for name in (
        "9a2fd97d391caf1060e303f636d7113501788d2f-r530567.patch",
        "b433076fcbacba8a3b91446390bbea5843322bcd-v2.patch",
    )
}
_PATCH_LINK = re.compile(
    rf"- \[(?P<label>[^\x00-\x1f\x7f]+)\]\({re.escape(_REPOSITORY)}/\+/{_REVISION}/"
    r"(?P<path>patches/(?:cherry/)?[A-Za-z0-9][A-Za-z0-9._+-]*\.patch)\)"
)
_OBJECT_ID = re.compile(rb"[0-9a-f]{40}")
_DIFF_HEADER = re.compile(r"diff --git a/([A-Za-z0-9_.+@,=/\-]+) b/([A-Za-z0-9_.+@,=/\-]+)")


def _parse_source_info(data, expected_count=_PATCH_COUNT):
    lines = data.decode("utf-8").split("\n")
    base = (f"Base revision: [{_BASE_REVISION}]"
            f"(https://github.com/llvm/llvm-project/commits/{_BASE_REVISION})")
    if lines[-1] == "":
        lines.pop()
    if lines[:2] != [base, ""]:
        raise ValueError("unexpected Clang source-info header")
    paths = set()
    for line in lines[2:]:
        match = _PATCH_LINK.fullmatch(line)
        if not match or any(token in match["label"] for token in ("://", "](", "\\")):
            raise ValueError("unexpected Clang source-info patch link")
        path = match["path"]
        if path in paths:
            raise ValueError("duplicate Clang source-info patch path")
        paths.add(path)
    if len(paths) != expected_count:
        raise ValueError("unexpected Clang source-info patch count")
    return paths


def _source_info(ndk, max_bytes):
    path = Path(ndk)
    for component in (".", *_SOURCE_INFO.parts[:-1]):
        path /= component
        if not stat.S_ISDIR(path.lstat().st_mode):
            raise ValueError("Clang source-info parent is not a regular directory")
    with os.fdopen(os.open(path / _SOURCE_INFO.name, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK), "rb") as source:
        info = os.fstat(source.fileno())
        if not stat.S_ISREG(info.st_mode) or info.st_size > max_bytes:
            raise ValueError("Clang source-info is not a regular file within the byte bound")
        data = source.read(info.st_size + 1)
    if len(data) != info.st_size or hashlib.sha256(data).hexdigest() != _SOURCE_INFO_SHA256:
        raise ValueError("Clang source-info SHA-256 does not match pinned r28c bytes")
    return _parse_source_info(data), len(data)


def _remaining(deadline):
    remaining = deadline - time.monotonic()
    if remaining <= 0:
        raise RuntimeError("patch source-capture deadline expired")
    return remaining


def _git_environment():
    environment = {name: value for name, value in os.environ.items() if not name.startswith("GIT_")}
    environment.update({
        "GIT_CONFIG_NOSYSTEM": "1",
        "GIT_CONFIG_GLOBAL": os.devnull,
        "GIT_TERMINAL_PROMPT": "0",
        "GIT_OPTIONAL_LOCKS": "0",
    })
    return environment


def _git(repository, arguments, deadline, *, input_data=None):
    try:
        result = subprocess.run(
            ["git", "-C", str(repository), *arguments], input=input_data,
            stdout=subprocess.PIPE, stderr=subprocess.DEVNULL,
            timeout=_remaining(deadline), check=False, env=_git_environment(),
        )
    except subprocess.TimeoutExpired as error:
        raise RuntimeError("patch source-capture deadline expired") from error
    except OSError as error:
        raise RuntimeError("Git source-capture command is unavailable") from error
    if result.returncode:
        raise RuntimeError(f"Git source-capture command failed (exit {result.returncode})")
    return result.stdout


def _patch_blobs(index, paths):
    wanted = {_RELOCATED.get(path, path).encode("ascii"): path for path in paths}
    if len(wanted) != len(paths):
        raise ValueError("ambiguous Clang source-info patch path")
    aliases = {path.encode("ascii") for path in paths & _RELOCATED.keys()}
    rows = index.split(b"\0")
    if rows.pop() != b"":
        raise ValueError("pinned patch-tree index is malformed")
    blobs = {}
    for row in rows:
        meta, separator, path = row.partition(b"\t")
        if not separator:
            raise ValueError("pinned patch-tree entry is malformed")
        if path in aliases:
            raise ValueError("ambiguous relocated Clang source-info patch path")
        if path not in wanted:
            continue
        mode, kind, oid = meta.split(b" ", 2)
        if path in blobs or mode not in (b"100644", b"100755") or kind != b"blob" or not _OBJECT_ID.fullmatch(oid):
            raise ValueError("pinned patch is duplicate or not a regular Git blob")
        blobs[path] = oid
    if blobs.keys() != wanted.keys():
        raise ValueError("pinned source is missing declared patch paths")
    return [(path.decode("ascii"), wanted[path], blobs[path]) for path in sorted(blobs)]


def _changed_paths(data):
    text = data.decode("utf-8")
    if "\0" in text:
        raise ValueError("pinned patch is not UTF-8 diff text")
    paths = set()
    for line in io.StringIO(text, newline="\n"):
        if not line.startswith("diff --git"):
            continue
        header = line[:-2] if line.endswith("\r\n") else line.removesuffix("\n")
        match = _DIFF_HEADER.fullmatch(header)
        if not match:
            raise ValueError("malformed or unsafe diff --git header")
        for path in match.groups():
            if any(not part or part.endswith(".") or part.lower() == ".git" for part in path.split("/")):
                raise ValueError("unsafe diff --git path")
            paths.add(path)
    if not paths:
        raise ValueError("pinned patch is missing diff --git paths")
    return sorted(paths)


def _capture_patches(repository, paths, max_bytes, deadline):
    fetched = _git(repository, ["rev-parse", "--verify", "FETCH_HEAD^{commit}"], deadline)
    if fetched != _REVISION.encode("ascii") + b"\n":
        raise RuntimeError("remote returned a commit other than the pinned revision")
    tree = _git(repository, ["rev-parse", "--verify", f"{_REVISION}^{{tree}}"], deadline).removesuffix(b"\n")
    if not _OBJECT_ID.fullmatch(tree):
        raise ValueError("pinned source tree ID is malformed")

    # Include directory entries so a tree at an old relocated path isn't silently ignored.
    candidates = paths | {_RELOCATED[path] for path in paths & _RELOCATED.keys()}
    index = _git(repository, ["ls-tree", "-r", "-t", "-z", _REVISION, "--", *sorted(candidates)], deadline)
    if len(index) > max_bytes:
        raise RuntimeError("pinned patch-tree index exceeds the configured byte bound")
    selected = _patch_blobs(index, paths)
    sizes = _git(repository, ["cat-file", "--batch-check=%(objecttype) %(objectsize)"], deadline,
                 input_data=b"".join(oid + b"\n" for _, _, oid in selected)).split(b"\n")
    if sizes.pop() != b"" or len(sizes) != len(selected):
        raise ValueError("pinned patch blob sizes are malformed")
    records = []
    total_bytes = len(index)
    for (path, declared, oid), entry in zip(selected, sizes):
        match = re.fullmatch(rb"blob ([1-9][0-9]*)", entry)
        if not match:
            raise ValueError("pinned patch object is not a nonempty Git blob")
        size = int(match[1])
        if size > max_bytes - total_bytes:
            raise RuntimeError("patch index and payloads exceed the configured byte bound")
        data = _git(repository, ["cat-file", "blob", oid.decode("ascii")], deadline)
        if len(data) != size:
            raise RuntimeError("pinned patch blob size changed during capture")
        records.append({"path": path, "declared_path": declared, "git_blob_id": oid.decode("ascii"),
                        "bytes": size, "sha256": hashlib.sha256(data).hexdigest(),
                        "changed_paths": _changed_paths(data)})
        total_bytes += size
    return tree.decode("ascii"), len(index), total_bytes - len(index), records


def capture(ndk, output, max_bytes, timeout_seconds):
    if any(type(value) is not int or value <= 0 for value in (max_bytes, timeout_seconds)):
        raise ValueError("capture byte and time bounds must be positive integers")
    deadline = time.monotonic() + timeout_seconds
    destination = Path(output)
    if destination.exists() or destination.is_symlink() or not destination.parent.is_dir():
        raise ValueError("capture output must be a new directory under an existing directory")
    paths, source_bytes = _source_info(ndk, max_bytes)
    with tempfile.TemporaryDirectory(prefix="kotoha-android-llvm-") as temporary:
        repository = Path(temporary)
        _git(repository, ["init", "--bare", "--quiet", "--object-format=sha1", "--template="], deadline)
        _git(repository, ["-c", "fetch.fsckObjects=true", "fetch", "--depth=1", "--no-tags",
                          "--no-recurse-submodules", "--quiet", _REPOSITORY, _REVISION], deadline)
        tree, index_bytes, patch_bytes, records = _capture_patches(
            repository, paths, max_bytes - source_bytes, deadline,
        )

    manifest = {
        "schema": 2,
        "repository": _REPOSITORY,
        "revision": _REVISION,
        "tree": tree,
        "capture_scope": "metadata only for the installed r28c Clang source-info patch list; diff paths do not prove patch application",
        "source_info": {"path": _SOURCE_INFO.as_posix(), "bytes": source_bytes, "sha256": _SOURCE_INFO_SHA256},
        "max_bytes": max_bytes,
        "tree_index_bytes": index_bytes,
        "patch_bytes": patch_bytes,
        "total_bytes": source_bytes + index_bytes + patch_bytes,
        "files": records,
    }
    manifest_bytes = (json.dumps(manifest, indent=2, sort_keys=True) + "\n").encode("utf-8")
    if len(manifest_bytes) > max_bytes:
        raise ValueError("patch manifest exceeds the configured byte bound")
    _remaining(deadline)
    destination.mkdir()
    try:
        (destination / "manifest.json").write_bytes(manifest_bytes)
        _remaining(deadline)
    except Exception:
        shutil.rmtree(destination)
        raise
    return {**manifest, "manifest_sha256": hashlib.sha256(manifest_bytes).hexdigest()}


def positive_int(value):
    if not value.isascii() or not value.isdigit() or int(value) <= 0:
        raise argparse.ArgumentTypeError("expected a positive integer")
    return int(value)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--ndk", required=True, type=Path)
    parser.add_argument("--output", required=True, type=Path)
    parser.add_argument("--max-bytes", required=True, type=positive_int,
                        help="bound source-info, selected tree index and selected patch blob bytes in total, "
                             "and manifest size separately")
    parser.add_argument("--fetch-timeout-seconds", required=True, type=positive_int,
                        help="shared capture deadline, including the one shallow Git fetch; "
                             "transport pack bytes are not measured")
    args = parser.parse_args()
    manifest = capture(args.ndk, args.output, args.max_bytes, args.fetch_timeout_seconds)
    print("Captured pinned Android LLVM patches: " + json.dumps({
        "files": len(manifest["files"]),
        "bytes": manifest["total_bytes"],
        "revision": manifest["revision"],
        "manifest_sha256": manifest["manifest_sha256"],
    }, sort_keys=True))


if __name__ == "__main__":
    try:
        main()
    except (OSError, UnicodeError):
        raise SystemExit("FAIL: patch source-capture I/O or encoding error") from None
    except (RuntimeError, ValueError) as error:
        raise SystemExit(f"FAIL: {error}") from None
