import json
import tempfile
import unittest
from pathlib import Path

from tools.export_xctest_attachments import export_required_attachments


class XCTestAttachmentExportTests(unittest.TestCase):
    def test_exports_indexed_xcode_failure_attachments(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            raw = root / "raw"
            output = root / "selected"
            raw.mkdir()
            hierarchy = b"Translation text\nExport translation\n"
            image = b"\x89PNG\r\n\x1a\nsynthetic"
            (raw / "hierarchy.txt").write_bytes(hierarchy)
            (raw / "window.png").write_bytes(image)
            (raw / "manifest.json").write_text(json.dumps([{
                "testIdentifier": "NativeExportPanelUITests/testNativeSavePanel",
                "attachments": [
                    {
                        "suggestedHumanReadableName": (
                            "XCTest accessibility hierarchy_0_"
                            "64E000CC-1616-4BAE-8645-AE630E7758D5.txt"
                        ),
                        "exportedFileName": "hierarchy.txt",
                    },
                    {
                        "suggestedHumanReadableName": (
                            "XCTest application window_0_"
                            "A72090CF-5EE0-47B0-8DC4-82B82EFFC640.png"
                        ),
                        "exportedFileName": "window.png",
                    },
                ],
            }]), encoding="utf-8")

            export_required_attachments(raw, output)

            self.assertEqual((output / "accessibility-hierarchy.txt").read_bytes(), hierarchy)
            self.assertEqual((output / "application-window.png").read_bytes(), image)

    def test_requires_both_attachments_from_the_same_test(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            raw = root / "raw"
            raw.mkdir()
            (raw / "hierarchy.txt").write_text("tree", encoding="utf-8")
            (raw / "window.png").write_bytes(b"\x89PNG\r\n\x1a\nsynthetic")
            attachments = [
                ({"testIdentifier": "first", "attachments": [{
                    "suggestedHumanReadableName": "XCTest accessibility hierarchy_0_"
                    "64E000CC-1616-4BAE-8645-AE630E7758D5.txt",
                    "exportedFileName": "hierarchy.txt",
                }]}),
                ({"testIdentifier": "second", "attachments": [{
                    "suggestedHumanReadableName": "XCTest application window_0_"
                    "A72090CF-5EE0-47B0-8DC4-82B82EFFC640.png",
                    "exportedFileName": "window.png",
                }]}),
            ]
            (raw / "manifest.json").write_text(json.dumps(attachments), encoding="utf-8")

            with self.assertRaisesRegex(ValueError, "ambiguous"):
                export_required_attachments(raw, root / "selected")


    def test_ios_cancel_test_supplies_failure_attachments_required_by_exporter(self):
        source = (Path(__file__).resolve().parents[1]
                  / "ios/RunnerUITests/LanguageFieldAccessibilityTests.swift").read_text(
                      encoding="utf-8")
        cancel_test = source.split(
            "func testImportChannelPresentsSystemPickerAndCancellationKeepsDraft()", 1
        )[1].split("  // Bounded XCUI observations", 1)[0]
        self.assertIn("addTeardownBlock", cancel_test)
        self.assertIn("self.testRun?.totalFailureCount", cancel_test)
        helper = source.split("private func retainFailureDiagnostics()", 1)[1].split(
            "  // Bounded XCUI observations", 1)[0]
        self.assertIn("app.debugDescription.prefix(16_384)", helper)
        self.assertIn('hierarchy.name = "XCTest accessibility hierarchy"', helper)
        self.assertIn('window.name = "XCTest application window"', helper)
        self.assertEqual(helper.count(".lifetime = .deleteOnSuccess"), 2)


if __name__ == "__main__":
    unittest.main()
