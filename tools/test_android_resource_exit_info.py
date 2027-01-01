import unittest

from tools.android_resource_exit_info import summarize_process_exit


class AndroidResourceExitInfoTest(unittest.TestCase):
    def test_classifies_platform_native_crash_without_copying_description(self):
        output = (
            "Historical Process Exit for uid=10091\n"
            "ApplicationExitInfo #0: timestamp=2027-01-01 01:00:00.000 "
            "pid=31415 realUid=10091 process=org.kotoha.app "
            "reason=5 (APP CRASH(NATIVE)) status=11 "
            "description=private text must not be returned state=empty\n"
        )
        self.assertEqual("native_crash", summarize_process_exit(output, 31415))

    def test_classifies_platform_java_crash_with_nested_parentheses(self):
        output = (
            "ApplicationExitInfo #0: pid=31415 process=org.kotoha.app "
            "reason=4 (APP CRASH(EXCEPTION)) description=ignored\n"
        )
        self.assertEqual("java_crash", summarize_process_exit(output, 31415))

    def test_selects_matching_pid_from_newest_first_records(self):
        output = (
            "ApplicationExitInfo #0: timestamp=2027-01-01 01:02:00.000 "
            "pid=27182 process=org.kotoha.app reason=3 (LOW_MEMORY)\n"
            "ApplicationExitInfo #1: timestamp=2027-01-01 01:00:00.000 "
            "pid=31415 process=org.kotoha.app reason=5 (APP CRASH(NATIVE))\n"
        )
        self.assertEqual("native_crash", summarize_process_exit(output, 31415))
        self.assertEqual("low_memory", summarize_process_exit(output, 27182))

    def test_maps_only_known_reason_codes(self):
        output = (
            "ApplicationExitInfo #0: pid=31415 "
            "reason=9 (EXCESSIVE RESOURCE USAGE) description=ignored\n"
        )
        self.assertEqual("resource_limit", summarize_process_exit(output, 31415))
        self.assertEqual(
            "resource_limit",
            summarize_process_exit(
                "ApplicationExitInfo #0: pid=31415 reason=17 (MEMORY_LIMITER)\n",
                31415,
            ),
        )
        self.assertEqual(
            "unknown",
            summarize_process_exit(
                "ApplicationExitInfo #0: pid=31415 reason=77 (NEW REASON)\n", 31415
            ),
        )

    def test_mismatched_or_malformed_records_are_unknown(self):
        self.assertEqual(
            "unknown",
            summarize_process_exit(
                "ApplicationExitInfo #0: pid=7 reason=5 (APP CRASH(NATIVE))\n", 31415
            ),
        )
        self.assertEqual(
            "unknown",
            summarize_process_exit("ApplicationExitInfo #0: pid=31415\n", 31415),
        )

    def test_rejects_invalid_or_unbounded_input(self):
        self.assertEqual("unknown", summarize_process_exit("", 0))
        self.assertEqual("unknown", summarize_process_exit("", True))
        self.assertEqual("unknown", summarize_process_exit("x" * (128 * 1024 + 1), 31415))


if __name__ == "__main__":
    unittest.main()
