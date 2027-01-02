"""Platform mapping and workflow contract tests for Apple CI evidence."""
import re
import unittest

from tools.test_ci_summary import WORKFLOW, _step_block_by_id, assert_summary_steps, run_platform_summary

STAGE_STEPS_IOS = {
    "checkout": "ios-checkout",
    "flutter_setup": "ios-flutter-setup",
    "dependencies": "ios-dependencies",
    "debug_build": "ios-debug-build",
    "native_tests": "ios-native-tests",
}

STAGE_STEPS_IOS_XCUI = {
    "checkout": "ios-xcui-checkout",
    "flutter_setup": "ios-xcui-flutter-setup",
    "dependencies": "ios-xcui-dependencies",
    "debug_build": "ios-xcui-debug-build",
    "xcui_runtime": "ios-xcui-runtime",
}

STAGE_STEPS_MACOS = {
    "checkout": "macos-checkout",
    "flutter_setup": "macos-flutter-setup",
    "enable_macos": "macos-enable-macos",
    "dependencies": "macos-dependencies",
    "draft_storage_tests": "macos-draft-storage-tests",
    "profile_decode": "macos-profile-decode",
    "profile_editor": "macos-profile-editor",
    "validation_build": "validation-build",
    "native_vision_tests": "macos-native-vision-tests",
    "native_export_compile": "macos-native-export-compile",
    "native_export_ui_test": "macos-native-export-ui-test",
    "native_cancel": "macos-native-cancel",
    "native_keychain_test": "macos-native-keychain-test",
}

STAGE_STEPS_MACOS_PERMISSIONS = {
    "checkout": "macos-permissions-checkout",
    "flutter_setup": "macos-permissions-flutter-setup",
    "enable_macos": "macos-permissions-enable-macos",
    "dependencies": "macos-permissions-dependencies",
    "arch": "macos-permissions-arch",
    "permissions_test": "macos-permissions-test",
    "backup_primitives_test": "macos-permissions-backup-primitives-test",
}


def _job_block(workflow, header, next_header):
    return workflow.split(f"\n  {header}:\n", 1)[1].split(f"\n  {next_header}:\n", 1)[0]


class AppleWrapperImportTests(unittest.TestCase):
    def test_apple_wrappers_share_common_writer(self):
        import tools.ios_ci_summary as ios_summary
        import tools.ios_xcui_ci_summary as ios_xcui_summary
        import tools.macos_ci_summary as macos_summary
        import tools.macos_permissions_ci_summary as macos_permissions_summary
        from tools import ci_summary
        for wrapper in (
            ios_summary,
            ios_xcui_summary,
            macos_summary,
            macos_permissions_summary,
        ):
            self.assertIs(wrapper.main, ci_summary.main)
            self.assertTrue(wrapper.STAGES)

    def test_apple_wrappers_expose_fixed_stage_maps(self):
        import tools.ios_ci_summary as ios_summary
        import tools.ios_xcui_ci_summary as ios_xcui_summary
        import tools.macos_ci_summary as macos_summary
        import tools.macos_permissions_ci_summary as macos_permissions_summary
        self.assertEqual(tuple(ios_summary.STAGES), tuple(STAGE_STEPS_IOS))
        self.assertEqual(tuple(ios_xcui_summary.STAGES), tuple(STAGE_STEPS_IOS_XCUI))
        self.assertEqual(tuple(macos_summary.STAGES), tuple(STAGE_STEPS_MACOS))
        self.assertEqual(
            tuple(macos_permissions_summary.STAGES), tuple(STAGE_STEPS_MACOS_PERMISSIONS)
        )


