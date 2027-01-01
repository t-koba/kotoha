import unittest

from tools.android_resource_exit_info import summarize_process_exit


_UNKNOWN = {
    "reason": "unknown",
    "status_code": None,
    "pss_display": None,
    "rss_display": None,
}


class AndroidResourceExitInfoTest(unittest.TestCase):
    def test_summarizes_native_crash_and_rounded_last_sample_fields(self):
        output = (
            "Historical Process Exit for uid=10091\n"
            "ApplicationExitInfo #0: timestamp=2027-01-01 01:00:00.000 "
            "pid=31415 realUid=10091 process=org.kotoha.app "
            "reason=5 (APP CRASH(NATIVE)) status=11 importance=300 "
            "pss=21.3MB rss=55MB description=private status=999 pss=999MB"
            " rss=999MB state=empty\n"
        )
        self.assertEqual(
            {
                "reason": "native_crash",
                "status_code": 11,
                "pss_display": "21.3MB",
                "rss_display": "55MB",
            },
            summarize_process_exit(output, 31415),
        )

    def test_classifies_platform_java_crash_with_nested_parentheses(self):
        output = (
            "ApplicationExitInfo #0: pid=31415 process=org.kotoha.app "
            "reason=4 (APP CRASH(EXCEPTION)) description=ignored\n"
        )
        self.assertEqual(
            {**_UNKNOWN, "reason": "java_crash"},
            summarize_process_exit(output, 31415),
        )

    def test_selects_matching_pid_from_newest_first_records(self):
        output = (
            "ApplicationExitInfo #0: timestamp=2027-01-01 01:02:00.000 "
            "pid=27182 process=org.kotoha.app reason=3 (LOW_MEMORY) pss=2.0MB\n"
            "ApplicationExitInfo #1: timestamp=2027-01-01 01:00:00.000 "
            "pid=31415 process=org.kotoha.app reason=5 (APP CRASH(NATIVE)) "
            "status=-11 pss=0.00 rss=1.0KB\n"
        )
        self.assertEqual(
            {**_UNKNOWN, "reason": "native_crash", "status_code": -11,
             "pss_display": "0.00", "rss_display": "1.0KB"},
            summarize_process_exit(output, 31415),
        )
        self.assertEqual(
            {**_UNKNOWN, "reason": "low_memory", "pss_display": "2.0MB"},
            summarize_process_exit(output, 27182),
        )

    def test_maps_only_known_reason_codes(self):
        self.assertEqual(
            {**_UNKNOWN, "reason": "resource_limit"},
            summarize_process_exit(
                "ApplicationExitInfo #0: pid=31415 "
                "reason=9 (EXCESSIVE RESOURCE USAGE) description=ignored\n",
                31415,
            ),
        )
        self.assertEqual(
            {**_UNKNOWN, "reason": "resource_limit"},
            summarize_process_exit(
                "ApplicationExitInfo #0: pid=31415 reason=17 (MEMORY_LIMITER)\n",
                31415,
            ),
        )
        self.assertEqual(
            _UNKNOWN,
            summarize_process_exit(
                "ApplicationExitInfo #0: pid=31415 reason=77 (NEW REASON)\n", 31415
            ),
        )

    def test_mismatched_or_malformed_records_are_unknown(self):
        self.assertEqual(
            _UNKNOWN,
            summarize_process_exit(
                "ApplicationExitInfo #0: pid=7 reason=5 (APP CRASH(NATIVE))\n", 31415
            ),
        )
        self.assertEqual(
            _UNKNOWN,
            summarize_process_exit("ApplicationExitInfo #0: pid=31415\n", 31415),
        )
        self.assertEqual(
            _UNKNOWN,
            summarize_process_exit(
                "ApplicationExitInfo #0: process=org.kotoha.app "
                "description=pid=31415 reason=5 status=11 pss=9MB rss=10MB\n",
                31415,
            ),
        )

    def test_rejects_invalid_or_unbounded_input(self):
        self.assertEqual(_UNKNOWN, summarize_process_exit("", 0))
        self.assertEqual(_UNKNOWN, summarize_process_exit("", True))
        self.assertEqual(_UNKNOWN, summarize_process_exit("x" * (128 * 1024 + 1), 31415))


if __name__ == "__main__":
    unittest.main()
