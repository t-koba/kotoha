#!/usr/bin/env python3
"""Remove only unidentifiable ad-hoc signatures before unsigned evidence packaging."""

from __future__ import annotations

import argparse
from pathlib import Path
import subprocess
import sys

from tools.check_unsigned_apple_bundle import (
    check_unsigned,
    code_objects,
    inspect_signature,
    validate_bundle,
)


def strip_adhoc_signatures(bundle: Path) -> int:
    """Remove signatures only when codesign proves they are ad hoc and identity-free."""
    validate_bundle(bundle)
    removed = 0
    for code in code_objects(bundle):
        details = inspect_signature(code)
        if details is None:
            continue
        if details.get("Signature") != ("adhoc",):
            rejection = "signature is not explicitly ad hoc"
        elif details.get("TeamIdentifier") != ("not set",):
            rejection = "team identity is not explicitly absent"
        elif details.get("Authority"):
            rejection = "authority metadata is present"
        else:
            rejection = None
        if rejection is not None:
            relative = code.relative_to(bundle.parent)
            raise ValueError(f"refusing to remove signature ({rejection}): {relative}")
        result = subprocess.run(
            ["/usr/bin/codesign", "--remove-signature", str(code)],
            stdout=subprocess.PIPE,
            stderr=subprocess.STDOUT,
            text=True,
            check=False,
        )
        if result.returncode != 0:
            relative = code.relative_to(bundle.parent)
            raise ValueError(f"could not remove ad-hoc signature: {relative}")
        if inspect_signature(code) is not None:
            relative = code.relative_to(bundle.parent)
            raise ValueError(f"ad-hoc signature remains after removal: {relative}")
        removed += 1
    check_unsigned(bundle)
    return removed


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("bundle", type=Path)
    args = parser.parse_args()
    try:
        removed = strip_adhoc_signatures(args.bundle)
    except (OSError, ValueError) as error:
        print(f"Ad-hoc Apple signature cleanup failed: {error}", file=sys.stderr)
        return 1
    print(f"Removed {removed} ad-hoc signature(s); all Apple code is unsigned")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
