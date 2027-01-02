"""Capture sanitized Windows CI stage outcomes."""
try:
    from tools.ci_summary import main
except ImportError:
    from ci_summary import main

STAGES = (
    "checkout",
    "unzip_install",
    "flutter_setup",
    "enable_desktop",
    "dependencies",
    "dpapi_test",
    "key_initializer_test",
    "draft_and_backup_crypto_test",
    "draft_file_backend_test",
    "text_export_test",
    "disk_read_decode_profile",
    "import_summary_test",
    "debug_build",
    "image_text_test",
    "release_build",
    "import_capture",
    "import_upload",
    "runtime_provider_capture",
    "runtime_provider_upload",
    "package",
    "transfer",
)


if __name__ == "__main__":
    raise SystemExit(main(
        stages=STAGES,
        stage_prefix="KOTOHA_WINDOWS_STAGE_",
        job_status_env="KOTOHA_WINDOWS_JOB_STATUS",
    ))
