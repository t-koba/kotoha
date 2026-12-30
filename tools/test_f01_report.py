import unittest

from tools.f01_report import DIRECTIONS, MODEL_ID, MODEL_SHA256, validate_report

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


def assessed(direction_id, outcomes=None):
    outcomes = outcomes or ["preserved"] * len(CATEGORIES)
    source, target = DIRECTIONS[direction_id]
    cases = [
        {"id": f"{direction_id}-{case_id}", "category": category,
         "meaning_status": status, "form_status": "not_requested"}
        for (category, case_id), status in zip(CATEGORIES.items(), outcomes, strict=True)
    ]
    return {"id": direction_id, "source_language": source, "target_language": target,
            "assessment_status": "assessed", "form_status": "not_requested",
            "case_count": len(cases), "preserved_count": outcomes.count("preserved"),
            "reversed_count": outcomes.count("reversed"),
            "incomplete_count": len(outcomes) - outcomes.count("preserved")
            - outcomes.count("reversed"), "cases": cases}


def unassessed(direction_id, reason):
    source, target = DIRECTIONS[direction_id]
    return {"id": direction_id, "source_language": source, "target_language": target,
            "assessment_status": "not_assessed", "form_status": "not_requested",
            "reason_code": reason}


def report(directions, unassessed_directions):
    return {"schema_version": 4, "vector_id": "f01-meaning-v3", "model_id": MODEL_ID,
            "model_sha256": MODEL_SHA256, "directions": directions,
            "unassessed_directions": unassessed_directions}


class F01ReportTest(unittest.TestCase):
    def test_complete_and_partial_reports(self):
        validate_report(report([assessed(direction_id) for direction_id in DIRECTIONS], []))
        validate_report(report(
            [assessed("en-ja")],
            [unassessed("ja-en", "inference_failed"),
             unassessed("en-gu", "inference_not_attempted"),
             unassessed("en-ml", "inference_not_attempted")],
        ))
        validate_report(report(
            [assessed("en-ja"), assessed("ja-en")],
            [unassessed("en-gu", "route_not_configured"),
             unassessed("en-ml", "route_not_configured")],
        ))

    def test_case_outcomes_do_not_create_a_direction_verdict(self):
        outcomes = ["preserved"] * 6 + ["reversed", "omitted_or_unmatched"]
        validate_report(report(
            [assessed("en-ja", outcomes)],
            [unassessed("ja-en", "inference_failed"),
             unassessed("en-gu", "inference_not_attempted"),
             unassessed("en-ml", "inference_not_attempted")],
        ))

    def test_independent_failures_do_not_hide_later_directions(self):
        validate_report(report(
            [assessed("en-ja"), assessed("en-gu")],
            [unassessed("ja-en", "inference_failed"),
             unassessed("en-ml", "inference_failed")],
        ))

    def test_rejects_missing_coverage_text_legacy_schema_and_invalid_stop_order(self):
        with self.assertRaises(ValueError):
            validate_report(report([assessed("en-ja")], []))
        with_text = report([assessed(direction_id) for direction_id in DIRECTIONS], [])
        with_text["directions"][0]["output"] = "unexpected generated text"
        with self.assertRaises(ValueError):
            validate_report(with_text)
        legacy = report([assessed(direction_id) for direction_id in DIRECTIONS], [])
        legacy["schema_version"] = 3
        with self.assertRaises(ValueError):
            validate_report(legacy)
        attempted_after_stop = report(
            [assessed("en-ja"), assessed("en-gu")],
            [unassessed("ja-en", "inference_failed"),
             unassessed("en-ml", "inference_not_attempted")],
        )
        with self.assertRaises(ValueError):
            validate_report(attempted_after_stop)
        missing_failure_before_stop = report(
            [assessed("en-ja"), assessed("en-gu")],
            [unassessed("ja-en", "inference_not_attempted"),
             unassessed("en-ml", "inference_not_attempted")],
        )
        with self.assertRaises(ValueError):
            validate_report(missing_failure_before_stop)


if __name__ == "__main__":
    unittest.main()
