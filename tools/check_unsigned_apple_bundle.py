#!/usr/bin/env python3
"""Fail if an Apple app bundle or nested executable code has a signature."""

from __future__ import annotations

import argparse
import os
from pathlib import Path
import subprocess
import sys

CODE_SUFFIXES = {".app", ".framework", ".bundle", ".xpc", ".appex", ".dylib"}


def code_objects(bundle: Path) -> list[Path]:
    objects = {bundle}
    for path in bundle.rglob("*"):
        if path.is_dir() and path.suffix in CODE_SUFFIXES:
            objects.add(path)
        elif path.is_file() and (path.suffix in CODE_SUFFIXES or os.access(path, os.X_OK)):
            objects.add(path)
    return sorted(objects, key=lambda path: str(path))


def check_unsigned(bundle: Path) -> None:
    if not bundle.is_dir() or bundle.suffix != ".app":
        raise ValueError("expected an Apple .app bundle")
    for code in code_objects(bundle):
        result = subprocess.run(
            ["/usr/bin/codesign", "--display", "--verbose=2", str(code)],
            stdout=subprocess.PIPE,
            stderr=subprocess.STDOUT,
            text=True,
            check=False,
        )
        relative = code.relative_to(bundle.parent)
        output = result.stdout or ""
        if result.returncode == 0:
            detail_prefixes = (
                "Identifier=",
                "Format=",
                "Signature=",
                "Signature size=",
                "Authority=",
                "TeamIdentifier=",
            )
            details = "\n".join(
                line for line in output.splitlines() if line.startswith(detail_prefixes)
            )
            message = f"unexpected code signature found: {relative}"
            if details:
                message += f"\n{details}"
            raise ValueError(message)
        if "code object is not signed at all" not in output.lower():
            raise ValueError(f"could not establish signature state: {relative}")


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
