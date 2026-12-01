import hashlib
import json
import os
from pathlib import Path
import subprocess
import tempfile
import unittest
from unittest import mock

from tools.check_unsigned_apple_bundle import check_unsigned, code_objects
from tools.release_artifacts import (
    build_manifest,
    main,
    read_package_version,
    read_validation_jobs,
    validate_release_tag,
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
        for results in (
            '{}', '{"tests":{"result":"failure"}}',
            '{"release-tag":{"result":"skipped"}}', "not-json",
        ):
            with self.subTest(results=results):
                with self.assertRaises(ValueError):
                    read_validation_jobs(results)

    def test_manifest_command_records_branch_and_tag_evidence_without_acceptance_claim(self):
        revision = "a" * 40
        payload = b"bounded package bytes"
        sha256 = hashlib.sha256(payload).hexdigest()
        repository = "example/kotoha"
        for source_ref, platform, architecture, extension, notarization, tag_pushed in (
            ("refs/heads/feature/f38", "android", "arm64-v8a,x86_64", "apk", "not_applicable", False),
            ("refs/tags/v0.1.0", "macos", "arm64", "zip", "not_notarized", True),
        ):
            with self.subTest(source_ref=source_ref), tempfile.TemporaryDirectory() as temporary:
                output = Path(temporary)
                package = output / f"kotoha-{platform}-{revision}-unsigned.{extension}"
                package.write_bytes(payload)
                validation_jobs = {"design-contracts": "success", "android": "success"}
                if tag_pushed:
                    validation_jobs["release-tag"] = "success"
                env = {
                    "GITHUB_REF": source_ref,
                    "GITHUB_SHA": revision,
                    "GITHUB_SERVER_URL": "https://github.com",
                    "GITHUB_REPOSITORY": repository,
                    "GITHUB_RUN_ID": "12345",
                    "VALIDATION_RESULTS": json.dumps({
                        job: {"result": result} for job, result in validation_jobs.items()
                    }),
                }
                argv = [
                    "release_artifacts.py", "manifest", "--artifact", str(package),
                    "--platform", platform, "--architecture", architecture,
                    "--output-dir", str(output), "--retention-days", "90",
                ]
                with mock.patch.dict(os.environ, env), mock.patch("sys.argv", argv):
                    self.assertEqual(main(), 0)

                self.assertEqual(
                    {file.name for file in output.iterdir()},
                    {package.name, "ci-artifact-manifest.json", "SHA256SUMS", "UNSIGNED-DISCLOSURE.txt"},
                )
                manifest = json.loads((output / "ci-artifact-manifest.json").read_text(encoding="utf-8"))
                self.assertEqual(manifest["schema_version"], 2)
                self.assertEqual(manifest["artifact_kind"], "unsigned_ci_evidence_only")
                self.assertNotIn("tag", manifest)
                self.assertEqual(manifest["source_ref"], source_ref)
                self.assertEqual(manifest["source_revision"], revision)
                self.assertEqual(manifest["platform"], platform)
                self.assertEqual(manifest["architecture"], architecture)
                self.assertTrue(manifest["builder_architecture"])
                self.assertEqual(manifest["artifact"], {
                    "filename": package.name, "sha256": sha256, "size_bytes": len(payload),
                })
                self.assertEqual(manifest["ci"], {
                    "validation_jobs": validation_jobs,
                    "run_id": 12345,
                    "run_url": f"https://github.com/{repository}/actions/runs/12345",
                    "artifact_retention_days": 90,
                })
                self.assertEqual(manifest["signing_status"], "unsigned")
                self.assertEqual(manifest["notarization_status"], notarization)
                self.assertEqual(manifest["installability_status"], "not_verified")
                self.assertEqual(manifest["platform_support_status"], "not_established")
                self.assertEqual(manifest["product_acceptance_status"], "not_established")
                self.assertIn("not a consumer release", manifest["user_disclosure"])
                disclosure = (output / "UNSIGNED-DISCLOSURE.txt").read_text(encoding="utf-8")
                self.assertIn("not a consumer release or an acceptance result", disclosure)
                self.assertIn(f"Source ref: {source_ref}\n", disclosure)
                self.assertEqual((output / "SHA256SUMS").read_text(), f"{sha256}  {package.name}\n")

    def test_manifest_refuses_invalid_provenance(self):
        with tempfile.TemporaryDirectory() as temporary:
            package = Path(temporary) / "package.zip"
            package.write_bytes(b"package")
            common = dict(
                artifact=package,
                platform="ios",
                architecture="arm64",
                source_ref="refs/heads/feature/f38",
                source_revision="a" * 40,
                run_id="1",
                run_url="https://github.com/example/kotoha/actions/runs/1",
                retention_days=90,
                builder_architecture="arm64",
                validation_jobs={"flutter-tests": "success"},
            )
            for source_ref in (
                "dev", "refs/pull/1/merge", "refs/tags/0.1.0", "refs/heads/",
                "refs/heads/feature/../f38", "refs/heads/contains space", "refs/tags/v0.1.0.lock",
            ):
                with self.subTest(source_ref=source_ref):
                    with self.assertRaisesRegex(ValueError, "source ref"):
                        build_manifest(**dict(common, source_ref=source_ref))
            for overrides in (
                {"platform": "linux"},
                {"source_revision": "abc123"},
                {"validation_jobs": {"flutter-tests": "failure"}},
                {"validation_jobs": {}},
                {"source_ref": "refs/tags/v0.1.0"},  # release-tag is missing
                {"source_ref": "refs/tags/v0.1.0", "validation_jobs": {
                    "flutter-tests": "success", "release-tag": "failure",
                }},
            ):
                with self.subTest(overrides=overrides):
                    with self.assertRaises(ValueError):
                        build_manifest(**(common | overrides))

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
