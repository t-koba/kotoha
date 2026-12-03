"""Write run identity and stage outcomes for the Windows native engine probe."""
from tools.ci_summary import main

STAGES = (
    "checkout",
    "validation",
    "configure",
    "build",
    "fixture_acquisition",
    "smoke",
    "fixture_cleanup",
    "compiler_reads",
    "windows_simd",
    "linkage",
    "runtime_providers",
    "probe_upload",
)


if __name__ == "__main__":
    raise SystemExit(main(
        stages=STAGES,
        stage_prefix="KOTOHA_WINDOWS_PROBE_STAGE_",
        job_status_env="KOTOHA_WINDOWS_PROBE_JOB_STATUS",
    ))
