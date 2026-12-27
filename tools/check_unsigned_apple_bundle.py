#!/usr/bin/env python3
"""Verify that Apple code is unsigned, or explicitly identity-free ad hoc."""

from __future__ import annotations

import argparse
from collections.abc import Callable
from enum import Enum
import json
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


class FailureCategory(Enum):
    INVALID_BUNDLE = "invalid_bundle"
    INSPECTION_FAILED = "inspection_failed"
    NOT_EXPLICITLY_ADHOC = "not_explicitly_adhoc"
    TEAM_NOT_EXPLICITLY_ABSENT = "team_not_explicitly_absent"
    AUTHORITY_PRESENT = "authority_present"
    IO_ERROR = "io_error"
    UNEXPECTED_ERROR = "unexpected_error"


class SignatureFailure(ValueError):
    def __init__(
        self,
        category: FailureCategory,
        message: str,
        *,
        signature_states: dict[str, str] | None = None,
        component_role: str | None = None,
    ):
        super().__init__(message)
        self.category = category
        self.signature_states = signature_states
        self.component_role = component_role


def run_with_diagnostics(
    check: Callable[[Path], None], bundle: Path, destination: Path | None
) -> None:
    """Record only fixed codes and redacted rejection states."""
    if destination is None:
        return check(bundle)

    report: dict[str, str | int] = {
        "outcome": "failure", "category": FailureCategory.UNEXPECTED_ERROR.value
    }
    try:
        result = check(bundle)
    except SignatureFailure as error:
        report["category"] = error.category.value
        if error.signature_states is not None:
            report.update(error.signature_states)
        if error.component_role is not None:
            report["component_role"] = error.component_role
        raise
    except OSError:
        report["category"] = FailureCategory.IO_ERROR.value
        raise
    else:
        report = {"outcome": "success"}
        return result
    finally:
        destination.write_text(json.dumps(report, sort_keys=True) + "\n", encoding="utf-8")


def code_objects(bundle: Path) -> list[Path]:
    objects = {bundle}
    for path in bundle.rglob("*"):
        if path.is_dir() and path.suffix in CODE_SUFFIXES:
            objects.add(path)
        elif path.is_file() and (path.suffix in CODE_SUFFIXES or os.access(path, os.X_OK)):
            objects.add(path)
    return sorted(objects, key=lambda path: str(path))


def component_role(code: Path) -> str:
    """Map a code object to a fixed role without exposing its path or identity."""
    roles = {
        ".app": "app_bundle",
        ".appex": "app_extension",
        ".bundle": "plugin_bundle",
        ".dylib": "dynamic_library",
        ".framework": "framework",
        ".xpc": "xpc_service",
    }
    if code.suffix in roles:
        return roles[code.suffix]
    if code.is_file() and os.access(code, os.X_OK):
        return "executable"
    return "other_code"


def validate_bundle(bundle: Path) -> None:
    if not bundle.is_dir() or bundle.suffix != ".app":
        raise SignatureFailure(FailureCategory.INVALID_BUNDLE, "expected an Apple .app bundle")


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
        role = component_role(code)
        raise SignatureFailure(
            FailureCategory.INSPECTION_FAILED,
            f"could not establish signature state (component_role={role})",
            component_role=role,
        )
    values: dict[str, list[str]] = {}
    for line in output.splitlines():
        key, separator, value = line.partition("=")
        if separator and key in DETAIL_KEYS:
            values.setdefault(key, []).append(value)
    return {key: tuple(items) for key, items in values.items()}


def safe_signature_states(details: dict[str, tuple[str, ...]]) -> dict[str, str]:
    """Report signature field states without exposing identity values."""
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


def check_unsigned(bundle: Path) -> None:
    """Require every code object to be unsigned or identity-free ad hoc."""
    validate_bundle(bundle)
    for code in code_objects(bundle):
        details = inspect_signature(code)
        if details is None:
            continue
        if (
            details.get("Signature") == ("adhoc",)
            and details.get("TeamIdentifier") == ("not set",)
            and not details.get("Authority")
        ):
            continue
        role = component_role(code)
        states = safe_signature_states(details)
        if details.get("Signature") != ("adhoc",):
            category = FailureCategory.NOT_EXPLICITLY_ADHOC
            reason = "signature is not explicitly ad hoc"
        elif details.get("TeamIdentifier") != ("not set",):
            category = FailureCategory.TEAM_NOT_EXPLICITLY_ABSENT
            reason = "team identity is not explicitly absent"
        else:
            category = FailureCategory.AUTHORITY_PRESENT
            reason = "authority metadata is present"
        raise SignatureFailure(
            category,
            f"{reason} (component_role={role})",
            signature_states=states,
            component_role=role,
        )


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("bundle", type=Path)
    parser.add_argument("--diagnostics", type=Path, help="write a redacted JSON result")
    args = parser.parse_args()

    try:
        run_with_diagnostics(check_unsigned, args.bundle, args.diagnostics)
    except (OSError, ValueError) as error:
        print(f"Unsigned Apple artifact check failed: {error}", file=sys.stderr)
        return 1
    print(f"Verified no publisher signature in {args.bundle.name} or nested code")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
