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

    def test_build_failure_diagnostic_is_uploaded_only_as_sanitized_summary(self):
        workflow = WORKFLOW.read_text(encoding="utf-8")
        job = workflow.split("\n  android:\n", 1)[1].split("\n  ios:\n", 1)[0]
        steps = job.split("\n      - name: ")
        build = next(step for step in steps if step.startswith("Build Android debug APK\n"))
        upload = next(step for step in steps if step.startswith("Retain sanitized Android build failure classification\n"))
        job_config = job.split("\n    steps:\n", 1)[0]
        self.assertIn(
            'if [ -n "${RUNNER_TEMP:-}" ] && diagnostic_root="$(mktemp -d -- '
            '"$RUNNER_TEMP/android-build-diagnostic-$KOTOHA_GITHUB_RUN_ID-'
            '$KOTOHA_GITHUB_RUN_ATTEMPT.XXXXXX" 2>/dev/null)"; then\n'
            "            printf 'diagnostic-root=%s\\n' \"$diagnostic_root\" >> \"$GITHUB_OUTPUT\"\n"
            '          else\n'
            '            diagnostic_root=\n'
            '          fi\n',
            build,
        )
        self.assertNotRegex(build, r"(?m)^\s*rm\b")
        self.assertIn(
            '            if [ -n "$diagnostic_root" ]; then\n'
            '              diagnostic="$diagnostic_root/attempt-$attempt.json"\n'
            '              summary_args=(--summary-output "$diagnostic")\n',
            build,
        )
        self.assertIn('"${summary_args[@]}"', build)
        self.assertIn(
            'if [ -z "$diagnostic_root" ] || ! python3 tools/android_gradle_429.py retryable '
            '--build-attempt "$attempt" --min-mtime "$attempt_started_epoch" '
            '"$diagnostic"; then\n',
            build,
        )
        self.assertIn('--max-log-bytes "$KOTOHA_ANDROID_GRADLE_LOG_MAX_BYTES"', build)
        self.assertIn("KOTOHA_GITHUB_RUN_ID: ${{ github.run_id }}", build)
        self.assertIn("KOTOHA_GITHUB_RUN_ATTEMPT: ${{ github.run_attempt }}", build)
        self.assertIn("KOTOHA_GITHUB_SHA: ${{ github.sha }}", build)
        self.assertIn("KOTOHA_ANDROID_GRADLE_LOG_MAX_BYTES: '4194304'", job_config)
        self.assertIn(
            "if: ${{ always() && steps.android-build.outcome == 'failure' "
            "&& steps.android-build.outputs.diagnostic-root != '' }}",
            upload,
        )
        diagnostic_glob = "${{ steps.android-build.outputs.diagnostic-root }}/attempt-[123].json"
        self.assertIn(
            f"          path: |\n            {diagnostic_glob}\n"
            f"            !{diagnostic_glob}/**/*\n          if-no-files-found: ignore\n",
            upload,
        )
        self.assertIn("retention-days: 7", upload)
        self.assertIn("continue-on-error: true", upload)
        self.assertNotIn(".log", upload)

    def test_instrumentation_uses_shared_bounded_capture_without_raw_attempt_logs(self):
        workflow = WORKFLOW.read_text(encoding="utf-8")
        job = workflow.split("\n  android:\n", 1)[1].split("\n  ios:\n", 1)[0]
        steps = job.split("\n      - name: ")
        instrumentation = next(
            step for step in steps
            if step.startswith("Check privacy, model import, and draft save on Android Emulator\n")
        )
        protected = next(
            step for step in steps
            if step.startswith("Check protected-key provider on API-35 Android Emulator\n")
        )
        job_config = job.split("\n    steps:\n", 1)[0]

        self.assertIn("KOTOHA_ANDROID_INSTRUMENTATION_MAX_ATTEMPTS: '3'", job_config)
        self.assertIn("KOTOHA_ANDROID_INSTRUMENTATION_RETRY_BACKOFF_SECONDS: '30'", job_config)
        self.assertIn("KOTOHA_ANDROID_GRADLE_LOG_MAX_BYTES: '4194304'", job_config)
        self.assertIn("python3 ../tools/android_gradle_429.py instrumentation", instrumentation)
        self.assertIn(
            '--max-attempts "$KOTOHA_ANDROID_INSTRUMENTATION_MAX_ATTEMPTS"',
            instrumentation,
        )
        self.assertIn(
            '--retry-backoff-seconds "$KOTOHA_ANDROID_INSTRUMENTATION_RETRY_BACKOFF_SECONDS"',
            instrumentation,
        )
        self.assertIn('--max-log-bytes "$KOTOHA_ANDROID_GRADLE_LOG_MAX_BYTES"', instrumentation)
        self.assertIn(
            'timeout "$ANDROID_TEST_TIMEOUT" ./gradlew --no-daemon :app:connectedDebugAndroidTest',
            instrumentation,
        )
        self.assertIn(
            'org.kotoha.app.MainActivityDraftRestartTest#testSaveEncryptedDraft',
            instrumentation,
        )
        self.assertIn("-Pandroid.injected.androidTest.leaveApksInstalledAfterRun=true", instrumentation)
        stop = next(step for step in steps if "id: android-draft-force-stop\n" in step)
        restore = next(step for step in steps if "id: android-draft-restore-test\n" in step)
        self.assertIn("steps.android-existing-instrumentation.outcome == 'success'", stop)
        self.assertIn('timeout --kill-after=5s 20s adb -s "$ANDROID_SERIAL" shell am force-stop org.kotoha.app', stop)
        self.assertIn("steps.android-draft-force-stop.outcome == 'success'", restore)
        self.assertIn("timeout --kill-after=10s 5m ./gradlew --no-daemon :app:connectedDebugAndroidTest", restore)
        self.assertIn("--max-attempts 1", restore)
        self.assertIn("Arguments.class=org.kotoha.app.MainActivityDraftRestartTest#testRestoreEncryptedDraft", restore)
        # No intervening connected run may uninstall the saved workspace.
        between = job.split(instrumentation, 1)[1].split(restore, 1)[0]
        self.assertIn(stop, between)
        self.assertIn("--suite android-existing", between)
        self.assertNotIn("connectedDebugAndroidTest", between)
        self.assertLess(job.index(restore), job.index("id: android-draft-store-integration"))
        self.assertNotIn("tee", instrumentation)
        self.assertNotIn("android-test-attempt-", instrumentation)
        self.assertNotIn("PIPESTATUS", instrumentation)
        # The protected-key suite reuses the same capped in-memory capture
        # without adding retries, preserving its no-retry behavior.
        self.assertIn("python3 ../tools/android_gradle_429.py instrumentation", protected)
        self.assertIn("--suite android-protected-key", protected)
        self.assertIn(
            '--summary-output "$RUNNER_TEMP/android-protected-key-instrumentation-failure-summary.json"',
            protected,
        )
        self.assertIn("--max-attempts 1", protected)
        self.assertIn("--retry-backoff-seconds 0", protected)
        self.assertIn('--max-log-bytes "$KOTOHA_ANDROID_GRADLE_LOG_MAX_BYTES"', protected)
        self.assertIn(
            "timeout --kill-after=10s 5m ./gradlew --no-daemon :app:connectedDebugAndroidTest",
            protected,
        )
        self.assertNotIn("tee", protected)
        self.assertNotIn("android-test-attempt-", protected)
        self.assertNotIn("PIPESTATUS", protected)
        self.assertNotIn("test_failure", protected)
        # The draft-cipher native JCE suite reuses the same capped in-memory
        # capture without adding retries, on the already-booted emulator.
        # Native helper runtime only: no MethodChannel, device, or restart.
        draft = next(
            step for step in steps
            if step.startswith("Check draft cipher native JCE helper on API-35 Android Emulator\n")
        )
        self.assertIn("python3 ../tools/android_gradle_429.py instrumentation", draft)
        self.assertIn("--suite android-draft-cipher", draft)
        self.assertIn(
            '--summary-output "$RUNNER_TEMP/android-draft-cipher-native-jce-instrumentation-failure-summary.json"',
            draft,
        )
        self.assertIn("--max-attempts 1", draft)
        self.assertIn("--retry-backoff-seconds 0", draft)
        self.assertIn('--max-log-bytes "$KOTOHA_ANDROID_GRADLE_LOG_MAX_BYTES"', draft)
        self.assertIn(
            "timeout --kill-after=10s 5m ./gradlew --no-daemon :app:connectedDebugAndroidTest",
            draft,
        )
        self.assertIn(
            "-Pandroid.testInstrumentationRunnerArguments.class=org.kotoha.app.DraftCipherNativeJceTest",
            draft,
        )
        self.assertNotIn("tee", draft)
        self.assertNotIn("android-test-attempt-", draft)
        self.assertNotIn("PIPESTATUS", draft)
        self.assertNotIn("test_failure", draft)
        # Real on-device Flutter round trip through AndroidDraftStore over the
        # actual MethodChannel plugins. Single bounded attempt, no retries,
        # no log capture, and no artifact retains user data: only the fixed
        # stage outcome reaches the sanitized stage summary.
        store = next(
            step for step in steps
            if step.startswith("Check Android draft store on API-35 Android Emulator\n")
        )
        self.assertIn("steps.android-emulator.outcome == 'success'", store)
        self.assertIn("timeout-minutes: 10", store)
        self.assertIn(
            'timeout --kill-after=10s 8m flutter test --no-pub',
            store,
        )
        self.assertIn(
            'integration_test/android_draft_store_test.dart -d "$ANDROID_SERIAL"',
            store,
        )
        self.assertNotIn("continue-on-error", store)
        self.assertNotIn("--no-uninstall", store)
        self.assertNotIn("tee", store)
        self.assertNotIn("android_gradle_429", store)
        self.assertNotIn("retry", store.lower())
        self.assertNotIn("upload-artifact", store)
        self.assertNotIn("tee", draft)
        self.assertNotIn("android-test-attempt-", draft)
        self.assertNotIn("PIPESTATUS", draft)
        self.assertNotIn("test_failure", draft)
