import gzip
import hashlib
from io import BytesIO
import json
import os
from pathlib import Path
import stat
import subprocess
import tempfile
import unittest
from unittest import mock
from zipfile import ZIP_DEFLATED, ZipFile, ZipInfo

from tools.check_unsigned_apple_bundle import check_unsigned, code_objects
from tools.release_artifacts import (
    archive_inventory,
    bind_windows,
    build_manifest,
    main,
    notice_fingerprint,
    read_package_version,
    required_notice_packages,
    read_validation_jobs,
    validate_release_tag,
)


ROOT = Path(__file__).resolve().parents[1]


def notice_entries(prefix, key=str):
    return sorted([
        (prefix + path.relative_to(ROOT).as_posix(), path.read_bytes())
        for path in (ROOT / "assets/licenses").rglob("*") if path.is_file()
    ], key=lambda item: key(item[0]))


RUNNER = ("Release/kotoha.exe", b"runner")
AOT = ("Release/data/app.so", b"dart")
NOTICES = notice_entries("Release/data/flutter_assets/", str.casefold)
IOS_ASSETS = "Runner.app/Frameworks/App.framework/flutter_assets/"
APPLE_RUNNERS = {
    "ios": ("Runner.app/Runner", bytes.fromhex("cffaedfe") + b"thin"),
    "macos": ("Kotoha.app/Contents/MacOS/Kotoha", bytes.fromhex("cafebabe") + b"fat"),
}
MAC_FRAMEWORK = "Kotoha.app/Contents/Frameworks/App.framework/"
MAC_ASSETS = MAC_FRAMEWORK + "Versions/A/Resources/flutter_assets/"


def symlink(path, target):
    entry = ZipInfo(path)
    entry.create_system = 3
    entry.external_attr = (stat.S_IFLNK | 0o777) << 16
    return entry, target


def inventory(entries):
    return [{"path": path, "size_bytes": len(data), "sha256": hashlib.sha256(data).hexdigest()}
            for path, data in entries]


SEPARATOR = b"\n" + b"-" * 80 + b"\n"
GENERATED_TEXT = (b"flutter\n\nSDK" + SEPARATOR + b"libsodium\n\nISC" + SEPARATOR
                  + "\n".join(sorted(required_notice_packages())).encode() + b"\n\nShared \n license")
GENERATED = gzip.compress(GENERATED_TEXT)


def package_zip(entries, notices=NOTICES, generated=GENERATED):
    stream = BytesIO()
    with ZipFile(stream, "w", ZIP_DEFLATED) as archive:
        if generated is not None:
            prefix = notices[0][0].split("assets/licenses/")[0]
            archive.writestr(prefix + "NOTICES.Z", generated)
        for name, content in [*entries, *reversed(notices)]:
            archive.writestr(name, content)
    return stream.getvalue()


SHARED_JOBS = {"design-contracts", "flutter-tests", "linux-portal-runtime-probe"}
ANDROID_NOTICES = notice_entries("assets/flutter_assets/")
DEX = [("classes.dex", b"primary"), ("classes10.dex", b"ten"), ("classes2.dex", b"two")]
LIBRARIES = [("lib/arm64-v8a/libapp.so", b"app"),
             ("lib/arm64-v8a/libc++_shared.so", b"runtime"),
             ("lib/x86_64/libapp.so", b"other")]
ANDROID_JOBS = SHARED_JOBS | {"android"}
WINDOWS_JOBS = SHARED_JOBS | {"windows"}
IOS_JOBS = SHARED_JOBS | {"ios", "ios-xcui-runtime"}
MACOS_JOBS = SHARED_JOBS | {"macos", "macos-export-permissions"}
PLATFORM_JOBS = {
    "android": ANDROID_JOBS,
    "ios": IOS_JOBS,
    "macos": MACOS_JOBS,
    "windows": WINDOWS_JOBS,
}
EXPECTED_RUNNERS = {
    "android": "ubuntu-latest",
    "ios": "macos-latest",
    "macos": "macos-latest",
    "windows": "windows-latest",
}
TAG_JOBS = WINDOWS_JOBS | IOS_JOBS | {
    "android", "macos", "macos-export-permissions", "release-tag",
}
BRANCH_REF = "refs/heads/feature/f38"
TAG_REF = "refs/tags/v0.1.0"
WORKFLOW = (
    Path(__file__).resolve().parents[1] / ".github" / "workflows" / "ci.yml"
)


def all_green_branch_needs():
    return successful_needs(TAG_JOBS - {"release-tag"}) | {
        "release-tag": {"result": "skipped"},
    }


def successful_needs(jobs):
    return {job: {"result": "success", "outputs": {}} for job in jobs}


