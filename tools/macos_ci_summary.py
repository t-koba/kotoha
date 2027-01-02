"""Capture sanitized macOS CI stage outcomes."""
try:
    from tools.ci_summary import main
except ImportError:
    from ci_summary import main

STAGES = (
    "checkout",
    "flutter_setup",
    "enable_macos",
    "dependencies",
    "draft_storage_tests",
    "profile_decode",
    "profile_editor",
    "validation_build",
    "native_vision_tests",
    "native_export_compile",
    "native_export_ui_test",
    "native_cancel",
    "native_keychain_test",
)


if __name__ == "__main__":
    raise SystemExit(main(
        stages=STAGES,
        stage_prefix="KOTOHA_MACOS_STAGE_",
        job_status_env="KOTOHA_MACOS_JOB_STATUS",
    ))
