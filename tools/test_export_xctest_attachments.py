import json
import tempfile
import unittest
from pathlib import Path

from tools.export_xctest_attachments import export_required_attachments


_HIERARCHY = "XCTest accessibility hierarchy_0_64E000CC-1616-4BAE-8645-AE630E7758D5.txt"
_WINDOW = "XCTest application window_0_A72090CF-5EE0-47B0-8DC4-82B82EFFC640.png"


def _record(test_id, hierarchy_file, window_file):
    return {
        "testIdentifier": test_id,
        "attachments": [
            {
                "suggestedHumanReadableName": _HIERARCHY,
                "exportedFileName": hierarchy_file,
            },
            {
                "suggestedHumanReadableName": _WINDOW,
                "exportedFileName": window_file,
            },
        ],
    }


class XCTestAttachmentExportTests(unittest.TestCase):
    def test_exports_required_attachments_for_one_failure(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            raw = root / "raw"
            output = root / "selected"
            raw.mkdir()
            hierarchy = b"Translation text\nExport translation\n"
            image = b"\x89PNG\r\n\x1a\nsynthetic"
            (raw / "hierarchy.txt").write_bytes(hierarchy)
            (raw / "window.png").write_bytes(image)
            (raw / "manifest.json").write_text(json.dumps([
                _record(
                    "NativeExportPanelUITests/testVoiceOverSourceLanguageEditorName()",
                    "hierarchy.txt",
                    "window.png",
                ),
            ]), encoding="utf-8")

            export_required_attachments(raw, output)

            self.assertEqual(
                (output / "test-0001/accessibility-hierarchy.txt").read_bytes(),
                hierarchy,
            )
            self.assertEqual(
                (output / "test-0001/application-window.png").read_bytes(), image
            )
            index = json.loads((output / "manifest.json").read_text(encoding="utf-8"))
            self.assertEqual(index["schema_version"], 1)
            self.assertEqual(index["tests"][0]["test_identifier"],
                             "NativeExportPanelUITests/testVoiceOverSourceLanguageEditorName()")

    def test_exports_each_pair_for_multiple_failing_tests(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            raw = root / "raw"
            output = root / "selected"
            raw.mkdir()
            first_hierarchy = b"First test\n"
            second_hierarchy = b"Second test\n"
            first_image = b"\x89PNG\r\n\x1a\nfirst"
            second_image = b"\x89PNG\r\n\x1a\nsecond"
            for name, payload in {
                "first.txt": first_hierarchy,
                "second.txt": second_hierarchy,
                "first.png": first_image,
                "second.png": second_image,
            }.items():
                (raw / name).write_bytes(payload)
            (raw / "manifest.json").write_text(json.dumps([
                _record("LanguageFieldAccessibilityTests/testJapaneseSourceLanguageField()",
                        "second.txt", "second.png"),
                _record("LanguageFieldAccessibilityTests/testEnglishSourceLanguageField()",
                        "first.txt", "first.png"),
            ]), encoding="utf-8")

            export_required_attachments(raw, output)

            index = json.loads((output / "manifest.json").read_text(encoding="utf-8"))
            tests = index["tests"]
            self.assertEqual(
                [test["test_identifier"] for test in tests],
                [
                    "LanguageFieldAccessibilityTests/testEnglishSourceLanguageField()",
                    "LanguageFieldAccessibilityTests/testJapaneseSourceLanguageField()",
                ],
            )
            self.assertEqual(
                (output / tests[0]["accessibility_hierarchy"]).read_bytes(),
                first_hierarchy,
            )
            self.assertEqual(
                (output / tests[0]["application_window"]).read_bytes(), first_image
            )
            self.assertEqual(
                (output / tests[1]["accessibility_hierarchy"]).read_bytes(),
                second_hierarchy,
            )
            self.assertEqual(
                (output / tests[1]["application_window"]).read_bytes(), second_image
            )

    def test_requires_a_complete_pair_for_each_failing_test(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            raw = root / "raw"
            raw.mkdir()
            (raw / "hierarchy.txt").write_text("tree", encoding="utf-8")
            (raw / "window.png").write_bytes(b"\x89PNG\r\n\x1a\nsynthetic")
            (raw / "manifest.json").write_text(json.dumps([
                {
                    "testIdentifier": "first",
                    "attachments": [{
                        "suggestedHumanReadableName": _HIERARCHY,
                        "exportedFileName": "hierarchy.txt",
                    }],
                },
                {
                    "testIdentifier": "second",
                    "attachments": [{
                        "suggestedHumanReadableName": _WINDOW,
                        "exportedFileName": "window.png",
                    }],
                },
            ]), encoding="utf-8")

            with self.assertRaisesRegex(ValueError, "pair is incomplete"):
                export_required_attachments(raw, root / "selected")


if __name__ == "__main__":
    unittest.main()
