"""Capture sanitized iOS CI stage outcomes."""
try:
    from tools.ci_summary import main
except ImportError:
    from ci_summary import main

STAGES = (
    "checkout",
    "flutter_setup",
    "dependencies",
    "debug_build",
    "native_tests",
)


if __name__ == "__main__":
    raise SystemExit(main(
        stages=STAGES,
        stage_prefix="KOTOHA_IOS_STAGE_",
        job_status_env="KOTOHA_IOS_JOB_STATUS",
    ))
