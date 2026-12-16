from pathlib import Path
import tempfile
import unittest

from capture_ndk_terms import capture


NDK_VERSION = "28.2.13676358"


class CaptureNdkTermsTests(unittest.TestCase):
    def setUp(self):
        self.temporary = tempfile.TemporaryDirectory()
        self.root = Path(self.temporary.name) / "ndk"
        self.root.mkdir()
        self.toolchain = self.root / "toolchains/llvm/prebuilt/linux-x86_64"
        self.toolchain.mkdir(parents=True)
        (self.root / "source.properties").write_text(
            f"Pkg.Revision = {NDK_VERSION}\n", encoding="utf-8")
        (self.toolchain / "clang_source_info.md").write_text(
            "pinned source metadata\n", encoding="utf-8")
        (self.toolchain / "NOTICE").write_text(
            "toolchain notice\n", encoding="utf-8")

    def tearDown(self):
        self.temporary.cleanup()

    def capture_package(self, xml):
        package = self.root / "package.xml"
        package.write_text(xml, encoding="utf-8")
        output = Path(self.temporary.name) / "captured"
        manifest = capture(self.root, output, NDK_VERSION, max_files=8, max_bytes=4096)
        record = next(item for item in manifest["files"] if item["path"] == "package.xml")
        self.assertEqual((output / "records/package.xml").read_bytes(), package.read_bytes())
        self.assertLessEqual(manifest["total_bytes"], manifest["bounds"]["max_bytes"])
        self.assertIn("not a legal classification", manifest["capture_scope"])
        self.assertEqual(manifest["schema"], 2)
        self.assertEqual(manifest["toolchain_host"], "linux-x86_64")
        self.assertNotIn("target", manifest)
        return record

    def test_labels_embedded_package_license_terms(self):
        record = self.capture_package(
            '<repository><localPackage path="ndk;28.2.13676358">'
            '<license id="android-sdk-license">Terms and Conditions</license>'
            '</localPackage></repository>')

        self.assertEqual(record["role"], "package-metadata-with-license-terms")

    def test_metadata_without_license_terms_is_not_mislabeled(self):
        record = self.capture_package(
            '<repository><localPackage path="ndk;28.2.13676358" />'
            '</repository>')

        self.assertEqual(record["role"], "package-metadata")


if __name__ == "__main__":
    unittest.main()
