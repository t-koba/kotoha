"""Protect the hosted probe's bounded, metadata-only artifact policy."""
from pathlib import Path
import re
import unittest


ROOT = Path(__file__).resolve().parents[2]


class WorkflowRetentionTests(unittest.TestCase):
    def test_hy_mt3_registers_via_offline_push_and_runs_the_probe_only_on_dispatch(self):
        workflow = (ROOT / '.github/workflows/hy-mt3-vocab.yml').read_text(encoding='utf-8')
        header, _, jobs = workflow.partition('\njobs:\n')
        self.assertIn('on:\n  push:\n    branches: [mizu]\n    paths:\n'
                      '      - .github/workflows/hy-mt3-vocab.yml\n'
                      '      - tools/engine_probe/**\n  workflow_dispatch:\n', header)
        self.assertIn('permissions:\n  contents: read', header)
        offline, separator, hy_mt3_job = jobs.partition('  hy-mt3-template:\n')
        self.assertTrue(separator)
        self.assertTrue(offline.startswith('  offline-tests:\n'
                                           '    name: Run offline framing tests\n'))
        self.assertIn('python3 -m unittest test_hy_mt3_audit test_workflow_retention', offline)
        self.assertNotRegex(offline, r'curl|pip |cmake|upload-artifact|actions/cache|HY_MT3')
        self.assertTrue(hy_mt3_job.startswith("    name: Check literal framing\n"
                                              "    if: github.event_name == 'workflow_dispatch'\n"))
        self.assertNotRegex(hy_mt3_job, r'inputs\.|permissions:|(?m:^    if: (?!github\.event_name == .workflow_dispatch.))')
        self.assertIn('persist-credentials: false', hy_mt3_job)
        self.assertIn('-DHY_MT3_VOCAB=ON', hy_mt3_job)
        self.assertIn('--target hy-mt3-vocab', hy_mt3_job)
        self.assertIn('hy_mt3_audit.py "$RUNNER_TEMP/hy-build/bin/hy-mt3-vocab"', hy_mt3_job)
        self.assertNotRegex(hy_mt3_job, 'upload-artifact|actions/cache')

    def test_probe_artifacts_allowlist_metadata_without_retaining_raw_logs_or_maps(self):
        workflow = (ROOT / '.github/workflows/engine-probe.yml').read_text(encoding='utf-8')
        self.assertIn("ENGINE_BUILD_MEMBER_QUERY_SECONDS: '30'", workflow)
        self.assertRegex(workflow, r'(?m)^  workflow_dispatch:\n    inputs:\n      run_model_smoke:\n'
                         r'        description: .+\n        required: false\n'
                         r'        default: false\n        type: boolean$')
        windows_job = workflow.partition('  windows-cpu:')[2].partition('  android-cpu:')[0]
        self.assertIn("if: github.event_name != 'workflow_dispatch' || inputs.run_model_smoke", windows_job)
        self.assertNotRegex(workflow, 'hy-mt3-template|hy_mt3_audit|HY_MT3_VOCAB|hy-mt3-vocab')
        self.assertIn('per map, compiler input, archive, or evidence file', workflow)
        paths = re.findall(r'(?m)^ {10}path: \|\n((?: {12}[^\n]*\n)+)', workflow)
        self.assertEqual(len(paths), 2)
        entries = [line.strip() for block in paths for line in block.splitlines() if line.strip()]
        [audit_entry] = [entry for entry in entries if 'linker-contribution-audit' in entry]
        self.assertEqual(audit_entry, 'build/engine-probe-android/linker-contribution-audit.json')
        self.assertIn('build/engine-probe-android/android-build-member-sources.json', entries)
        self.assertIn('build/engine-probe-android/android-simd.json', entries)
        self.assertIn('build/engine-probe-android/thin-selftest.json', entries)
        self.assertIn('build/engine-probe-android/validated-linker-map/llama-simple.map.sha256.json', entries)
        self.assertIn('build/engine-probe-android/validated-linker-map/llama-simple.map.archives.json', entries)
        self.assertIn('build/engine-probe-android/validated-linker-map/llama-simple.map.contributions.json', entries)
        self.assertIn('build/engine-probe-android/_deps/llama_cpp-build/ggml/src/ggml-version.h', entries)
        self.assertIn('build/engine-probe/failure-*.json', entries)
        self.assertIn('build/engine-probe-android/failure-*.json', entries)
        self.assertFalse(any(entry.endswith(('.log', '.map', '.tlog.txt')) for entry in entries))
        self.assertFalse(any('CMakeConfigureLog' in entry or '.ninja_log' in entry or
                             '.ninja_deps' in entry or 'compile_commands' in entry
                             for entry in entries))
        self.assertNotIn('Tee-Object', workflow)
        for stage in ('build', 'fixture_acquisition', 'smoke'):
            self.assertIn('--stage ' + stage, workflow)
        self.assertIn('safe_command.py', workflow)
        for block, build in zip(paths, ('engine-probe', 'engine-probe-android')):
            self.assertIn(f'build/{build}/ggml-configure-revision.json', block.split())
        self.assertRegex(workflow, r'capture_configure_revision\.py --output '
                         r'build/engine-probe/ggml-configure-revision\.json --failure-output '
                         r'build/engine-probe/failure-cmake-configure\.json '
                         r'--max-output-bytes \$env:ENGINE_DIAGNOSTIC_SCAN_BYTES -- cmake -S ')

        android_job = workflow.partition('  android-cpu:')[2]
        self.assertIn("ENGINE_RUN_MODEL_SMOKE: ${{ github.event_name == 'push' || inputs.run_model_smoke }}",
                      android_job)
        android = (ROOT / 'tools/engine_probe/android_ci.sh').read_text(encoding='utf-8')
        self.assertLess(android.index('stage=\"thin archive self-test\"'),
                        android.index('stage=configure\n'))
        self.assertIn('run_diagnostic thin_selftest thin_selftest', android)
        self.assertIn('--output \"$build/thin-selftest.json\"', android)
        self.assertNotIn('tail -c', android)
        self.assertNotRegex(android, r'(?m)^\s*cat\s+')
        self.assertIn('"$build/validated-linker-map/llama-simple.map"', android)
        self.assertIn('unsafe diagnostic withheld.', android)
        self.assertIn('run_diagnostic', android)
        configure = android.partition('stage=configure\n')[2].partition('stage=build\n')[0]
        self.assertIn('python3 tools/engine_probe/capture_configure_revision.py', configure)
        self.assertIn('--output "$build/ggml-configure-revision.json"', configure)
        self.assertIn('--failure-output "$build/failure-cmake-configure.json"', configure)
        self.assertIn('--max-output-bytes "$ENGINE_DIAGNOSTIC_SCAN_BYTES" -- cmake -S', configure)
        build = android.partition('stage=build\n')[2].partition('stage="linker map validation"')[0]
        self.assertIn('run_diagnostic android_simd_capture android_simd', build)
        self.assertIn('--output "$build/android-simd.json"', build)
        self.assertIn('--failure-output "$build/failure-android_simd-reason.json" || '
                      'simd_capture_status=$?', build)
        simd = android.index('run_diagnostic android_simd_capture android_simd')
        members = android.index('run_diagnostic ninja_evidence')
        identity = android.index('stage="executable and tool identity"')
        simd_gate = android.index('if [[ "$simd_capture_status" != 0 ]]')
        fixture = android.index('stage="fixture acquisition"')
        self.assertIn('simd_capture_status=0', android)
        self.assertIn('|| simd_capture_status=$?', android[simd:members])
        self.assertLess(simd, members)
        self.assertLess(members, identity)
        self.assertLess(identity, simd_gate)
        evidence_only_gate = android.index("if [[ \"$ENGINE_RUN_MODEL_SMOKE\" != 'true' ]]")
        for status in ('capture_status', 'patch_capture_status', 'member_capture_status'):
            failure_gate = f'if [[ "${status}" != 0 ]]; then exit "${status}"; fi'
            self.assertIn(failure_gate, android)
            self.assertLess(android.index(failure_gate), evidence_only_gate)
        self.assertIn('ENGINE_RUN_MODEL_SMOKE', android)
        self.assertIn("invalid model-smoke opt-in", android)
        self.assertLess(simd_gate, evidence_only_gate)
        self.assertLess(evidence_only_gate, fixture)
        self.assertLess(evidence_only_gate, android.index('run_diagnostic fixture_acquisition'))
        self.assertLess(evidence_only_gate, android.index('run_diagnostic smoke'))

    def test_android_audits_link_inputs_before_capturing_ndk_members(self):
        android = (ROOT / 'tools/engine_probe/android_ci.sh').read_text(encoding='utf-8')
        query = android.index('ninja -C "$build" -t query bin/llama-simple > "$build/link-inputs.txt"')
        audit = android.index('audit_summary=$(python3 tools/engine_probe/linker_contribution_audit.py')
        capture = android.index('capture_member_archive libc++_static.a')
        self.assertLess(query, audit)
        self.assertLess(audit, capture)
        self.assertIn('--max-bytes "$ENGINE_LINKER_MAP_MAX_BYTES")', android[audit:capture])
        member_capture = android.index('run_diagnostic ninja_evidence')
        linkage = android.index('stage="ELF linkage capture"')
        self.assertIn('--query-timeout-seconds "$ENGINE_BUILD_MEMBER_QUERY_SECONDS"',
                      android[member_capture:linkage])
        self.assertIn('> "$build/linker-contribution-audit.json"', android[audit:capture])


if __name__ == '__main__':
    unittest.main()
