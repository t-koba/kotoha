#!/usr/bin/env python3
"""Check an Android APK for the Kotoha evidence runtime shared library."""

from __future__ import annotations

import argparse
from pathlib import Path, PurePosixPath
import sys
from zipfile import BadZipFile, ZipFile

RUNTIME_LIBRARY = "libkotoha_android_runtime.so"
EVIDENCE_ABIS = ("arm64-v8a", "x86_64")


def runtime_library_abis(path: Path) -> set[str]:
    """Return the ABIs whose lib/ directory contains the evidence runtime library."""
    if not path.is_file() or path.is_symlink():
        raise ValueError("APK must be a non-symlink regular file")
    try:
        with ZipFile(path) as archive:
            abis = set()
            for entry in archive.infolist():
                member = PurePosixPath(entry.filename)
                if (
                    len(member.parts) == 3
                    and member.parts[0] == "lib"
                    and member.name == RUNTIME_LIBRARY
                    and not entry.is_dir()
                ):
                    abis.add(member.parts[1])
            return abis
    except (BadZipFile, OSError) as error:
        raise ValueError("could not inspect APK ZIP") from error


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("apk", type=Path)
    mode = parser.add_mutually_exclusive_group(required=True)
    mode.add_argument(
        "--require",
        action="store_true",
        help=f"require {RUNTIME_LIBRARY} for exactly {', '.join(EVIDENCE_ABIS)}",
    )
    mode.add_argument(
        "--forbid",
        action="store_true",
        help=f"reject any {RUNTIME_LIBRARY} in the APK",
    )
    args = parser.parse_args(argv)
    try:
        abis = runtime_library_abis(args.apk)
        if args.require and abis != set(EVIDENCE_ABIS):
            raise ValueError(
                f"expected {RUNTIME_LIBRARY} for {', '.join(EVIDENCE_ABIS)}, "
                f"found {', '.join(sorted(abis)) or 'none'}"
            )
        if args.forbid and abis:
            raise ValueError(
                f"{RUNTIME_LIBRARY} present for {', '.join(sorted(abis))}"
            )
    except (OSError, ValueError) as error:
        print(f"FAIL {args.apk.name}: {error}", file=sys.stderr)
        return 1
    if args.require:
        print(
            f"Verified {RUNTIME_LIBRARY} in {args.apk.name} "
            f"for {', '.join(EVIDENCE_ABIS)}"
        )
    else:
        print(f"Verified no {RUNTIME_LIBRARY} in {args.apk.name}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
