#!/usr/bin/env python3
"""Fail unless an APK ZIP contains no JAR signature material or APK Signing Block."""

from __future__ import annotations

import argparse
from pathlib import Path, PurePosixPath
import struct
import sys
from zipfile import ZipFile

APK_SIGNING_BLOCK_MAGIC = b"APK Sig Block 42"
APK_SIGNATURE_SUFFIXES = {".sf", ".rsa", ".dsa", ".ec", ".sig"}


def _jar_signature_entries(archive: ZipFile) -> list[str]:
    return [
        entry.filename
        for entry in archive.infolist()
        if len(PurePosixPath(entry.filename).parts) == 2
        and PurePosixPath(entry.filename).parts[0].casefold() == "meta-inf"
        and PurePosixPath(entry.filename).suffix.casefold() in APK_SIGNATURE_SUFFIXES
    ]


def _check_apk_signing_block(path: Path, central_directory_offset: int) -> None:
    # APK Signature Scheme v2/v3 metadata lives immediately before the ZIP
    # Central Directory. Its footer is a uint64 size and the fixed magic below.
    if central_directory_offset < 24:
        return

    with path.open("rb") as apk:
        apk.seek(central_directory_offset - 24)
        footer = apk.read(24)
        if len(footer) != 24:
            raise ValueError("could not inspect APK signing-block footer")
        footer_size = struct.unpack_from("<Q", footer)[0]
        magic = footer[8:]

        if magic != APK_SIGNING_BLOCK_MAGIC:
            # A damaged magic must not turn a recognizable signing block into
            # evidence of an unsigned APK. Matching size words are treated
            # as evidence of a damaged block and therefore fail closed.
            block_start = central_directory_offset - footer_size - 8
            if (
                footer_size >= 24
                and block_start >= 0
                and _read_u64(apk, block_start) == footer_size
            ):
                raise ValueError("malformed APK Signing Block: missing magic")
            return

        if footer_size < 24 or footer_size + 8 > central_directory_offset:
            raise ValueError("malformed APK Signing Block size")
        block_start = central_directory_offset - footer_size - 8
        if _read_u64(apk, block_start) != footer_size:
            raise ValueError("malformed APK Signing Block size fields")

        pairs_start = block_start + 8
        pairs_end = central_directory_offset - 24
        if pairs_start >= pairs_end:
            raise ValueError("malformed empty APK Signing Block")

        pair_count = 0
        position = pairs_start
        while position < pairs_end:
            if pairs_end - position < 8:
                raise ValueError("malformed APK Signing Block pair length")
            apk.seek(position)
            pair_length = _read_u64(apk, position)
            if pair_length < 4 or pair_length > pairs_end - position - 8:
                raise ValueError("malformed APK Signing Block pair")
            pair_count += 1
            position += 8 + pair_length
        if position != pairs_end or pair_count == 0:
            raise ValueError("malformed APK Signing Block pairs")

        raise ValueError("APK Signing Block present; refusing unsigned claim")


def _read_u64(stream, offset: int) -> int:
    stream.seek(offset)
    raw = stream.read(8)
    if len(raw) != 8:
        raise ValueError("truncated APK Signing Block")
    return struct.unpack("<Q", raw)[0]


def check_unsigned_apk(path: Path) -> None:
    """Inspect the complete ZIP and reject any recognized APK signing material."""
    if not path.is_file() or path.is_symlink():
        raise ValueError("APK must be a non-symlink regular file")

    try:
        with ZipFile(path) as archive:
            corrupt_entry = archive.testzip()
            if corrupt_entry is not None:
                raise ValueError(f"corrupt APK ZIP entry: {corrupt_entry}")
            signature_entries = _jar_signature_entries(archive)
            central_directory_offset = archive.start_dir
    except ValueError:
        raise
    except Exception as error:
        raise ValueError("could not inspect APK ZIP") from error

    if signature_entries:
        raise ValueError(
            "APK JAR signature material present: " + ", ".join(signature_entries)
        )
    _check_apk_signing_block(path, central_directory_offset)


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("apk", type=Path)
    args = parser.parse_args(argv)
    try:
        check_unsigned_apk(args.apk)
    except (OSError, ValueError) as error:
        print(f"FAIL {args.apk.name}: {error}", file=sys.stderr)
        return 1
    print(f"Verified no APK signature material in {args.apk.name}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