def mixed_branch_needs():
    return successful_needs(TAG_JOBS) | {
        "android": {"result": "failure"},
        "ios-xcui-runtime": {"result": "failure"},
        "macos-export-permissions": {"result": "failure"},
        "release-tag": {"result": "skipped"},
    }


class ReleaseArtifactTests(unittest.TestCase):
    def setUp(self):
        # Synthetic ZIPs share one reflowed package body; bind each label to its lock entry.
        def digest(text):
            return hashlib.sha256(text.encode()).hexdigest()

        body = digest("Shared license")
        self.hosted = {
            name: {"fingerprint": notice_fingerprint(name, fields, body)}
            for name, fields in required_notice_packages().items()
        }
        reviews = {"flutter": [digest("SDK")], "libsodium": digest("ISC"),
                   "hosted": self.hosted}
        patch = mock.patch("tools.release_artifacts.notice_reviews", return_value=reviews)
        patch.start()
        self.addCleanup(patch.stop)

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

    def test_reads_package_version(self):
        with tempfile.TemporaryDirectory() as temporary:
            version_file = Path(temporary) / "pubspec.yaml"
            version_file.write_text("name: kotoha\nversion: '1.2.3-beta.1+7'\n", encoding="utf-8")
            self.assertEqual(read_package_version(version_file), "1.2.3-beta.1+7")

    def test_rejects_malformed_validation_payloads(self):
        for raw in (
            'not-json', '[]', '{"windows": {}, "windows": {"result": "success"}}',
            '{"windows": {"result": "failure", "result": "success"}}',
        ):
            with self.subTest(raw=raw), self.assertRaises(ValueError):
                read_validation_jobs(raw)

    def planned_rows(self, source_ref, event_name, needs):
        with tempfile.TemporaryDirectory() as temporary:
            output = Path(temporary) / "output"
            env = {
                "GITHUB_REF": source_ref,
                "GITHUB_EVENT_NAME": event_name,
                "GITHUB_OUTPUT": str(output),
                "VALIDATION_RESULTS": json.dumps(needs),
            }
            with mock.patch.dict(os.environ, env), mock.patch("sys.stdout"), mock.patch(
                "sys.argv", ["release_artifacts.py", "plan"]
            ):
                self.assertEqual(main(), 0)
            if not output.exists():
                return []
            key, matrix = output.read_text(encoding="utf-8").split("=", 1)
            self.assertEqual(key, "matrix")
            rows = json.loads(matrix)["include"]
            self.assertTrue(rows, "no eligible targets must not emit a matrix")
            return rows

    def planned_targets(self, source_ref, event_name, needs):
        rows = self.planned_rows(source_ref, event_name, needs)
        if not rows:
            return {}
        for row in rows:
            self.assertEqual(set(row), {"platform", "runner", "validation_results"})
            self.assertIn(row["platform"], EXPECTED_RUNNERS)
            self.assertEqual(row["runner"], EXPECTED_RUNNERS[row["platform"]])
        self.assertEqual(len({row["platform"] for row in rows}), len(rows))
        return {row["platform"]: json.loads(row["validation_results"]) for row in rows}

    def test_branch_plan_includes_all_platforms_when_all_green(self):
        needs = all_green_branch_needs()
        self.assertEqual(self.planned_targets(BRANCH_REF, "workflow_dispatch", needs), {
            platform: {job: {"result": "success"} for job in jobs}
            for platform, jobs in PLATFORM_JOBS.items()
        })
        self.assertEqual(
            {row["platform"]: row["runner"] for row in self.planned_rows(
                BRANCH_REF, "workflow_dispatch", needs,
            )},
            EXPECTED_RUNNERS,
        )

    def test_branch_plan_emits_only_eligible_platforms(self):
        needs = mixed_branch_needs()
        self.assertEqual(self.planned_targets(BRANCH_REF, "workflow_dispatch", needs), {
            "windows": {job: {"result": "success"} for job in WINDOWS_JOBS},
        })
        for failed_job in ("windows", "linux-portal-runtime-probe"):
            with self.subTest(failed_job=failed_job):
                self.assertEqual(self.planned_targets(
                    BRANCH_REF, "workflow_dispatch", needs | {failed_job: {"result": "failure"}},
                ), {})

    def test_branch_and_tag_plans_fail_closed_on_missing_or_unknown_status(self):
        branch_base = all_green_branch_needs()
        with self.subTest(case="missing shared job"):
            missing_shared = {job: result for job, result in branch_base.items()
                              if job != "flutter-tests"}
            self.assertEqual(self.planned_targets(
                BRANCH_REF, "workflow_dispatch", missing_shared,
            ), {})
        with self.subTest(case="unknown job"):
            self.assertEqual(self.planned_targets(
                BRANCH_REF, "workflow_dispatch",
                branch_base | {"mystery-job": {"result": "success"}},
            ), {})
        for bad_result in (
            {"result": "failure"},
            {"result": "skipped"},
            {"result": "cancelled"},
            {"result": "unknown"},
            {},
            {"result": None},
            "success",
        ):
            with self.subTest(case="bad windows status", bad_result=bad_result):
                needs = branch_base | {"windows": bad_result}
                targets = self.planned_targets(BRANCH_REF, "workflow_dispatch", needs)
                self.assertNotIn("windows", targets)
                self.assertIn("android", targets)
        with self.subTest(case="missing platform job"):
            missing_runtime = {job: result for job, result in branch_base.items()
                               if job != "ios-xcui-runtime"}
            targets = self.planned_targets(BRANCH_REF, "workflow_dispatch", missing_runtime)
            self.assertNotIn("ios", targets)
            self.assertIn("windows", targets)
        tag_base = successful_needs(TAG_JOBS)
        with self.subTest(case="tag missing job"):
            self.assertEqual(self.planned_targets(
                TAG_REF, "push",
                {job: result for job, result in tag_base.items() if job != "android"},
            ), {})
        with self.subTest(case="tag unknown job"):
            self.assertEqual(self.planned_targets(
                TAG_REF, "push", tag_base | {"mystery-job": {"result": "success"}},
            ), {})
        with self.subTest(case="tag unknown status"):
            self.assertEqual(self.planned_targets(
                TAG_REF, "push", tag_base | {"android": {"result": "unknown"}},
            ), {})

    def test_tag_plan_requires_all_checks_for_every_platform(self):
        needs = successful_needs(TAG_JOBS)
        full_results = {job: {"result": "success"} for job in TAG_JOBS}
        self.assertEqual(self.planned_targets(TAG_REF, "push", needs), {
            platform: full_results for platform in ("android", "ios", "macos", "windows")
        })
        for failed_job in ("android", "release-tag"):
            with self.subTest(failed_job=failed_job):
                self.assertEqual(self.planned_targets(
                    TAG_REF, "push", needs | {failed_job: {"result": "failure"}},
                ), {})

    def test_manifest_command_records_branch_and_tag_evidence_without_acceptance_claim(self):
        revision = "a" * 40
        code = [("Release/addon.DLL", b"plugin"), ("Release/Data/APP.SO", AOT[1]), RUNNER,
                ("Release/Tools/extra.ExE", b"tool" * 300000)]
        repository = "example/kotoha"
        for (
            source_ref, event_name, platform, architecture, notarization, needs,
            expected_jobs, run_attempt,
        ) in (
            (BRANCH_REF, "workflow_dispatch", "android", "arm64-v8a,x86_64", "not_applicable",
             successful_needs(ANDROID_JOBS), ANDROID_JOBS, "1"),
            (BRANCH_REF, "workflow_dispatch", "windows", "x86_64", "not_applicable",
             mixed_branch_needs(), WINDOWS_JOBS, "2"),
            (TAG_REF, "push", "macos", "arm64", "not_notarized",
             successful_needs(TAG_JOBS), TAG_JOBS, "1"),
        ):
            with self.subTest(source_ref=source_ref), tempfile.TemporaryDirectory() as temporary:
                output = Path(temporary)
                package = output / (
                    f"kotoha-{platform}-{revision}-attempt-{run_attempt}-unsigned.zip"
                )
                if platform == "android":
                    package = package.with_suffix(".apk")
                    notices = ANDROID_NOTICES
                    payload = package_zip([
                        ("lib/", b""), ("lib/arm64-v8a/", b""), *reversed(LIBRARIES),
                        *reversed(DEX), ("assets/classes.dex", b"asset"), ("other.dex", b"other"),
                        ("lib/other/wrap.sh", b"script"), ("assets/example.so", b"asset"),
                    ], notices)
                elif platform == "macos":
                    notices = notice_entries(MAC_ASSETS)
                    framework = (MAC_FRAMEWORK + "Versions/A/App", bytes.fromhex("bfbafeca") + b"app")
                    payload = package_zip([
                        symlink(MAC_FRAMEWORK + "Versions/Current", "A"),
                        symlink(MAC_FRAMEWORK + "Resources", "Versions/Current/Resources"),
                        symlink(MAC_FRAMEWORK + "App", "Versions/Current/App"),
                        APPLE_RUNNERS[platform], framework,
                        ("__MACOSX/._Kotoha.app", framework[1]),
                        (MAC_FRAMEWORK + "not-code.dylib", b"asset"),
                    ], notices)
                else:
                    notices = NOTICES
                    payload = package_zip([
                        code[3], (r"Release\kotoha.exe", RUNNER[1]), code[0],
                        (r"Release\Data\APP.SO", AOT[1]), ("Release/other.so", b"asset"),
                        ("Release/data/", b""), ("Release/data/app.dll.txt", b"asset"),
                    ])
                sha256 = hashlib.sha256(payload).hexdigest()
                package.write_bytes(payload)
                env = {
                    "GITHUB_REF": source_ref,
                    "WINDOWS_ZIP_SHA256": sha256,
                    "GITHUB_EVENT_NAME": event_name,
                    "GITHUB_SHA": revision,
                    "GITHUB_SERVER_URL": "https://github.com",
                    "GITHUB_REPOSITORY": repository,
                    "GITHUB_RUN_ID": "12345",
                    "GITHUB_RUN_ATTEMPT": run_attempt,
                    "VALIDATION_RESULTS": json.dumps(needs),
                }
                argv = [
                    "release_artifacts.py", "manifest", "--artifact", str(package),
                    "--platform", platform,
                    "--output-dir", str(output), "--retention-days", "90",
                ]
                if platform != "android":
                    argv.extend(["--architecture", architecture])
                with mock.patch.dict(os.environ, env), mock.patch("sys.argv", argv):
                    self.assertEqual(main(), 0)

                self.assertEqual(
                    {file.name for file in output.iterdir()},
                    {package.name, "ci-artifact-manifest.json", "SHA256SUMS", "UNSIGNED-DISCLOSURE.txt"},
                )
                manifest = json.loads((output / "ci-artifact-manifest.json").read_text(encoding="utf-8"))
                self.assertEqual(manifest["schema_version"], 8)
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
                self.assertEqual(manifest["notice_files"], inventory(notices))
                if platform == "android":
                    self.assertEqual(manifest["android_dex_files"], inventory(DEX))
                    self.assertEqual(manifest["android_code_files"], inventory(LIBRARIES))
                else:
                    self.assertNotIn("android_dex_files", manifest)
                    self.assertNotIn("android_code_files", manifest)
                if platform == "macos":
                    self.assertEqual(manifest["macos_code_files"],
                                     inventory([framework, APPLE_RUNNERS[platform]]))
                self.assertNotIn("windows_notice_files", manifest)
                if platform == "windows":
                    self.assertEqual(manifest["windows_code_files"], inventory(code))
                else:
                    self.assertNotIn("windows_code_files", manifest)
                self.assertEqual(manifest["ci"], {
                    "validation_jobs": dict.fromkeys(expected_jobs, "success"),
                    "run_id": 12345,
                    "run_attempt": int(run_attempt),
                    "run_url": f"https://github.com/{repository}/actions/runs/12345",
                    "artifact_retention_days": 90,
                })
                self.assertEqual(
                    manifest["signing_status"],
                    "unsigned_or_adhoc" if platform in {"ios", "macos"} else "unsigned",
                )
                self.assertEqual(manifest["notarization_status"], notarization)
                self.assertEqual(manifest["installability_status"], "not_verified")
                self.assertEqual(manifest["platform_support_status"], "not_established")
                self.assertEqual(manifest["product_acceptance_status"], "not_established")
                self.assertIn("not a consumer release", manifest["user_disclosure"])
                disclosure = (output / "UNSIGNED-DISCLOSURE.txt").read_text(encoding="utf-8")
                self.assertIn("not a consumer release or an acceptance result", disclosure)
                self.assertIn(
                    f"Signature status: {manifest['signing_status']}; publisher identity: none.",
                    disclosure,
                )
                self.assertIn(f"Source ref: {source_ref}\n", disclosure)
                self.assertEqual((output / "SHA256SUMS").read_text(), f"{sha256}  {package.name}\n")

    @mock.patch("tools.release_artifacts.staged_sodium", return_value={
        "size_bytes": 3, "sha256": hashlib.sha256(b"dll").hexdigest(),
    })
    def test_windows_binding_checks_both_exes_and_observed_app_providers(self, _stage):
        payload = package_zip([RUNNER, AOT,
                               (r"Release\Bin\Plugin.DLL", b"plugin"),
                               ("Release/libsodium.dll", b"dll"),
                               ("Release/later.dll", b"unobserved")])
        runner = {"size": 6, "sha256": hashlib.sha256(b"runner").hexdigest()}
        imports = {"exe": "kotoha.exe", **runner}
        exe = {"basename": "kotoha.exe", "classified_path": "app/kotoha.exe", **runner}
        plugin = {"classified_path": "app/bin/plugin.dll", "size": 6,
                  "sha256": hashlib.sha256(b"plugin").hexdigest()}
        runtime = {"exe": exe, "counts": {"providers": 2}, "providers": [
            plugin, {"classified_path": "windows/system32/system.dll"},
        ]}
        self.assertEqual(bind_windows(BytesIO(payload), imports, runtime),
                         hashlib.sha256(payload).hexdigest())
        for record in (imports, exe, plugin):
            for mismatch in ({"sha256": "0" * 64}, {"size": 7}):
                with mock.patch.dict(record, mismatch), self.assertRaisesRegex(ValueError, "probe"):
                    bind_windows(BytesIO(payload), imports, runtime)
        plugin["classified_path"] = "app/plugin.dll"
        with self.assertRaisesRegex(ValueError, "probe"):
            bind_windows(BytesIO(payload), imports, runtime)

    @mock.patch("tools.release_artifacts.SODIUM_ARCHIVE_SHA256", hashlib.sha256(b"tar").hexdigest())
    def test_windows_sodium_handoff_without_loader_observation(self):
        with tempfile.TemporaryDirectory() as tmp:
            project = Path(tmp)
            config = project / ".dart_tool/package_config.json"
            config.parent.mkdir()
            package = project / "private cache"
            archive = package / "3rdparty/libsodium-1.0.21-stable.tar.gz"
            archive.parent.mkdir(parents=True)
            dll = project / "build/native_assets/windows/libsodium.dll"
            dll.parent.mkdir(parents=True)
            runner = {"size": 3, "sha256": hashlib.sha256(b"exe").hexdigest()}
            exe = {**runner, "basename": "kotoha.exe", "classified_path": "app/kotoha.exe"}
            runtime = {"exe": exe, "counts": {"providers": 0}, "providers": []}

            def bind(name="Release/libsodium.dll", data=b"dll"):
                payload = package_zip([AOT, ("Release/kotoha.exe", b"exe"), (name, data)])
                return bind_windows(BytesIO(payload), {**runner, "exe": "kotoha.exe"},
                                    runtime, project=project)

            entry = {"name": "sodium", "rootUri": package.as_uri()}
            archive.write_bytes(b"tar")
            for packages in ([], [entry, entry]):
                config.write_text(json.dumps({"packages": packages}))
                with self.assertRaisesRegex(ValueError, "^cannot resolve or read sodium source archive$"):
                    bind()
            config.write_text(json.dumps({"packages": [entry]}))
            archive.write_bytes(b"bad")
            with self.assertRaisesRegex(ValueError, "reviewed input"):
                bind()
            archive.write_bytes(b"tar")
            with self.assertRaisesRegex(ValueError, "^cannot read staged libsodium.dll$"):
                bind()
            dll.write_bytes(b"dll")
            bind()
            with self.assertRaisesRegex(ValueError, "staged libsodium"):
                bind(name="Release/bin/libsodium.dll")
            with self.assertRaisesRegex(ValueError, "staged libsodium"):
                bind(data=b"bad")

    def test_non_windows_manifest_requires_exact_notices_once(self):
        for platform, prefix in (
            ("android", "assets/flutter_assets/"),
            ("ios", IOS_ASSETS),
            ("macos", MAC_ASSETS),
        ):
            with self.subTest(platform=platform), tempfile.TemporaryDirectory() as temporary:
                package = Path(temporary) / ("app.apk" if platform == "android" else "app.zip")
                common = dict(
                    artifact=package, platform=platform, architecture="arm64",
                    source_ref=BRANCH_REF, event_name="workflow_dispatch",
                    source_revision="a" * 40, run_id="1", run_attempt="1",
                    run_url="https://github.com/example/kotoha/actions/runs/1",
                    retention_days=90, builder_architecture="arm64",
                    validation_jobs=successful_needs(PLATFORM_JOBS[platform]),
                )
                notices = notice_entries(prefix)
                entries = [("res/nul.txt", b"asset")]
                if platform == "android":
                    entries.extend([*LIBRARIES, DEX[0]])
                    common.pop("architecture")
                else:
                    entries.append(APPLE_RUNNERS[platform])
                package.write_bytes(package_zip(entries, notices))
                if platform == "android":
                    with self.assertRaisesRegex(ValueError, "architecture"):
                        build_manifest(**common, architecture="arm64")
                self.assertEqual(build_manifest(**common)["notice_files"], inventory(notices))
                (path, data), *others = notices
                for reason, replacements in (
                    ("missing", []),
                    ("not a regular", [symlink(path, "other")]),
                    ("missing", [("other/" + path, data)]),
                    ("changed", [(path, bytes(len(data)))]),
                    ("unexpected", [(path, data), (path + ".extra", data)]),
                ):
                    package.write_bytes(package_zip(entries + replacements, others))
                    with self.assertRaisesRegex(ValueError, reason):
                        build_manifest(**common)
                with self.assertWarnsRegex(UserWarning, "Duplicate name"):
                    package.write_bytes(package_zip(entries + [(path, data)], notices))
                with self.assertRaisesRegex(ValueError, "duplicate"):
                    build_manifest(**common)

    def test_apple_inventory_requires_unambiguous_main_and_code_paths(self):
        notices = notice_entries(IOS_ASSETS)
        runner = APPLE_RUNNERS["ios"]
        path, thin = runner
        helper = ("Runner.app/Frameworks/Example.framework/Example", bytes.fromhex("feedface"))

        def scan(*entries):
            return archive_inventory(BytesIO(package_zip(entries, notices)), "ios")["ios_code_files"]

        self.assertEqual(scan(("Runner.app/", b""), runner, helper, symlink("Runner.app/link", thin)),
                         inventory([helper, runner]))
        for entries in (
            (helper,), (helper, (path, b"text")), (helper, symlink(path, thin)),
            (runner, ("Runner.app/α\u0345\u0301", thin), ("Runner.app/α\u0301\u0345", b"shadow")),
            (runner, (path.lower(), b"shadow")), (runner, (path + "/", b"")),
            (runner, helper, symlink("Runner.app/Frameworks/Example.framework", "elsewhere")),
            (runner, ("Runner.app/./Runner", thin)),
        ):
            with self.subTest(entries=entries), self.assertRaises(ValueError):
                scan(*entries)
        with self.assertWarnsRegex(UserWarning, "Duplicate name"), self.assertRaisesRegex(ValueError, "duplicate"):
            scan((path, b"text"), runner)

    def test_android_code_evidence_requires_unambiguous_regular_files(self):
        def inspect(*entries):
            return archive_inventory(BytesIO(package_zip(entries, ANDROID_NOTICES)), "android")

        with self.assertRaisesRegex(ValueError, "no native libraries"):
            inspect(DEX[0], ("lib/x86/", b""), ("lib/x86/wrap.sh", b"script"), ("assets/x.so", b"x"))
        with self.assertRaisesRegex(ValueError, "classes.dex"):
            inspect(*LIBRARIES, DEX[2], ("assets/classes.dex", b"asset"))
        for duplicate in (LIBRARIES[0], DEX[0], DEX[1]):
            with self.subTest(duplicate=duplicate), self.assertRaisesRegex(ValueError, "duplicate"):
                with self.assertWarnsRegex(UserWarning, "Duplicate name"):
                    inspect(*LIBRARIES, *DEX, duplicate)
        for entry in (symlink("classes2.dex", "other"), ("classes3.dex", b""),
                      ("classes2.dex/", b""), ("./classes.dex", b"x"), ("Classes.dex", b"x"),
                      ("classes0.dex", b"x"), ("classes1.dex", b"x"), ("classes02.dex", b"x"),
                      symlink("lib/x86_64", "other"), ("lib", b"file"),
                      symlink("lib/x86/link.so", "other"), ("lib/x86/empty.so", b""),
                      ("lib/x86/dir.so/", b""), ("lib/x86/sub/x.so", b"x"),
                      ("lib//x.so", b"x"), ("lib/../x.so", b"x"), ("lib/x,y/x.so", b"x"),
                      (r"lib\x86\x.so", b"x"), ("./lib/x86/x.so", b"x")):
            with self.subTest(entry=entry), self.assertRaises(ValueError):
                inspect(*LIBRARIES, DEX[0], entry)

    def test_generated_flutter_notices(self):
        path = "Release/data/flutter_assets/NOTICES.Z"

        def verify(*entries, generated=None):
            payload = package_zip([RUNNER, AOT, *entries], generated=generated)
            archive_inventory(BytesIO(payload), "windows")

        with self.assertWarns(UserWarning), self.assertRaisesRegex(ValueError, "duplicate"):
            verify((path, GENERATED), generated=GENERATED)
        with self.assertRaisesRegex(ValueError, "not a regular"):
            verify(symlink(path, GENERATED))
        with self.assertRaisesRegex(ValueError, "missing"):
            verify(("other/" + path, GENERATED))
        verify(generated=GENERATED)
        with mock.patch.dict(self.hosted), self.assertRaisesRegex(ValueError, "invalid Flutter notice reviews"):
            del self.hosted["analyzer"]
            verify(generated=GENERATED)
        for body in (b"SDK", b"ISC", b"Shared"):
            with self.subTest(body=body), self.assertRaisesRegex(ValueError, "changed Flutter"):
                verify(generated=gzip.compress(GENERATED_TEXT.replace(body, b"substitute")))
        with self.assertRaisesRegex(ValueError, "duplicate Flutter"):
            verify(generated=gzip.compress(GENERATED_TEXT + SEPARATOR + b"args\n\nShared license"))
        policy = json.loads((ROOT / "tools/flutter_notices.json").read_text())
        for label, data in (
            ("not gzip", b"bad"), ("truncated", GENERATED[:-1]),
            ("trailing", GENERATED + b"extra"),
            ("encoding", gzip.compress(GENERATED_TEXT + b"\xff")),
            ("empty body", gzip.compress(GENERATED_TEXT.replace(b"SDK", b" "))),
            ("blank normalized body", gzip.compress(GENERATED_TEXT + SEPARATOR + b"extra\n\n\xef\xbb\xbf")),
            ("missing SDK", gzip.compress(GENERATED_TEXT.split(SEPARATOR, 1)[1])),
            ("missing hosted", gzip.compress(GENERATED_TEXT.replace(b"intl\n", b""))),
            ("compressed", gzip.compress(GENERATED_TEXT + b"x" * policy["max_gzip_bytes"],
                                         compresslevel=0)),
            ("expanded", gzip.compress(GENERATED_TEXT + b"x" * policy["max_text_bytes"])),
        ):
            with self.subTest(label=label), self.assertRaises(ValueError):
                verify(generated=data)

    def test_windows_notices_require_exact_paths_and_bytes_once(self):
        (path, data), *others = NOTICES
        for replacements in ([], [(path, bytes(len(data)))], [(path.lower(), data)],
                             [(path, data), (path.upper(), data)],
                             [(path, data), (path.replace("/", "\\"), data)],
                             [(path, data), (path + "/", b"")]):
            with self.subTest(paths=[p for p, _ in replacements]), self.assertRaises(ValueError):
                archive_inventory(BytesIO(package_zip([RUNNER, AOT], others + replacements)), "windows")

    def test_windows_requires_one_nonempty_regular_aot_file(self):
        path, data = AOT
        for entries, error in [
            ([("Release/app.so", data)], "must contain"),
            ([(path, b"")], "nonempty"),
            ([symlink(path, data)], "not a regular"),
            ([AOT, (path + "/", b"")], "nonempty"),
            ([AOT, (r"release\DATA\app.SO", data)], "duplicate"),
        ]:
            with self.subTest(entries=entries), self.assertRaisesRegex(ValueError, error):
                archive_inventory(BytesIO(package_zip([RUNNER, *entries])), "windows")

    def test_windows_inventory_refuses_bad_archives_and_ambiguous_paths(self):
        valid = package_zip([RUNNER, AOT])
        for payload in (valid[:-12], package_zip([AOT, ("other/kotoha.exe", b"runner")])):
            with self.assertRaises(ValueError):
                archive_inventory(BytesIO(payload), "windows")
        for name in (r"release\KOTOHA.EXE", r"Release\..\a.dll", "C:/a.dll",
                     "/a.dll", "Release//a.dll", "Release/kotoha.exe.", "nul.dll"):
            with self.subTest(name=name), self.assertRaises(ValueError):
                archive_inventory(BytesIO(package_zip([RUNNER, AOT, (name, b"bad")])), "windows")

    def test_manifest_distinguishes_attempt_identity_and_artifact_name(self):
        revision = "b" * 40
        payload = package_zip([RUNNER, AOT])
        common = dict(
            platform="windows",
            architecture="x86_64",
            source_ref=BRANCH_REF,
            event_name="workflow_dispatch",
            source_revision=revision,
            run_id="12345",
            run_url="https://github.com/example/kotoha/actions/runs/12345",
            retention_days=90,
            validation_jobs=successful_needs(WINDOWS_JOBS),
            windows_zip_sha256=hashlib.sha256(payload).hexdigest(),
            builder_architecture="x86_64",
        )
        with tempfile.TemporaryDirectory() as temporary:
            output = Path(temporary)
            manifests = []
            for attempt in ("1", "2"):
                attempt_output = output / attempt
                attempt_output.mkdir()
                package = attempt_output / f"kotoha-windows-{revision}-unsigned.zip"
                package.write_bytes(payload)
                manifests.append(build_manifest(
                    artifact=package, run_attempt=attempt, **common,
                ))
            for digest in (None, "0" * 64):
                with self.assertRaisesRegex(ValueError, "ZIP digest"):
                    build_manifest(artifact=package, run_attempt="2",
                                   **(common | {"windows_zip_sha256": digest}))
            first, second = manifests
            self.assertEqual(first["artifact"], second["artifact"])
            self.assertNotEqual(first, second)
            self.assertEqual(first["ci"]["run_attempt"], 1)
            self.assertEqual(second["ci"]["run_attempt"], 2)

        workflow = WORKFLOW.read_text(encoding="utf-8")
        expected_name = (
            "ARTIFACT_NAME: kotoha-${{ matrix.platform }}-${{ github.sha }}-"
            "attempt-${{ github.run_attempt }}-unsigned"
        )
        self.assertIn(expected_name, workflow)
        diagnostics = workflow.split("- name: Retain macOS unsigned signature diagnostics", 1)[1].split("- name:", 1)[0]
        artifact = workflow.split("- name: Retain unsigned CI evidence artifact", 1)[1].split("- name:", 1)[0]
        self.assertIn("continue-on-error: true", diagnostics)
        self.assertNotIn("continue-on-error: true", artifact)
        android = workflow.split("- name: Package Android APK")[1].split("- name:")[0]
        self.assertIn('--artifact "$package" --platform android', android)
        self.assertIn('dex packages --defined-only "$package"', android)
        self.assertIn('android-dex-package-inventory.txt', android)
        self.assertIn('source_revision=%s', android)
        self.assertIn('"$GITHUB_SHA"', android)
        self.assertIn('apk_sha256=', android)
        self.assertNotIn("--architecture", android)
        self.assertNotIn("ZipFile", android)

    def test_manifest_refuses_invalid_provenance(self):
        with tempfile.TemporaryDirectory() as temporary:
            package = Path(temporary) / "package.zip"
            package.write_bytes(b"package")
            common = dict(
                artifact=package,
                platform="ios",
                architecture="arm64",
                source_ref=BRANCH_REF,
                event_name="workflow_dispatch",
                source_revision="a" * 40,
                run_id="1",
                run_attempt="1",
                run_url="https://github.com/example/kotoha/actions/runs/1",
                retention_days=90,
                builder_architecture="arm64",
                validation_jobs=successful_needs(IOS_JOBS),
            )
            for source_ref in (
                "dev", "refs/pull/1/merge", "refs/tags/0.1.0", "refs/heads/",
                "refs/heads/feature/../f38", "refs/heads/contains space", "refs/tags/v0.1.0.lock",
            ):
                with self.subTest(source_ref=source_ref):
                    with self.assertRaisesRegex(ValueError, "source ref"):
                        build_manifest(**dict(common, source_ref=source_ref))
            for attempt in ("", "0", "-1", "+1", "01", "1\n", "１", "1" * 21, None):
                with self.subTest(run_attempt=attempt):
                    with self.assertRaisesRegex(ValueError, "CI run attempt"):
                        build_manifest(**(common | {"run_attempt": attempt}))

            for overrides in (
                {"platform": "linux"},
                {"source_revision": "abc123"},
                {"event_name": "push"},
                {"source_ref": TAG_REF, "validation_jobs": successful_needs(TAG_JOBS)},
            ):
                with self.subTest(overrides=overrides):
                    with self.assertRaises(ValueError):
                        build_manifest(**(common | overrides))

            ios_needs = common["validation_jobs"]
            for needs in (
                successful_needs(IOS_JOBS - {"ios-xcui-runtime"}),
                ios_needs | {"ios-xcui-runtime": {"result": "failure"}},
                ios_needs | {"ios-xcui-runtime": "success"},
                ios_needs | {"ios-xcui-runtime": {"result": "unknown"}},
            ):
                with self.subTest(needs=needs):
                    with self.assertRaisesRegex(ValueError, "ios-xcui-runtime"):
                        build_manifest(**(common | {"validation_jobs": needs}))
            unknown_needs = ios_needs | successful_needs({"ios-extra"})
            with self.assertRaisesRegex(ValueError, "unknown job"):
                build_manifest(**(common | {"validation_jobs": unknown_needs}))

            tag = common | {"source_ref": TAG_REF, "event_name": "push"}
            for job in ("android", "release-tag"):
                for needs in (
                    successful_needs(TAG_JOBS - {job}),
                    successful_needs(TAG_JOBS) | {job: {"result": "failure"}},
                ):
                    with self.subTest(job=job, needs=needs):
                        with self.assertRaisesRegex(ValueError, job):
                            build_manifest(**(tag | {"validation_jobs": needs}))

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

    def test_apple_bundle_check_accepts_unsigned_and_rejects_other_states(self):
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
                with self.assertRaisesRegex(ValueError, "signature is not explicitly ad hoc"):
                    check_unsigned(app)

            unknown = subprocess.CompletedProcess([], 1, stdout="codesign could not inspect code")
            with mock.patch("tools.check_unsigned_apple_bundle.subprocess.run", return_value=unknown):
                with self.assertRaisesRegex(ValueError, "could not establish signature state"):
                    check_unsigned(app)


if __name__ == "__main__":
    unittest.main()
