"""Capture sanitized Android CI stage outcomes."""
try:
    from tools.ci_summary import main
except ImportError:
    from ci_summary import main

STAGES = (
    "checkout",
    "flutter_setup",
    "java_setup",
    "gradle_dependency_cache_restore",
    "gradle_wrapper_cache_restore",
    "dependencies",
    "build",
    "gradle_dependency_cache_save",
    "gradle_dependency_cache_partial_save",
    "gradle_wrapper_cache_save",
    "gradle_wrapper_cache_partial_save",
    "emulator_boot",
    "existing_instrumentation",
    "draft_force_stop",
    "draft_restore_instrumentation",
    "protected_key_instrumentation",
    "draft_cipher_instrumentation",
    "draft_store_integration",
    "emulator_stop_step",
)


if __name__ == "__main__":
    raise SystemExit(main(
        stages=STAGES,
        stage_prefix="KOTOHA_ANDROID_STAGE_",
        job_status_env="KOTOHA_ANDROID_JOB_STATUS",
    ))
