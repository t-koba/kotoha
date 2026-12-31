"""Platform mapping and workflow contract tests for Android CI evidence."""
import re
import unittest

from tools.test_ci_summary import WORKFLOW, assert_summary_steps, run_platform_summary

STAGE_STEPS = {
    "checkout": "android-checkout",
    "flutter_setup": "android-flutter-setup",
    "java_setup": "android-java-setup",
    "gradle_dependency_cache_restore": "gradle-deps-cache",
    "gradle_wrapper_cache_restore": "gradle-wrapper-cache",
    "dependencies": "resolve-dependencies",
    "build": "android-build",
    "gradle_dependency_cache_save": "save-gradle-deps-cache",
    "gradle_dependency_cache_partial_save": "save-gradle-deps-cache-partial",
    "gradle_wrapper_cache_save": "save-gradle-wrapper-cache",
    "gradle_wrapper_cache_partial_save": "save-gradle-wrapper-cache-partial",
    "emulator_boot": "android-emulator",
    "existing_instrumentation": "android-existing-instrumentation",
    "draft_force_stop": "android-draft-force-stop",
    "draft_restore_instrumentation": "android-draft-restore-test",
    "protected_key_instrumentation": "android-protected-key-test",
    "draft_cipher_instrumentation": "android-draft-cipher-test",
    "draft_store_integration": "android-draft-store-integration",
    "emulator_stop_step": "android-emulator-stop",
}


