"""Capture sanitized Flutter CI stage outcomes."""
try:
    from tools.ci_summary import main
except ImportError:
    from ci_summary import main

STAGES = (
    "checkout",
    "flutter_setup",
    "dependencies",
    "format",
    "analyze",
    "profile_watchdog_test",
    "linux_portal_summary_tests",
    "ci_summary_tests",
    "flutter_tests",
    "replace_all_budget",
    "model_verification_config",
)


if __name__ == "__main__":
    raise SystemExit(main(
        stages=STAGES,
        stage_prefix="KOTOHA_FLUTTER_STAGE_",
        job_status_env="KOTOHA_FLUTTER_JOB_STATUS",
    ))
