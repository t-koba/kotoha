"""Capture sanitized iOS XCUI CI stage outcomes."""
try:
    from tools.ci_summary import main
except ImportError:
    from ci_summary import main

STAGES = (
    "checkout",
    "flutter_setup",
    "dependencies",
    "debug_build",
    "xcui_runtime",
)


if __name__ == "__main__":
    raise SystemExit(main(
        stages=STAGES,
        stage_prefix="KOTOHA_IOS_XCUI_STAGE_",
        job_status_env="KOTOHA_IOS_XCUI_JOB_STATUS",
    ))