class AndroidCiSummaryTests(unittest.TestCase):
    def test_wrapper_captures_only_android_stages(self):
        summary = run_platform_summary("android", {
            "KOTOHA_ANDROID_JOB_STATUS": "failure",
            "KOTOHA_ANDROID_STAGE_BUILD": "failure",
            "KOTOHA_ANDROID_STAGE_PROTECTED_KEY_INSTRUMENTATION": "success",
            "KOTOHA_WINDOWS_STAGE_CHECKOUT": "success",
        })
        self.assertEqual(summary["job_status_at_capture"], "failure")
        self.assertEqual(summary["stages"], dict.fromkeys(STAGE_STEPS, "unknown") | {
            "build": "failure", "protected_key_instrumentation": "success",
        })

    def test_workflow_maps_every_stage_to_one_step_outcome(self):
        workflow = WORKFLOW.read_text(encoding="utf-8")
        job = workflow.split("\n  android:\n", 1)[1].split("\n  ios:\n", 1)[0]
        recorded, writer, uploader = re.split(
            r"^      - name: (?:Write|Retain) sanitized Android CI stage summary\n",
            job, flags=re.M,
        )
        # Later instrumentation outcome uploads follow the stage summary;
        # only the stage summary upload itself is in scope here.
        uploader = uploader.split("\n      - name: ", 1)[0]
        recorded_ids = re.findall(r"^        id: ([\w-]+)$", recorded, re.M)
        # Privacy-safe instrumentation outcome summaries are recorded alongside
        # the stages but are not CI stages themselves.
        recorded_ids = [
            step for step in recorded_ids if step not in (
                "android-existing-instrumentation-summary",
                "android-draft-restore-instrumentation-summary",
                "android-draft-restore-instrumentation-failure-summary-upload",
                "android-protected-key-instrumentation-summary",
                "android-draft-cipher-instrumentation-summary",
                "android-existing-instrumentation-failure-summary-upload",
                "android-protected-key-instrumentation-failure-summary-upload",
                "android-draft-cipher-instrumentation-failure-summary-upload",
            )
        ]
        self.assertCountEqual(recorded_ids, STAGE_STEPS.values())
        assert_summary_steps(
            self, "android", STAGE_STEPS, writer, uploader,
            'python3 tools/android_ci_summary.py --output "$RUNNER_TEMP/android-ci-stage-summary.json"',
        )

    def test_build_failure_diagnostic_is_uploaded_as_structured_summary(self):
        workflow = WORKFLOW.read_text(encoding="utf-8")
        job = workflow.split("\n  android:\n", 1)[1].split("\n  ios:\n", 1)[0]
        steps = job.split("\n      - name: ")
        build = next(step for step in steps if step.startswith("Build Android debug APK\n"))
        upload = next(
            step
            for step in steps
            if step.startswith("Retain structured Android build failure summary\n")
        )
        job_config = job.split("\n    steps:\n", 1)[0]

        self.assertIn('summary_args=(--summary-output "$diagnostic_root/failure.json")', build)
        self.assertIn("python3 tools/android_gradle.py run", build)
        self.assertIn("--suite android-debug-build", build)
        self.assertIn('--max-log-bytes "$KOTOHA_ANDROID_GRADLE_LOG_MAX_BYTES"', build)
        self.assertIn("-- flutter build apk --debug --no-pub", build)
        self.assertEqual(build.count("python3 tools/android_gradle.py run"), 1)
        self.assertNotIn("retryable", build)
        self.assertNotIn("for attempt", build)
        self.assertNotIn("android_gradle_429", job)
        self.assertIn("KOTOHA_ANDROID_GRADLE_LOG_MAX_BYTES: '4194304'", job_config)
        self.assertNotIn("KOTOHA_ANDROID_INSTRUMENTATION_MAX_ATTEMPTS", job_config)
        self.assertNotIn("KOTOHA_ANDROID_INSTRUMENTATION_RETRY_BACKOFF_SECONDS", job_config)
        self.assertIn(
            "if: ${{ always() && steps.android-build.outcome == 'failure' "
            "&& steps.android-build.outputs.diagnostic-root != '' }}",
            upload,
        )
        self.assertIn(
            "path: ${{ steps.android-build.outputs.diagnostic-root }}/failure.json",
            upload,
        )
        self.assertIn("retention-days: 7", upload)
        self.assertIn("continue-on-error: true", upload)
        self.assertNotIn(".log", upload)
        self.assertNotIn("attempt-[123]", upload)

    def test_local_translation_runtime_is_in_ordinary_android_builds(self):
        workflow = WORKFLOW.with_name("android-evidence-runtime.yml").read_text(
            encoding="utf-8"
        )
        ci_workflow = WORKFLOW.read_text(encoding="utf-8")
        self.assertIn(
            'analyzer="$sdk/cmdline-tools/latest/bin/apkanalyzer"', ci_workflow
        )
        steps = ci_workflow.split("\n      - name: ")
        debug_check = next(
            step
            for step in steps
            if step.startswith(
                "Assert Android debug APK includes local translation runtime\n"
            )
        )
        release_check = next(
            step
            for step in steps
            if step.startswith(
                "Assert unsigned Android release APK includes local translation runtime\n"
            )
        )
        for check, apk in (
            (debug_check, "build/app/outputs/flutter-apk/app-debug.apk"),
            (release_check, "build/app/outputs/flutter-apk/app-release.apk"),
        ):
            with self.subTest(apk=apk):
                self.assertIn(
                    '--check-manual-baseline --apkanalyzer "$analyzer"', check
                )
                self.assertIn(apk, check)
        self.assertIn(
            "push:\n    branches: [mizu]\n    paths:\n"
            "      - .github/workflows/android-evidence-runtime.yml",
            workflow,
        )
        self.assertIn(
            "run-name: Android evidence runtime build (${{ github.event_name }})",
            workflow,
        )
        self.assertIn("  workflow_call:", workflow)
        self.assertIn("  workflow_dispatch:", workflow)
        self.assertIn("run_plamo_inference:", workflow)
        self.assertIn("default: false", workflow)
        self.assertIn("uses: ./.github/workflows/android-evidence-runtime.yml", ci_workflow)
        evidence_job = ci_workflow.split(
            "\n  android-evidence-runtime:\n", 1
        )[1].split("\n  ios:", 1)[0]
        self.assertNotIn("if:", evidence_job)
        self.assertNotIn("run_plamo_inference:", evidence_job)
        triggers = ci_workflow.split("\non:\n", 1)[1].split("\npermissions:\n", 1)[0]
        for event, marker in (
            ("push to dev", "      - dev"),
            ("push to mizu/dev", "      - mizu/dev"),
            ("release tag", "      - 'v*'"),
            ("pull request", "  pull_request:"),
            ("manual dispatch", "  workflow_dispatch:"),
        ):
            with self.subTest(event=event):
                self.assertIn(marker, triggers)
        self.assertIn("flutter build apk --debug --no-pub", workflow)
        self.assertIn("kotohaRuntimeInstrumentation=true", workflow)
        self.assertIn("--suite android-evidence-runtime-build", workflow)
        self.assertIn("--require build/app/outputs/flutter-apk/app-debug.apk", workflow)
        self.assertIn("--suite android-evidence-runtime", workflow)
        self.assertIn("--suite android-evidence-runtime-plamo", workflow)
        self.assertIn(
            "-Pandroid.testInstrumentationRunnerArguments.class="
            "org.kotoha.app.EvidenceRuntimeTest",
            workflow,
        )
        self.assertIn("plamo_acquire.py", workflow)
        app_gradle = (WORKFLOW.parents[2] / "android/app/build.gradle.kts").read_text(
            encoding="utf-8"
        )
        self.assertIn(
            'if (includeRuntimeInstrumentation) {\n'
            '        sourceSets.getByName("androidTest").java.srcDir("src/evidenceRuntimeAndroidTest/java")\n'
            '    }',
            app_gradle,
        )
        self.assertIn("Require synthetic evidence runtime tests to pass exactly once", workflow)
        self.assertIn("Require the PLaMo consumer test to pass exactly once", workflow)

    def test_instrumentation_preserves_commands_with_one_bounded_capture(self):
        workflow = WORKFLOW.read_text(encoding="utf-8")
        job = workflow.split("\n  android:\n", 1)[1].split("\n  ios:\n", 1)[0]
        steps = job.split("\n      - name: ")
        job_config = job.split("\n    steps:\n", 1)[0]
        commands = {
            "android-existing": next(
                step for step in steps
                if step.startswith("Check privacy, model import, and draft save on Android Emulator\n")
            ),
            "android-draft-restore": next(
                step for step in steps if step.startswith("Check draft restore on API-35 Android Emulator\n")
            ),
            "android-protected-key": next(
                step for step in steps if step.startswith("Check protected-key provider on API-35 Android Emulator\n")
            ),
            "android-draft-cipher": next(
                step for step in steps if step.startswith("Check draft cipher native JCE helper on API-35 Android Emulator\n")
            ),
        }
        self.assertIn("KOTOHA_ANDROID_GRADLE_LOG_MAX_BYTES: '4194304'", job_config)
        self.assertNotIn("KOTOHA_ANDROID_INSTRUMENTATION_MAX_ATTEMPTS", job_config)
        self.assertNotIn("KOTOHA_ANDROID_INSTRUMENTATION_RETRY_BACKOFF_SECONDS", job_config)
        for suite, step in commands.items():
            with self.subTest(suite=suite):
                self.assertEqual(step.count("python3 ../tools/android_gradle.py run"), 1)
                self.assertIn(f"--suite {suite}", step)
                self.assertIn('--max-log-bytes "$KOTOHA_ANDROID_GRADLE_LOG_MAX_BYTES"', step)
                self.assertNotIn("--max-attempts", step)
                self.assertNotIn("--retry-backoff-seconds", step)
                self.assertNotIn("android_gradle_429", step)
                self.assertNotIn("tee", step)
                if suite == "android-existing":
                    self.assertIn("timeout-minutes: 10", step)
                    self.assertIn("ANDROID_TEST_TIMEOUT: 7m", step)
                    self.assertIn('timeout "$ANDROID_TEST_TIMEOUT" ./gradlew --no-daemon :app:connectedDebugAndroidTest', step)
                else:
                    self.assertIn("timeout-minutes: 6", step)
                    self.assertIn("timeout --kill-after=10s 5m ./gradlew --no-daemon :app:connectedDebugAndroidTest", step)

        existing = commands["android-existing"]
        self.assertIn(
            "-Pandroid.testInstrumentationRunnerArguments.class="
            "org.kotoha.app.MainActivityPrivacyTest,org.kotoha.app.TextImportTest,"
            "org.kotoha.app.ModelPackageTest,org.kotoha.app.MainActivityBackupRouteTest,"
            "org.kotoha.app.MainActivityDraftRestartTest#testSaveEncryptedDraft",
            existing,
        )
        self.assertIn("-Pandroid.injected.androidTest.leaveApksInstalledAfterRun=true", existing)
        self.assertIn('-Pandroid.testInstrumentationRunnerArguments.axTimeoutMillis="$ANDROID_AX_TIMEOUT_MILLIS"', existing)
        self.assertIn('-Pandroid.testInstrumentationRunnerArguments.axPollMillis="$ANDROID_AX_POLL_MILLIS"', existing)
        self.assertIn('-Pandroid.testInstrumentationRunnerArguments.profileBytes="$PROFILE_BYTES"', existing)
        restore = commands["android-draft-restore"]
        self.assertIn("timeout --kill-after=10s 5m ./gradlew --no-daemon :app:connectedDebugAndroidTest", restore)
        self.assertIn("MainActivityDraftRestartTest#testRestoreEncryptedDraft", restore)
        protected = commands["android-protected-key"]
        self.assertIn("ProtectedKeyProviderTest", protected)
        draft = commands["android-draft-cipher"]
        self.assertIn("DraftCipherNativeJceTest", draft)

        stop = next(step for step in steps if "id: android-draft-force-stop\n" in step)
        self.assertIn("steps.android-existing-instrumentation.outcome == 'success'", stop)
        self.assertIn("timeout --kill-after=5s 20s adb -s \"$ANDROID_SERIAL\" shell am force-stop org.kotoha.app", stop)
        between = job.split(commands["android-existing"], 1)[1].split(restore, 1)[0]
        self.assertIn(stop, between)
        self.assertNotIn("connectedDebugAndroidTest", between)
        self.assertLess(job.index(restore), job.index("id: android-draft-store-integration"))
        store = next(step for step in steps if step.startswith("Check Android draft store on API-35 Android Emulator\n"))
        self.assertIn('integration_test/android_draft_store_test.dart -d "$ANDROID_SERIAL"', store)
        self.assertNotIn("android_gradle.py", store)
        self.assertNotIn("upload-artifact", store)
