"""Protect the hosted probe's bounded, metadata-only artifact policy."""
from pathlib import Path
import re
import unittest


ROOT = Path(__file__).resolve().parents[2]


class WorkflowRetentionTests(unittest.TestCase):
    def test_probe_artifacts_allowlist_metadata_without_retaining_raw_logs_or_maps(self):
        workflow = (ROOT / '.github/workflows/engine-probe.yml').read_text(encoding='utf-8')
        paths = re.findall(r'(?m)^ {10}path: \|\n((?: {12}[^\n]*\n)+)', workflow)
        self.assertEqual(len(paths), 2)
        entries = [line.strip() for block in paths for line in block.splitlines() if line.strip()]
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
        for stage in ('configure', 'build', 'fixture_acquisition', 'smoke'):
            self.assertIn('--stage ' + stage, workflow)
        self.assertIn('safe_command.py', workflow)

        android = (ROOT / 'tools/engine_probe/android_ci.sh').read_text(encoding='utf-8')
        self.assertNotIn('tail -c', android)
        self.assertNotRegex(android, r'(?m)^\s*cat\s+')
        self.assertIn('"$build/validated-linker-map/llama-simple.map"', android)
        self.assertIn('unsafe diagnostic withheld.', android)
        self.assertIn('run_diagnostic', android)


if __name__ == '__main__':
    unittest.main()
