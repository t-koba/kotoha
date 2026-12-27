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
from typing import TypeVar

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
    UNEXPECTED_SIGNATURE = "unexpected_signature"
    NOT_EXPLICITLY_ADHOC = "not_explicitly_adhoc"
    TEAM_NOT_EXPLICITLY_ABSENT = "team_not_explicitly_absent"
    AUTHORITY_PRESENT = "authority_present"
    REMOVAL_FAILED = "removal_failed"
    SIGNATURE_REMAINS = "signature_remains"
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


CheckResult = TypeVar("CheckResult", int, None)
MAX_REPORTED_COUNT = 2**31 - 1


def run_with_diagnostics(
    check: Callable[[Path], CheckResult], bundle: Path, destination: Path | None
) -> CheckResult:
    """Record only fixed codes, redacted rejection states, or a capped cleanup count."""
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
        if result is not None:
            report["removed"] = min(max(result, 0), MAX_REPORTED_COUNT)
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


def check_unsigned(bundle: Path, *, allow_adhoc_signatures: bool = False) -> None:
    """Require unsigned code, optionally allowing only identity-free ad-hoc signatures."""
    validate_bundle(bundle)
    for code in code_objects(bundle):
        details = inspect_signature(code)
        if details is None:
            continue
        if (
            allow_adhoc_signatures
            and details.get("Signature") == ("adhoc",)
            and details.get("TeamIdentifier") == ("not set",)
            and not details.get("Authority")
        ):
            continue
        role = component_role(code)
        states = safe_signature_states(details)
        raise SignatureFailure(
            FailureCategory.UNEXPECTED_SIGNATURE,
            f"code signature is not unsigned or confirmed identity-free ad hoc "
            f"(component_role={role})",
            signature_states=states,
            component_role=role,
        )


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("bundle", type=Path)
    parser.add_argument(
        "--allow-adhoc-signatures",
        action="store_true",
        help="accept only explicit ad-hoc signatures with no authority or team identity",
    )
    parser.add_argument("--diagnostics", type=Path, help="write a redacted JSON result")
    args = parser.parse_args()
    def check(bundle: Path) -> None:
        check_unsigned(bundle, allow_adhoc_signatures=args.allow_adhoc_signatures)

    try:
        run_with_diagnostics(check, args.bundle, args.diagnostics)
    except (OSError, ValueError) as error:
        print(f"Unsigned Apple artifact check failed: {error}", file=sys.stderr)
        return 1
    print(f"Verified no publisher signature in {args.bundle.name} or nested code")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
