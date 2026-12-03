"""Offline tests for the r28c source-info and pinned Git capture."""
from functools import partial
import hashlib
import json
from pathlib import Path
import shutil
import subprocess
import tempfile
import time
import unittest
from unittest import mock

import capture_android_patch_sources as capture


_BASE = "3b5e7c83a6e226d5bd7ed2e9b67449b64812074c"
_LINK = "https://android.googlesource.com/toolchain/llvm_android/+/e727bfb014bd436f581a66a450c939a6983a1fc3/"
_EXACT = "patches/Revert-Fix-diagnostic-for-stdatomic.h-before-C++23.patch"
_RELOCATED = (
    "patches/cherry/9a2fd97d391caf1060e303f636d7113501788d2f-r530567.patch",
    "patches/cherry/b433076fcbacba8a3b91446390bbea5843322bcd-v2.patch",
)
_DECLARED = (_EXACT, *(path.replace("/cherry/", "/") for path in _RELOCATED))

_requires_source_info_open_flags = unittest.skipUnless(
    all(hasattr(capture.os, flag) for flag in ("O_NOFOLLOW", "O_NONBLOCK")),
    "requires secure source-info open flags O_NOFOLLOW and O_NONBLOCK",
)


def _source(paths):
    base = f"Base revision: [{_BASE}](https://github.com/llvm/llvm-project/commits/{_BASE})\n\n"
    return (base + "\n".join(f'- [[Clang] Example (#123)]({_LINK}{path})' for path in paths)).encode()


class SourceInfoTest(unittest.TestCase):
    def test_accepts_literal_pinned_links_only(self):
        valid = _source(_DECLARED)
        parse = partial(capture._parse_source_info, expected_count=len(_DECLARED))
        self.assertEqual(parse(valid), set(_DECLARED))
        self.assertEqual(capture._PATCH_COUNT, 51)
        with self.assertRaisesRegex(ValueError, "count"):
            capture._parse_source_info(valid)
        cases = {
            "wrong host": valid.replace(b"android.googlesource.com", b"example.invalid", 1),
            "credentials": valid.replace(b"//android", b"//account@android", 1),
            "mutable ref": valid.replace(capture._REVISION.encode(), b"refs/heads/main", 1),
            "escaped path": _source(["patches/%2e%2e/other.patch", *_DECLARED[1:]]),
            "traversal": _source(["patches/../other.patch", *_DECLARED[1:]]),
            "query": _source([_DECLARED[0] + "?format=TEXT", *_DECLARED[1:]]),
            "fragment": _source([_DECLARED[0] + "#patch", *_DECLARED[1:]]),
            "second link": valid.replace(b"Example (#123)", b"x](//example.invalid) [x", 1),
            "duplicate": _source([_DECLARED[1], *_DECLARED[1:]]),
            "extra": _source([*_DECLARED, "patches/extra.patch"]),
            "missing": _source(_DECLARED[:-1]),
            "bad UTF-8": valid.replace(b"Example", b"\xff", 1),
        }
        for case, data in cases.items():
            with self.subTest(case=case), self.assertRaises(ValueError):
                parse(data)

    @_requires_source_info_open_flags
    def test_digest_and_file_bounds_precede_git_access(self):
        with tempfile.TemporaryDirectory() as temporary, mock.patch.object(capture, "_git") as git:
            root = Path(temporary)
            source = root / capture._SOURCE_INFO
            source.parent.mkdir(parents=True)
            source.write_bytes(_source(_DECLARED))
            output = root / "capture"
            with self.assertRaisesRegex(ValueError, "SHA-256"):
                capture.capture(root, output, 100_000, 10)
            with self.assertRaisesRegex(ValueError, "byte bound"):
                capture.capture(root, output, 1, 10)
            source.unlink()
            source.symlink_to(output)
            with self.assertRaises(OSError):
                capture.capture(root, output, 100_000, 10)
            git.assert_not_called()
            self.assertFalse(output.exists())

    def test_diff_paths_fail_closed(self):
        valid = b"diff --git a/old b/new\r\n"
        self.assertEqual(capture._changed_paths(valid), ["new", "old"])
        cases = (b'diff --git "a/quoted" "b/quoted"', b"diff --git a/../escape b/path",
                 b"diff --git a//absolute b/path", b"diff --git a/one b/.GiT./config",
                 b"diff --git a/one b/path\x00tail", b"diff --git a/one b/\xff",
                 b"diff --git a/one b/one b/extra")
        for data in cases:
            with self.subTest(data=data), self.assertRaises(ValueError):
                capture._changed_paths(valid + data)
        with self.assertRaisesRegex(ValueError, "missing"):
            capture._changed_paths(b"not a diff")

    def test_tree_rows_reject_bad_ids_and_duplicate_paths(self):
        row = b"100644 blob " + b"1" * 40 + b"\t" + _EXACT.encode() + b"\0"
        for index in (row.replace(b"1" * 40, b"X" * 40), row * 2, row[:-1]):
            with self.subTest(index=index), self.assertRaises(ValueError):
                capture._patch_blobs(index, {_EXACT})