class AppleCiSummaryTests(unittest.TestCase):
    def test_ios_wrapper_captures_only_ios_stages(self):
        summary = run_platform_summary("ios", {
            "KOTOHA_IOS_JOB_STATUS": "failure",
            "KOTOHA_IOS_STAGE_DEBUG_BUILD": "failure",
            "KOTOHA_IOS_STAGE_NATIVE_TESTS": "success",
            "KOTOHA_MACOS_STAGE_CHECKOUT": "success",
        })
        self.assertEqual(summary["job_status_at_capture"], "failure")
        self.assertEqual(summary["stages"], dict.fromkeys(STAGE_STEPS_IOS, "unknown") | {
            "debug_build": "failure", "native_tests": "success",
        })

    def test_ios_xcui_wrapper_captures_only_xcui_stages(self):
        summary = run_platform_summary("ios_xcui", {
            "KOTOHA_IOS_XCUI_JOB_STATUS": "failure",
            "KOTOHA_IOS_XCUI_STAGE_DEBUG_BUILD": "failure",
            "KOTOHA_IOS_XCUI_STAGE_XCUI_RUNTIME": "success",
            "KOTOHA_IOS_STAGE_CHECKOUT": "success",
        })
        self.assertEqual(summary["job_status_at_capture"], "failure")
        self.assertEqual(summary["stages"], dict.fromkeys(STAGE_STEPS_IOS_XCUI, "unknown") | {
            "debug_build": "failure", "xcui_runtime": "success",
        })

    def test_macos_wrapper_captures_only_macos_stages(self):
        summary = run_platform_summary("macos", {
            "KOTOHA_MACOS_JOB_STATUS": "failure",
            "KOTOHA_MACOS_STAGE_VALIDATION_BUILD": "failure",
            "KOTOHA_MACOS_STAGE_DRAFT_STORAGE_TESTS": "success",
            "KOTOHA_IOS_STAGE_CHECKOUT": "success",
        })
        self.assertEqual(summary["job_status_at_capture"], "failure")
        self.assertEqual(summary["stages"], dict.fromkeys(STAGE_STEPS_MACOS, "unknown") | {
            "validation_build": "failure", "draft_storage_tests": "success",
        })

    def test_macos_permissions_wrapper_distinguishes_backup_failure(self):
        summary = run_platform_summary("macos_permissions", {
            "KOTOHA_MACOS_PERMISSIONS_JOB_STATUS": "failure",
            "KOTOHA_MACOS_PERMISSIONS_STAGE_PERMISSIONS_TEST": "success",
            "KOTOHA_MACOS_PERMISSIONS_STAGE_BACKUP_PRIMITIVES_TEST": "failure",
            "KOTOHA_MACOS_PERMISSIONS_STAGE_DEPENDENCIES": "success",
            "KOTOHA_MACOS_STAGE_CHECKOUT": "success",
        })
        self.assertEqual(summary["job_status_at_capture"], "failure")
        self.assertEqual(
            summary["stages"],
            dict.fromkeys(STAGE_STEPS_MACOS_PERMISSIONS, "unknown") | {
                "permissions_test": "success", "backup_primitives_test": "failure",
                "dependencies": "success",
            },
        )

    def test_ios_workflow_maps_every_stage_to_one_step_outcome(self):
        workflow = WORKFLOW.read_text(encoding="utf-8")
        job = _job_block(workflow, "ios", "ios-xcui-runtime")
        recorded, writer, uploader, _ = re.split(
            r"^      - name: (?:Write|Retain) sanitized iOS CI stage summary\n"
            r"|^      - name: Write sanitized iOS native XCTest outcomes\n",
            job, flags=re.M, maxsplit=3,
        )
        self.assertCountEqual(
            re.findall(r"^        id: ([\w-]+)$", recorded, re.M),
            STAGE_STEPS_IOS.values(),
        )
        assert_summary_steps(
            self, "ios", STAGE_STEPS_IOS, writer, uploader,
            'python3 tools/ios_ci_summary.py --output "$RUNNER_TEMP/ios-ci-stage-summary.json"',
        )

    def test_ios_xcui_workflow_maps_every_stage_to_one_step_outcome(self):
        workflow = WORKFLOW.read_text(encoding="utf-8")
        job = _job_block(workflow, "ios-xcui-runtime", "macos-export-permissions")
        recorded, writer, uploader, _ = re.split(
            r"^      - name: (?:Write|Retain) sanitized iOS XCUI CI stage summary\n"
            r"|^      - name: Write sanitized iOS XCUI XCTest outcomes\n",
            job, flags=re.M, maxsplit=3,
        )
        self.assertCountEqual(
            re.findall(r"^        id: ([\w-]+)$", recorded, re.M),
            STAGE_STEPS_IOS_XCUI.values(),
        )
        assert_summary_steps(
            self, "ios_xcui", STAGE_STEPS_IOS_XCUI, writer, uploader,
            'python3 tools/ios_xcui_ci_summary.py --output "$RUNNER_TEMP/ios-xcui-ci-stage-summary.json"',
        )

    def test_macos_workflow_maps_every_stage_to_one_step_outcome(self):
        workflow = WORKFLOW.read_text(encoding="utf-8")
        job = _job_block(workflow, "macos", "windows")
        recorded, writer, uploader, _ = re.split(
            r"^      - name: (?:Write|Retain) sanitized macOS CI stage summary\n"
            r"|^      - name: Write sanitized macOS Keychain XCTest outcomes\n",
            job, flags=re.M, maxsplit=3,
        )
        recorded_ids = re.findall(r"^        id: ([\w-]+)$", recorded, re.M)
        result_upload_id = "macos-native-export-result-upload"
        attachment_export_id = "macos-native-export-attachments-export"
        attachment_log_id = "macos-native-export-attachments-log"
        attachment_upload_id = "macos-native-export-attachments-upload"
        for extra_id in (
            result_upload_id, attachment_export_id, attachment_log_id, attachment_upload_id
        ):
            self.assertEqual(recorded_ids.count(extra_id), 1)
            recorded_ids.remove(extra_id)
        self.assertCountEqual(recorded_ids, STAGE_STEPS_MACOS.values())
        self.assertRegex(job, r"(?m)^    runs-on: xcode-27$")
        ui_test = _step_block_by_id(recorded, STAGE_STEPS_MACOS["native_export_ui_test"])
        self.assertNotRegex(ui_test, r"(?m)^        if:")
        self.assertNotIn("continue-on-error:", ui_test)
        result_upload = _step_block_by_id(recorded, result_upload_id)
        self.assertIn(
            "if: ${{ always() && (steps.macos-native-export-ui-test.outcome == 'success' || steps.macos-native-export-ui-test.outcome == 'failure') }}",
            result_upload,
        )
        self.assertIn("macos-voiceover-xcresult-${{ github.run_attempt }}", result_upload)
        self.assertIn(
            "macos-voiceover-${{ github.run_id }}-${{ github.run_attempt }}.xcresult",
            result_upload,
        )
        self.assertIn("retention-days: 7", result_upload)
        attachment_export = _step_block_by_id(recorded, attachment_export_id)
        self.assertIn(
            "if: ${{ always() && (steps.macos-native-export-ui-test.outcome == 'success' || steps.macos-native-export-ui-test.outcome == 'failure') }}",
            attachment_export,
        )
        self.assertIn(
            'xcrun xcresulttool export attachments --path "$bundle" --output-path "$raw_dir"',
            attachment_export,
        )
        self.assertIn(
            'python3 tools/export_xctest_attachments.py "$raw_dir" "$attachments_dir"',
            attachment_export,
        )
        self.assertNotIn("--only-failures", attachment_export)
        attachment_log = _step_block_by_id(recorded, attachment_log_id)
        self.assertIn(
            "if: ${{ always() && steps.macos-native-export-attachments-export.outcome == 'success' }}",
            attachment_log,
        )
        self.assertIn('"manifest.json"', attachment_log)
        self.assertIn("NativeExportPanelUITests/testVoiceOverSourceLanguageEditorName()", attachment_log)
        self.assertIn('["accessibility_hierarchy"]', attachment_log)
        self.assertIn("limit = 32768", attachment_log)
        self.assertIn('decode("utf-8", errors="ignore")', attachment_log)
        self.assertIn('sys.stdout.write(f"| {line}\\n")', attachment_log)
        attachment_upload = _step_block_by_id(recorded, attachment_upload_id)
        self.assertIn(
            "if: ${{ always() && steps.macos-native-export-attachments-export.outcome == 'success' }}",
            attachment_upload,
        )
        self.assertIn("macos-voiceover-attachments-${{ github.run_attempt }}", attachment_upload)
        self.assertIn("retention-days: 7", attachment_upload)
        assert_summary_steps(
            self, "macos", STAGE_STEPS_MACOS, writer, uploader,
            'python3 tools/macos_ci_summary.py --output "$RUNNER_TEMP/macos-ci-stage-summary.json"',
        )

    def test_macos_permissions_workflow_maps_every_stage_to_one_step_outcome(self):
        workflow = WORKFLOW.read_text(encoding="utf-8")
        job = _job_block(workflow, "macos-export-permissions", "macos")
        recorded, writer, uploader = re.split(
            r"^      - name: (?:Write|Retain) sanitized macOS permissions CI stage summary\n",
            job, flags=re.M,
        )
        self.assertCountEqual(
            re.findall(r"^        id: ([\w-]+)$", recorded, re.M),
            STAGE_STEPS_MACOS_PERMISSIONS.values(),
        )
        backup = _step_block_by_id(recorded, STAGE_STEPS_MACOS_PERMISSIONS["backup_primitives_test"])
        self.assertNotIn("        if:", backup)
        self.assertRegex(backup, r"(?m)^        timeout-minutes: [1-9][0-9]*$")
        self.assertIn(
            "run: flutter test --no-pub --reporter expanded test/portable_backup_primitives_test.dart",
            backup,
        )
        assert_summary_steps(
            self, "macos_permissions", STAGE_STEPS_MACOS_PERMISSIONS, writer, uploader,
            'python3 tools/macos_permissions_ci_summary.py --output "$RUNNER_TEMP/macos-permissions-ci-stage-summary-${{ matrix.arch }}.json"',
        )


if __name__ == "__main__":
    unittest.main()
