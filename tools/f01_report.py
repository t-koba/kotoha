"""Validate the text-free per-direction F01 evidence report."""

from __future__ import annotations

import json
import sys
from pathlib import Path
from typing import Any

MODEL_ID = "plamo-3-translate-0.8b"
MODEL_SHA256 = "70891ec70dc7ab4205745a38307867c2881b99239f20327927633abfe4bc9ec6"
DIRECTIONS = {"en-ja": ("en", "ja"), "ja-en": ("ja", "en"), "en-gu": ("en", "gu"), "en-ml": ("en", "ml")}
CATEGORIES = {
    "quantity_unit": "quantity-unit",
    "date": "date",
    "proper_name": "proper-name",
    "negation": "negation",
    "agent_patient_roles": "roles",
    "condition": "condition",
    "comparison": "comparison",
    "prohibition": "prohibition",
}
STATUSES = {"preserved", "reversed", "omitted_or_unmatched", "missing_output"}


def _check(condition: bool) -> None:
    if not condition:
        raise ValueError("invalid F01 report")


def _keys(value: Any, expected: set[str]) -> bool:
    return type(value) is dict and set(value) == expected


def _unique_object(pairs: list[tuple[str, Any]]) -> dict[str, Any]:
    result: dict[str, Any] = {}
    for key, value in pairs:
        _check(key not in result)
        result[key] = value
    return result


def validate_report(report: Any) -> None:
    _check(
        _keys(report, {"schema_version", "vector_id", "model_id", "model_sha256", "directions", "unassessed_directions"})
        and type(report["schema_version"]) is int
        and report["schema_version"] == 4
        and report["vector_id"] == "f01-meaning-v3"
        and report["model_id"] == MODEL_ID
        and report["model_sha256"] == MODEL_SHA256
        and type(report["directions"]) is list
        and type(report["unassessed_directions"]) is list
    )

    assessed = report["directions"]
    unassessed = report["unassessed_directions"]
    for direction in assessed:
        _check(
            _keys(direction, {"id", "source_language", "target_language", "assessment_status", "form_status", "case_count", "preserved_count", "reversed_count", "incomplete_count", "cases"})
            and direction["id"] in DIRECTIONS
            and direction["assessment_status"] == "assessed"
            and (direction["source_language"], direction["target_language"]) == DIRECTIONS[direction["id"]]
            and direction["form_status"] == "not_requested"
            and type(direction["case_count"]) is int
            and direction["case_count"] == len(CATEGORIES)
            and type(direction["cases"]) is list
            and len(direction["cases"]) == len(CATEGORIES)
        )
        categories: set[str] = set()
        for case in direction["cases"]:
            _check(
                _keys(case, {"id", "category", "meaning_status", "form_status"})
                and case["category"] in CATEGORIES
                and case["category"] not in categories
                and case["id"] == direction["id"] + "-" + CATEGORIES[case["category"]]
                and case["meaning_status"] in STATUSES
                and case["form_status"] == "not_requested"
            )
            categories.add(case["category"])
        _check(categories == set(CATEGORIES))
        statuses = [case["meaning_status"] for case in direction["cases"]]
        counts = (direction["preserved_count"], direction["reversed_count"], direction["incomplete_count"])
        _check(
            all(type(count) is int for count in counts)
            and counts == (statuses.count("preserved"), statuses.count("reversed"), len(CATEGORIES) - statuses.count("preserved") - statuses.count("reversed"))
        )

    for direction in unassessed:
        _check(
            _keys(direction, {"id", "source_language", "target_language", "assessment_status", "form_status", "reason_code"})
            and direction["id"] in DIRECTIONS
            and direction["assessment_status"] == "not_assessed"
            and (direction["source_language"], direction["target_language"]) == DIRECTIONS[direction["id"]]
            and direction["form_status"] == "not_requested"
            and direction["reason_code"] in {"inference_failed", "inference_not_attempted", "route_not_configured"}
        )
    assessed_ids = [direction["id"] for direction in assessed]
    unassessed_ids = [direction["id"] for direction in unassessed]
    expected = list(DIRECTIONS)
    _check(assessed_ids == [direction_id for direction_id in expected if direction_id in assessed_ids])
    _check(unassessed_ids == [direction_id for direction_id in expected if direction_id in unassessed_ids])
    _check(len(assessed_ids) + len(unassessed_ids) == len(expected))
    _check(set(assessed_ids).isdisjoint(unassessed_ids))
    _check(set(assessed_ids) | set(unassessed_ids) == set(expected))

    assessed_by_id = {direction["id"]: direction for direction in assessed}
    unassessed_by_id = {direction["id"]: direction for direction in unassessed}
    failed = False
    stopped = False
    previous_failed = False
    for direction_id in expected:
        if direction_id in assessed_by_id:
            _check(not stopped)
            previous_failed = False
            continue
        reason = unassessed_by_id[direction_id]["reason_code"]
        if reason == "inference_failed":
            _check(not stopped)
            failed = True
            previous_failed = True
        elif reason == "inference_not_attempted":
            _check(previous_failed or stopped)
            stopped = True
        # route_not_configured is a policy exclusion, not a failed direction.
    only_route_exclusions = bool(unassessed) and all(
        direction["reason_code"] == "route_not_configured" for direction in unassessed
    )
    _check(not unassessed or failed or only_route_exclusions)


def validate_file(path: str | Path) -> None:
    raw = Path(path).read_bytes()
    _check(bool(raw) and len(raw) <= 65536)
    validate_report(json.loads(raw.decode("utf-8"), object_pairs_hook=_unique_object))


def main(argv: list[str] | None = None) -> int:
    args = sys.argv[1:] if argv is None else argv
    if len(args) != 1:
        print("usage: f01_report.py REPORT.json", file=sys.stderr)
        return 2
    try:
        validate_file(args[0])
    except (OSError, UnicodeError, ValueError, TypeError):
        print("F01 report is missing or not text-free", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
