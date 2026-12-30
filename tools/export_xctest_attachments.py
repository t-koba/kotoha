from __future__ import annotations

import json
import re
import sys
from pathlib import Path


EXPECTED = {
    "XCTest accessibility hierarchy": ("accessibility-hierarchy.txt", "txt"),
    "XCTest application window": ("application-window.png", "png"),
}
_UUID = r"[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}"


def _attachment_kind(name: object) -> str | None:
    if not isinstance(name, str):
        return None
    for kind, (_, extension) in EXPECTED.items():
        if name == kind or re.fullmatch(
            rf"{re.escape(kind)}_\d+_{_UUID}\.{extension}", name
        ):
            return kind
    return None


def export_required_attachments(raw_dir: Path, output_dir: Path) -> None:
    manifest = json.loads((raw_dir / "manifest.json").read_text(encoding="utf-8"))
    if not isinstance(manifest, list):
        raise ValueError("XCTest attachment manifest is unavailable")

    cases: dict[str, dict[str, bytes]] = {}
    for test in manifest:
        if not isinstance(test, dict):
            raise ValueError("XCTest attachment manifest is malformed")
        attachments = test.get("attachments", [])
        if not isinstance(attachments, list):
            raise ValueError("XCTest attachment manifest is malformed")
        for attachment in attachments:
            if not isinstance(attachment, dict):
                raise ValueError("XCTest attachment record is malformed")
            kind = _attachment_kind(attachment.get("suggestedHumanReadableName"))
            if kind is None:
                continue
            test_id = test.get("testIdentifier")
            if not isinstance(test_id, str) or not test_id.strip():
                raise ValueError("XCTest attachment test identifier is invalid")
            payloads = cases.setdefault(test_id, {})
            if kind in payloads:
                raise ValueError("Duplicate XCTest failure attachment")
            filename = attachment.get("exportedFileName")
            if not isinstance(filename, str) or not filename or Path(filename).name != filename:
                raise ValueError("XCTest attachment filename is invalid")
            payload = (raw_dir / filename).read_bytes()
            if kind == "XCTest accessibility hierarchy":
                payload.decode("utf-8")
            elif not payload.startswith(b"\x89PNG\r\n\x1a\n"):
                raise ValueError("XCTest application-window attachment is not PNG")
            payloads[kind] = payload

    if not cases:
        raise ValueError("Required XCTest failure attachments are missing")
    if any(set(payloads) != set(EXPECTED) for payloads in cases.values()):
        raise ValueError("Required XCTest failure attachment pair is incomplete")

    output_dir.mkdir(parents=True, exist_ok=True)
    tests = []
    for index, test_id in enumerate(sorted(cases), start=1):
        directory = f"test-{index:04d}"
        case_dir = output_dir / directory
        case_dir.mkdir()
        record = {"test_identifier": test_id}
        for kind, (filename, _) in EXPECTED.items():
            (case_dir / filename).write_bytes(cases[test_id][kind])
            record[
                "accessibility_hierarchy"
                if kind == "XCTest accessibility hierarchy"
                else "application_window"
            ] = f"{directory}/{filename}"
        tests.append(record)
    index = {"schema_version": 1, "tests": tests}
    (output_dir / "manifest.json").write_text(
        json.dumps(index, ensure_ascii=False, sort_keys=True, separators=(",", ":")) + "\n",
        encoding="utf-8",
    )


def main(argv: list[str] | None = None) -> int:
    args = sys.argv[1:] if argv is None else argv
    if len(args) != 2:
        raise SystemExit("usage: export_xctest_attachments.py RAW_DIR OUTPUT_DIR")
    try:
        export_required_attachments(Path(args[0]), Path(args[1]))
    except (OSError, ValueError) as error:
        raise SystemExit(str(error)) from error
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
