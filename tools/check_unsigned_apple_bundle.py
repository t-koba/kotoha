#!/usr/bin/env python3
"""Fail if an Apple app bundle or nested executable code has a signature."""

from __future__ import annotations

import argparse
import os
from pathlib import Path
import subprocess
import sys

CODE_SUFFIXES = {".app", ".framework", ".bundle", ".xpc", ".appex", ".dylib"}
DETAIL_KEYS = (
    "Identifier",
    "Format",
    "Signature",
    "Signature size",
    "Authority",
    "TeamIdentifier",
)


def code_objects(bundle: Path) -> list[Path]:
    objects = {bundle}
    for path in bundle.rglob("*"):
        if path.is_dir() and path.suffix in CODE_SUFFIXES:
            objects.add(path)
        elif path.is_file() and (path.suffix in CODE_SUFFIXES or os.access(path, os.X_OK)):
            objects.add(path)
    return sorted(objects, key=lambda path: str(path))


def validate_bundle(bundle: Path) -> None:
    if not bundle.is_dir() or bundle.suffix != ".app":
        raise ValueError("expected an Apple .app bundle")


def inspect_signature(code: Path) -> dict[str, tuple[str, ...]] | None:
    """Return safe codesign metadata, None for known unsigned code, or fail closed."""
    result = subprocess.run(
        ["/usr/bin/codesign", "--display", "--verbose=2", str(code)],
        stdout=subprocess.PIPE,
        stderr=subprocess.STDOUT,
        text=True,
        check=False,
    )
    output = result.stdout or ""
    if result.returncode != 0:
        if "code object is not signed at all" in output.lower():
            return None
        raise ValueError(f"could not establish signature state: {code.name}")
    values: dict[str, list[str]] = {}
    for line in output.splitlines():
        key, separator, value = line.partition("=")
        if separator and key in DETAIL_KEYS:
            values.setdefault(key, []).append(value)
    return {key: tuple(items) for key, items in values.items()}


def format_signature_details(details: dict[str, tuple[str, ...]]) -> str:
    return "\n".join(
        f"{key}={value}"
        for key in DETAIL_KEYS
        for value in details.get(key, ())
    )


def check_unsigned(bundle: Path) -> None:
    validate_bundle(bundle)
    for code in code_objects(bundle):
        details = inspect_signature(code)
        if details is not None:
            relative = code.relative_to(bundle.parent)
            message = f"unexpected code signature found: {relative}"
            formatted = format_signature_details(details)
            if formatted:
                message += f"\n{formatted}"
            raise ValueError(message)


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("bundle", type=Path)
    args = parser.parse_args()
    try:
        check_unsigned(args.bundle)
    except (OSError, ValueError) as error:
        print(f"Unsigned Apple artifact check failed: {error}", file=sys.stderr)
        return 1
    print(f"Verified no code signatures in {args.bundle.name} or nested code")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
