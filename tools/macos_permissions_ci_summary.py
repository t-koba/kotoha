"""Capture sanitized macOS permissions CI stage outcomes."""
try:
    from tools.ci_summary import main
except ImportError:
    from ci_summary import main

STAGES = (
    "checkout",
    "flutter_setup",
    "enable_macos",
    "dependencies",
    "arch",
    "permissions_test",
    "backup_primitives_test",
)


if __name__ == "__main__":
    raise SystemExit(main(
        stages=STAGES,
        stage_prefix="KOTOHA_MACOS_PERMISSIONS_STAGE_",
        job_status_env="KOTOHA_MACOS_PERMISSIONS_JOB_STATUS",
    ))
