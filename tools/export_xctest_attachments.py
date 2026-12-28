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

    payloads: dict[str, bytes] = {}
    selected_test: str | None = None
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
            if (kind in payloads or not isinstance(test_id, str) or not test_id.strip()
                    or selected_test not in (None, test_id)):
                raise ValueError("XCTest failure attachment is ambiguous")
            filename = attachment.get("exportedFileName")
            if not isinstance(filename, str) or not filename or Path(filename).name != filename:
                raise ValueError("XCTest attachment filename is invalid")
            payload = (raw_dir / filename).read_bytes()
            if kind == "XCTest accessibility hierarchy":
                payload.decode("utf-8")
            elif not payload.startswith(b"\x89PNG\r\n\x1a\n"):
                raise ValueError("XCTest application-window attachment is not PNG")
            payloads[kind] = payload
            selected_test = test_id

    if set(payloads) != set(EXPECTED):
        raise ValueError("Required XCTest failure attachments are missing")
    output_dir.mkdir(parents=True, exist_ok=True)
    for kind, (filename, _) in EXPECTED.items():
        (output_dir / filename).write_bytes(payloads[kind])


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
