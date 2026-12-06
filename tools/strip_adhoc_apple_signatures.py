#!/usr/bin/env python3
"""Remove only unidentifiable ad-hoc signatures before unsigned evidence packaging."""

from __future__ import annotations

import argparse
from pathlib import Path
import subprocess
import sys

from tools.check_unsigned_apple_bundle import (
    FailureCategory,
    SignatureFailure,
    check_unsigned,
    code_objects,
    component_role,
    inspect_signature,
    run_with_diagnostics,
    validate_bundle,
)


def _safe_signature_states(details: dict[str, tuple[str, ...]]) -> dict[str, str]:
    """Report field states only; never expose publisher or team identity values."""
    signature = details.get("Signature")
    if signature == ("adhoc",):
        signature_state = "adhoc"
    elif signature:
        signature_state = "other"
    else:
        signature_state = "unreported"

    team_identifier = details.get("TeamIdentifier")
    if team_identifier == ("not set",):
        team_state = "explicitly_absent"
    elif team_identifier:
        team_state = "present"
    else:
        team_state = "unreported"

    return {
        "signature_field": signature_state,
        "signature_size": "reported" if details.get("Signature size") else "unreported",
        "team_identity": team_state,
        "authority_metadata": "present" if details.get("Authority") else "unreported",
    }


def strip_adhoc_signatures(bundle: Path) -> int:
    """Remove signatures only when every signed object is explicitly ad hoc and identity-free."""
    validate_bundle(bundle)
    eligible = []
    for code in code_objects(bundle):
        details = inspect_signature(code)
        if details is None:
            continue
        role = component_role(code)
        if details.get("Signature") != ("adhoc",):
            rejection = FailureCategory.NOT_EXPLICITLY_ADHOC, "signature is not explicitly ad hoc"
        elif details.get("TeamIdentifier") != ("not set",):
            rejection = FailureCategory.TEAM_NOT_EXPLICITLY_ABSENT, "team identity is not explicitly absent"
        elif details.get("Authority"):
            rejection = FailureCategory.AUTHORITY_PRESENT, "authority metadata is present"
        else:
            rejection = None
        if rejection is not None:
            states = _safe_signature_states(details)
            summary = ", ".join(f"{field}={state}" for field, state in states.items())
            category, reason = rejection
            raise SignatureFailure(
                category,
                f"refusing to remove signature ({reason}; component_role={role}; {summary})",
                signature_states=states,
                component_role=role,
            )
        eligible.append(code)

    removed = 0
    for code in eligible:
        role = component_role(code)
        result = subprocess.run(
            ["/usr/bin/codesign", "--remove-signature", str(code)],
            stdout=subprocess.PIPE,
            stderr=subprocess.STDOUT,
            text=True,
            check=False,
        )
        if result.returncode != 0:
            raise SignatureFailure(
                FailureCategory.REMOVAL_FAILED,
                f"could not remove ad-hoc signature (component_role={role})",
                component_role=role,
            )
        if inspect_signature(code) is not None:
            raise SignatureFailure(
                FailureCategory.SIGNATURE_REMAINS,
                f"ad-hoc signature remains after removal (component_role={role})",
                component_role=role,
            )
        removed += 1
    check_unsigned(bundle)
    return removed


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("bundle", type=Path)
    parser.add_argument("--diagnostics", type=Path, help="write a redacted JSON result")
    args = parser.parse_args()
    try:
        removed = run_with_diagnostics(strip_adhoc_signatures, args.bundle, args.diagnostics)
    except (OSError, ValueError) as error:
        print(f"Ad-hoc Apple signature cleanup failed: {error}", file=sys.stderr)
        return 1
    print(f"Removed {removed} ad-hoc signature(s); all Apple code is unsigned")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