@unittest.skipUnless(shutil.which("git"), "git is required for synthetic object fixtures")
class GitCaptureTest(unittest.TestCase):
    def setUp(self):
        temporary = tempfile.TemporaryDirectory()
        self.addCleanup(temporary.cleanup)
        self.root = Path(temporary.name)
        self.repo = self.root / "repo"
        self.repo.mkdir()
        self.git("init", "--quiet", "--object-format=sha1", "--template=")
        self.contents = {}
        for index, path in enumerate((_EXACT, *_RELOCATED)):
            data = f"synthetic body {index}\ndiff --git a/libcxx/old.cpp b/libcxx/new.cpp\n".encode()
            self.contents[path] = data
            local = self.repo / path
            local.parent.mkdir(parents=True, exist_ok=True)
            local.write_bytes(data)
        (self.repo / _EXACT.replace("patches/", "patches/cherry/")).write_bytes(b"basename decoy")
        source = self.root / capture._SOURCE_INFO
        source.parent.mkdir(parents=True)
        self.source = _source(_DECLARED)
        source.write_bytes(self.source)
        self.output = self.root / "capture"

    def git(self, *args):
        return subprocess.check_output(
            ["git", "-C", self.repo, *args], env=capture._git_environment(), timeout=5,
        ).decode("ascii").strip()

    def run_capture(self, max_bytes=10_000):
        self.git("add", "--all")
        self.git("-c", "user.name=Fixture", "-c", "user.email=fixture@example.invalid",
                 "commit", "--quiet", "-m", "synthetic patch source")
        self.revision = self.git("rev-parse", "HEAD")
        with (mock.patch.object(capture, "_REVISION", self.revision),
              mock.patch.object(capture, "_REPOSITORY", self.repo.as_uri()),
              mock.patch.object(capture, "_SOURCE_INFO_SHA256", hashlib.sha256(self.source).hexdigest()),
              mock.patch.object(capture, "_parse_source_info",
                                partial(capture._parse_source_info, expected_count=len(_DECLARED)))):
            return capture.capture(self.root, self.output, max_bytes, 10)

    @_requires_source_info_open_flags
    def test_one_pinned_fetch_and_manifest_only(self):
        self.contents[_RELOCATED[0]] = self.contents[_EXACT]
        (self.repo / _RELOCATED[0]).write_bytes(self.contents[_EXACT])
        with mock.patch.object(capture, "_git", wraps=capture._git) as git:
            manifest = self.run_capture()
        fetch, = [call.args for call in git.call_args_list if "fetch" in call.args[1]]
        self.assertEqual(fetch[1][-2:], [self.repo.as_uri(), self.revision])
        self.assertFalse(fetch[0].exists())
        self.assertEqual(manifest["revision"], self.revision)
        self.assertEqual(manifest["tree"], self.git("rev-parse", "HEAD^{tree}"))
        self.assertEqual(manifest["source_info"]["sha256"], hashlib.sha256(self.source).hexdigest())
        files = manifest["files"]
        self.assertEqual([row["path"] for row in files], sorted(self.contents))
        self.assertEqual({row["path"]: row["declared_path"] for row in files},
                         dict(zip((_EXACT, *_RELOCATED), _DECLARED)))
        for row in files:
            data = self.contents[row["path"]]
            self.assertEqual(row["git_blob_id"], self.git("rev-parse", f'HEAD:{row["path"]}'))
            self.assertEqual(row["sha256"], hashlib.sha256(data).hexdigest())
            self.assertEqual(row["bytes"], len(data))
            self.assertEqual(row["changed_paths"], ["libcxx/new.cpp", "libcxx/old.cpp"])
        blob_ids = {row["path"]: row["git_blob_id"] for row in files}
        self.assertEqual(blob_ids[_EXACT], blob_ids[_RELOCATED[0]])
        self.assertEqual(manifest["patch_bytes"], sum(map(len, self.contents.values())))
        self.assertEqual(manifest["total_bytes"], len(self.source) + manifest["tree_index_bytes"]
                         + manifest["patch_bytes"])
        only_file, = self.output.iterdir()
        self.assertEqual(only_file.name, "manifest.json")
        stored = only_file.read_bytes()
        self.assertEqual(manifest.pop("manifest_sha256"), hashlib.sha256(stored).hexdigest())
        self.assertEqual(json.loads(stored), manifest)

    @_requires_source_info_open_flags
    def test_rejects_missing_exact_path_despite_basename_match(self):
        (self.repo / _EXACT).unlink()
        with self.assertRaisesRegex(ValueError, "missing declared patch paths"):
            self.run_capture()
        self.assertFalse(self.output.exists())

    @_requires_source_info_open_flags
    def test_rejects_symlink_in_place_of_regular_blob(self):
        path = self.repo / _EXACT
        path.unlink()
        path.symlink_to("unlisted.patch")
        with self.assertRaisesRegex(ValueError, "regular Git blob"):
            self.run_capture()
        self.assertFalse(self.output.exists())

    @_requires_source_info_open_flags
    def test_rejects_directory_at_relocated_alias(self):
        alias = self.repo / _DECLARED[1]
        alias.mkdir()
        (alias / "other.patch").touch()
        with self.assertRaisesRegex(ValueError, "ambiguous relocated"):
            self.run_capture()
        self.assertFalse(self.output.exists())

    @_requires_source_info_open_flags
    def test_budget_rejects_oversized_blob_before_reading(self):
        with (mock.patch.object(capture, "_git", wraps=capture._git) as git,
              self.assertRaisesRegex(RuntimeError, "payloads exceed")):
            (self.repo / _RELOCATED[1]).write_bytes(b"x" * 4096)
            self.run_capture(max_bytes=2048)
        oid = self.git("rev-parse", f"HEAD:{_RELOCATED[1]}")
        self.assertNotIn(["cat-file", "blob", oid], [call.args[1] for call in git.call_args_list])
        self.assertFalse(self.output.exists())

    def test_git_uses_shared_deadline(self):
        with self.assertRaisesRegex(RuntimeError, "deadline"):
            capture._git(self.repo, ["rev-parse", "HEAD"], time.monotonic() - 1)


if __name__ == "__main__":
    unittest.main()
