#!/usr/bin/env python3
"""Check an Android APK for the Kotoha local translation runtime shared library."""

from __future__ import annotations

import argparse
import subprocess
import sys
from pathlib import Path, PurePosixPath
from zipfile import BadZipFile, ZipFile

RUNTIME_LIBRARY = "libkotoha_android_runtime.so"
SUPPORTED_ABIS = ("arm64-v8a", "x86_64")


def runtime_library_abis(path: Path) -> set[str]:
    """Return the ABIs whose lib/ directory contains the translation runtime."""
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


def check_manual_workspace_baseline(path: Path, apkanalyzer: Path) -> int:
    """Require a sub-35 manifest minSdk and the retained ARMv7 Flutter runtime."""
    if not apkanalyzer.is_file():
        raise ValueError("Android SDK apkanalyzer is unavailable")
    try:
        result = subprocess.run(
            [str(apkanalyzer), "manifest", "min-sdk", str(path)],
            check=False,
            capture_output=True,
            text=True,
        )
    except OSError as error:
        raise ValueError("could not inspect APK minSdk") from error
    if result.returncode != 0:
        raise ValueError("could not inspect APK minSdk")
    try:
        min_sdk = int(result.stdout.strip())
    except ValueError as error:
        raise ValueError("APK minSdk is invalid") from error
    if min_sdk < 1 or min_sdk >= 35:
        raise ValueError("APK minSdk must remain below the API-35 translation gate")

    try:
        with ZipFile(path) as archive:
            members = {
                entry.filename for entry in archive.infolist() if not entry.is_dir()
            }
    except (BadZipFile, OSError) as error:
        raise ValueError("could not inspect APK ZIP") from error
    if "lib/armeabi-v7a/libflutter.so" not in members:
        raise ValueError("manual-workspace ARMv7 Flutter library is missing")
    if f"lib/armeabi-v7a/{RUNTIME_LIBRARY}" in members:
        raise ValueError("translation runtime must not target the ARMv7 baseline")
    return min_sdk


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("apk", type=Path)
    parser.add_argument(
        "--require",
        action="store_true",
        required=True,
        help=f"require {RUNTIME_LIBRARY} for exactly {', '.join(SUPPORTED_ABIS)}",
    )
    parser.add_argument(
        "--check-manual-baseline",
        action="store_true",
        help="also require a sub-35 manifest minSdk and the ARMv7 Flutter library",
    )
    parser.add_argument("--apkanalyzer", type=Path)
    args = parser.parse_args(argv)
    try:
        abis = runtime_library_abis(args.apk)
        if abis != set(SUPPORTED_ABIS):
            raise ValueError(
                f"expected {RUNTIME_LIBRARY} for {', '.join(SUPPORTED_ABIS)}, "
                f"found {', '.join(sorted(abis)) or 'none'}"
            )
        if args.check_manual_baseline:
            if args.apkanalyzer is None:
                raise ValueError(
                    "--apkanalyzer is required for the manual baseline check"
                )
            min_sdk = check_manual_workspace_baseline(args.apk, args.apkanalyzer)
        else:
            min_sdk = None
    except (OSError, ValueError) as error:
        print(f"FAIL {args.apk.name}: {error}", file=sys.stderr)
        return 1
    print(
        f"Verified {RUNTIME_LIBRARY} in {args.apk.name} "
        f"for {', '.join(SUPPORTED_ABIS)}"
    )
    if min_sdk is not None:
        print(
            f"Verified manual-workspace APK baseline: minSdk {min_sdk}, "
            "ARMv7 Flutter present"
        )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
