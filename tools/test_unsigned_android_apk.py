import struct
import tempfile
import unittest
from pathlib import Path
from zipfile import ZipFile

from tools.check_unsigned_android_apk import check_unsigned_apk

SIGNING_BLOCK_MAGIC = b"APK Sig Block 42"


def _write_apk(path: Path, entries: dict[str, bytes] | None = None) -> None:
    with ZipFile(path, "w") as archive:
        archive.writestr("AndroidManifest.xml", b"manifest")
        archive.writestr("classes.dex", b"dex")
        for name, contents in (entries or {}).items():
            archive.writestr(name, contents)


def _add_signing_block(
    path: Path, *, bad_pair: bool = False, bad_magic: bool = False, bad_size: bool = False
) -> None:
    with ZipFile(path) as archive:
        central_directory_offset = archive.start_dir

    pair_contents = struct.pack("<I", 0x7109871A) + b"signature"
    pair_length = len(pair_contents) + (100 if bad_pair else 0)
    pairs = struct.pack("<Q", pair_length) + pair_contents
    size = len(pairs) + 24
    block = (
        struct.pack("<Q", size)
        + pairs
        + struct.pack("<Q", size + (1 if bad_size else 0))
        + (SIGNING_BLOCK_MAGIC[:-1] + b"!" if bad_magic else SIGNING_BLOCK_MAGIC)
    )

    contents = bytearray(path.read_bytes())
    contents[central_directory_offset:central_directory_offset] = block
    new_central_directory_offset = central_directory_offset + len(block)
    eocd_offset = contents.rfind(b"PK\x05\x06")
    if eocd_offset < 0:
        raise AssertionError("ZIP end-of-central-directory record missing")
    struct.pack_into("<I", contents, eocd_offset + 16, new_central_directory_offset)
    path.write_bytes(contents)


class UnsignedAndroidApkTest(unittest.TestCase):
    def test_unsigned_zip_with_manifest_is_accepted(self):
        with tempfile.TemporaryDirectory() as temporary:
            apk = Path(temporary) / "unsigned.apk"
            _write_apk(apk, {"META-INF/MANIFEST.MF": b"Manifest-Version: 1.0\n"})
            check_unsigned_apk(apk)

    def test_v1_signature_files_are_rejected(self):
        for extension in ("SF", "RSA", "DSA", "EC", "SIG"):
            with self.subTest(extension=extension), tempfile.TemporaryDirectory() as temporary:
                apk = Path(temporary) / "signed.apk"
                _write_apk(apk, {f"META-INF/CERT.{extension}": b"signature"})
                with self.assertRaisesRegex(ValueError, "JAR signature material"):
                    check_unsigned_apk(apk)

    def test_apk_signing_block_is_rejected_even_without_valid_signature(self):
        with tempfile.TemporaryDirectory() as temporary:
            apk = Path(temporary) / "v2.apk"
            _write_apk(apk)
            _add_signing_block(apk)
            with self.assertRaisesRegex(ValueError, "APK Signing Block present"):
                check_unsigned_apk(apk)

    def test_malformed_signing_block_pair_fails_closed(self):
        with tempfile.TemporaryDirectory() as temporary:
            apk = Path(temporary) / "malformed.apk"
            _write_apk(apk)
            _add_signing_block(apk, bad_pair=True)
            with self.assertRaisesRegex(ValueError, "malformed APK Signing Block pair"):
                check_unsigned_apk(apk)

    def test_mismatched_signing_block_sizes_fail_closed(self):
        with tempfile.TemporaryDirectory() as temporary:
            apk = Path(temporary) / "bad-size.apk"
            _write_apk(apk)
            _add_signing_block(apk, bad_size=True)
            with self.assertRaisesRegex(ValueError, "size fields"):
                check_unsigned_apk(apk)

    def test_damaged_signing_block_magic_fails_closed(self):
        with tempfile.TemporaryDirectory() as temporary:
            apk = Path(temporary) / "damaged.apk"
            _write_apk(apk)
            _add_signing_block(apk, bad_magic=True)
            with self.assertRaisesRegex(ValueError, "missing magic"):
                check_unsigned_apk(apk)

    def test_corrupt_zip_and_missing_path_fail_closed(self):
        with tempfile.TemporaryDirectory() as temporary:
            invalid = Path(temporary) / "invalid.apk"
            invalid.write_bytes(b"not a ZIP archive")
            with self.assertRaisesRegex(ValueError, "could not inspect APK ZIP"):
                check_unsigned_apk(invalid)
            with self.assertRaisesRegex(ValueError, "regular file"):
                check_unsigned_apk(Path(temporary) / "missing.apk")


if __name__ == "__main__":
    unittest.main()
