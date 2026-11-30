import hashlib
import json
from pathlib import Path
import subprocess
import tempfile
import unittest
from unittest import mock

from tools.check_unsigned_apple_bundle import check_unsigned, code_objects
from tools.release_artifacts import (
    build_manifest,
    read_package_version,
    read_validation_jobs,
    validate_release_tag,
    write_manifest_files,
)


class ReleaseArtifactTests(unittest.TestCase):
    def test_release_tag_matches_pubspec_and_main_ancestry(self):
        self.assertEqual(
            validate_release_tag("v0.1.0", "a" * 40, "0.1.0+1", True), "0.1.0"
        )
        for tag, revision, version, on_main in (
            ("v0.1.1", "a" * 40, "0.1.0+1", True),
            ("v0.1.0", "not-a-full-sha", "0.1.0+1", True),
            ("v0.1.0", "a" * 40, "0.1.0+1", False),
            ("v01.0.0", "a" * 40, "01.0.0+1", True),
        ):
            with self.subTest(tag=tag, revision=revision, version=version, on_main=on_main):
                with self.assertRaises(ValueError):
                    validate_release_tag(tag, revision, version, on_main)

    def test_package_version_and_validation_results_are_bound(self):
        with tempfile.TemporaryDirectory() as temporary:
            version_file = Path(temporary) / "pubspec.yaml"
            version_file.write_text("name: kotoha\nversion: '1.2.3-beta.1+7'\n", encoding="utf-8")
            self.assertEqual(read_package_version(version_file), "1.2.3-beta.1+7")
        self.assertEqual(
            read_validation_jobs('{"design":{"result":"success"},"tests":{"result":"success"}}'),
            {"design": "success", "tests": "success"},
        )
        for results in ('{}', '{"tests":{"result":"failure"}}', "not-json"):
            with self.subTest(results=results):
                with self.assertRaises(ValueError):
                    read_validation_jobs(results)

    def test_manifest_records_exact_package_hash_without_acceptance_claim(self):
        with tempfile.TemporaryDirectory() as temporary:
            output = Path(temporary)
            package = output / "kotoha-android-v0.1.0-unsigned.apk"
            payload = b"bounded package bytes"
            package.write_bytes(payload)
            validation_jobs = {"design-contracts": "success", "android": "success"}
            manifest = build_manifest(
                artifact=package,
                platform="android",
                architecture="arm64-v8a,x86_64",
                tag="v0.1.0",
                source_revision="a" * 40,
                run_id="12345",
                run_url="https://github.com/example/kotoha/actions/runs/12345",
                retention_days=90,
                validation_jobs=validation_jobs,
                builder_architecture="X64",
            )
            write_manifest_files(manifest, package, output)
            loaded = json.loads((output / "release-manifest.json").read_text(encoding="utf-8"))
            self.assertEqual(loaded["artifact"]["sha256"], hashlib.sha256(payload).hexdigest())
            self.assertEqual(loaded["artifact"]["size_bytes"], len(payload))
            self.assertEqual(loaded["source_revision"], "a" * 40)
            self.assertEqual(loaded["ci"]["validation_jobs"], validation_jobs)
            self.assertEqual(loaded["ci"]["run_id"], 12345)
            self.assertEqual(loaded["ci"]["artifact_retention_days"], 90)
            self.assertEqual(loaded["signing_status"], "unsigned")
            self.assertEqual(loaded["notarization_status"], "not_applicable")
            macos_manifest = build_manifest(
                artifact=package,
                platform="macos",
                architecture="arm64",
                tag="v0.1.0",
                source_revision="a" * 40,
                run_id="12345",
                run_url="https://github.com/example/kotoha/actions/runs/12345",
                retention_days=90,
                validation_jobs=validation_jobs,
                builder_architecture="arm64",
            )
            self.assertEqual(macos_manifest["notarization_status"], "not_notarized")
            self.assertEqual(loaded["installability_status"], "not_verified")
            self.assertEqual(loaded["platform_support_status"], "not_established")
            self.assertEqual(loaded["product_acceptance_status"], "not_established")
            self.assertIn("not a consumer release", (output / "UNSIGNED-DISCLOSURE.txt").read_text())
            self.assertIn(hashlib.sha256(payload).hexdigest(), (output / "SHA256SUMS").read_text())

    def test_manifest_refuses_invalid_platform_or_validation(self):
        with tempfile.TemporaryDirectory() as temporary:
            package = Path(temporary) / "package.zip"
            package.write_bytes(b"package")
            common = dict(
                artifact=package,
                architecture="arm64",
                tag="v0.1.0",
                source_revision="a" * 40,
                run_id="1",
                run_url="https://github.com/example/kotoha/actions/runs/1",
                retention_days=90,
                builder_architecture="arm64",
            )
            for overrides in (
                {"platform": "linux", "validation_jobs": {"tests": "success"}},
                {"platform": "ios", "validation_jobs": {"tests": "failure"}},
                {"platform": "ios", "validation_jobs": {}},
            ):
                with self.subTest(overrides=overrides):
                    with self.assertRaises(ValueError):
                        build_manifest(**common, **overrides)

    def test_apple_bundle_scan_includes_nested_code_and_executable(self):
        with tempfile.TemporaryDirectory() as temporary:
            app = Path(temporary) / "Kotoha.app"
            executable = app / "Contents" / "MacOS" / "Kotoha"
            framework = app / "Contents" / "Frameworks" / "FlutterMacOS.framework"
            executable.parent.mkdir(parents=True)
            framework.mkdir(parents=True)
            executable.write_text("executable", encoding="utf-8")
            executable.chmod(0o755)
            found = set(code_objects(app))
            self.assertIn(app, found)
            self.assertIn(executable, found)
            self.assertIn(framework, found)

    def test_apple_bundle_check_accepts_only_unsigned_code(self):
        with tempfile.TemporaryDirectory() as temporary:
            app = Path(temporary) / "Kotoha.app"
            executable = app / "Contents" / "MacOS" / "Kotoha"
            executable.parent.mkdir(parents=True)
            executable.write_text("executable", encoding="utf-8")
            executable.chmod(0o755)
            unsigned = subprocess.CompletedProcess([], 1, stdout="code object is not signed at all")
            with mock.patch("tools.check_unsigned_apple_bundle.subprocess.run", return_value=unsigned):
                check_unsigned(app)

            signed = subprocess.CompletedProcess([], 0)
            with mock.patch("tools.check_unsigned_apple_bundle.subprocess.run", return_value=signed):
                with self.assertRaisesRegex(ValueError, "unexpected code signature"):
                    check_unsigned(app)

            unknown = subprocess.CompletedProcess([], 1, stdout="codesign could not inspect code")
            with mock.patch("tools.check_unsigned_apple_bundle.subprocess.run", return_value=unknown):
                with self.assertRaisesRegex(ValueError, "could not establish signature state"):
                    check_unsigned(app)


if __name__ == "__main__":
    unittest.main()
