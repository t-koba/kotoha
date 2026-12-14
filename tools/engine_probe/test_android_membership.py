"""Exercise the Android probe's membership-only arm64-v8a env gate.

Runs the env-validation block extracted verbatim from android_ci.sh so the
accepted/rejected matrix is established rather than assumed.
"""
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path


ROOT = Path(__file__).resolve().parents[2]

PINNED_IMAGE = 'system-images;android-35;default;x86_64'
PINNED_NDK = '28.2.13676358'
PINNED_TERMS = '832dd9e00a68dd83b3c3fb9f5588dad7dcf337a0db50f7d9483f310cd292e92e'


def validation_block():
    script = (ROOT / 'tools/engine_probe/android_ci.sh').read_text(encoding='utf-8')
    start = script.index("python3 - <<'PY'\n") + len("python3 - <<'PY'\n")
    end = script.index('\nPY\n', start)
    return script[start:end]


def base_env(build_root, temp_root):
    env = {
        'ENGINE_BUILD_ROOT': build_root,
        'ENGINE_TEMP_ROOT': temp_root,
        'ENGINE_BUILD_JOBS': '2',
        'ENGINE_NDK_VERSION': PINNED_NDK,
        'ENGINE_API': '35',
        'ENGINE_ABI': 'x86_64',
        'ENGINE_SYSTEM_IMAGE': PINNED_IMAGE,
        'ENGINE_EMULATOR_PORT': '5554',
        'ENGINE_BOOT_SECONDS': '180',
        'ENGINE_BOOT_POLL_SECONDS': '2',
        'ENGINE_ADB_SECONDS': '30',
        'ENGINE_PROBE_SECONDS': '180',
        'ENGINE_OUTPUT_BYTES': '8192',
        'ENGINE_TOKENS': '16',
        'ENGINE_DOWNLOAD_SECONDS': '300',
        'ENGINE_DEVICE_ROOT': '/data/local/tmp',
        'ENGINE_ACCEPT_TERMS_SHA256': PINNED_TERMS,
        'ENGINE_RUN_MODEL_SMOKE': 'false',
        'ENGINE_MEMBERSHIP_ONLY': 'false',
        'ENGINE_LINKER_MAP_MAX_BYTES': '134217728',
        'ENGINE_NDK_TERMS_MAX_FILES': '64',
        'ENGINE_NDK_TERMS_MAX_BYTES': '16777216',
        'ENGINE_NDK_PATCH_MAX_BYTES': '16777216',
        'ENGINE_NDK_PATCH_FETCH_SECONDS': '120',
        'ENGINE_NDK_MEMBER_MAX_MEMBERS': '64',
        'ENGINE_NDK_MEMBER_MAX_BYTES': '16777216',
        'ENGINE_NDK_MEMBER_MAX_TOOL_OUTPUT_BYTES': '67108864',
        'ENGINE_NDK_MEMBER_LINE_OUTPUT_BYTES': '33554432',
        'ENGINE_NDK_MEMBER_SECONDS': '120',
        'ENGINE_ANDROID_EVIDENCE_MAX_BYTES': '32768',
        'ENGINE_DIAGNOSTIC_SCAN_BYTES': '32768',
        'ENGINE_BUILD_MEMBER_QUERY_SECONDS': '30',
        'ENGINE_SIMD_INPUT_MAX_BYTES': '4194304',
        'ENGINE_SIMD_SECONDS': '10',
    }
    return env


class AndroidMembershipGateTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.block = validation_block()
        cls.script_file = tempfile.NamedTemporaryFile(
            mode='w', suffix='.py', delete=False, encoding='utf-8')
        with cls.script_file:
            cls.script_file.write(cls.block)

    @classmethod
    def tearDownClass(cls):
        Path(cls.script_file.name).unlink(missing_ok=True)

    def run_gate(self, overrides):
        with tempfile.TemporaryDirectory() as build_root, \
                tempfile.TemporaryDirectory() as temp_root:
            env = base_env(build_root, temp_root)
            env.update(overrides)
            return subprocess.run(
                [sys.executable, self.script_file.name],
                cwd=ROOT, env=env, capture_output=True, timeout=60)

    def test_membership_arm64_without_smoke_accepted(self):
        result = self.run_gate({
            'ENGINE_MEMBERSHIP_ONLY': 'true',
            'ENGINE_ABI': 'arm64-v8a',
            'ENGINE_RUN_MODEL_SMOKE': 'false',
            'ENGINE_SYSTEM_IMAGE': '',
        })
        self.assertEqual(result.returncode, 0, result.stderr)

    def test_membership_x86_64_rejected(self):
        result = self.run_gate({
            'ENGINE_MEMBERSHIP_ONLY': 'true',
            'ENGINE_ABI': 'x86_64',
            'ENGINE_RUN_MODEL_SMOKE': 'false',
        })
        self.assertNotEqual(result.returncode, 0)

    def test_membership_with_smoke_rejected(self):
        result = self.run_gate({
            'ENGINE_MEMBERSHIP_ONLY': 'true',
            'ENGINE_ABI': 'arm64-v8a',
            'ENGINE_RUN_MODEL_SMOKE': 'true',
        })
        self.assertNotEqual(result.returncode, 0)

    def test_non_membership_arm64_rejected(self):
        result = self.run_gate({
            'ENGINE_MEMBERSHIP_ONLY': 'false',
            'ENGINE_ABI': 'arm64-v8a',
            'ENGINE_RUN_MODEL_SMOKE': 'false',
            'ENGINE_SYSTEM_IMAGE': '',
        })
        self.assertNotEqual(result.returncode, 0)

    def test_non_membership_x86_64_accepted(self):
        for smoke in ('false', 'true'):
            with self.subTest(smoke=smoke):
                result = self.run_gate({
                    'ENGINE_MEMBERSHIP_ONLY': 'false',
                    'ENGINE_ABI': 'x86_64',
                    'ENGINE_RUN_MODEL_SMOKE': smoke,
                })
                self.assertEqual(result.returncode, 0, result.stderr)

    def test_compiler_rt_archive_selected_per_abi(self):
        script = (ROOT / 'tools/engine_probe/android_ci.sh').read_text()
        self.assertIn(
            'arm64-v8a) builtins_archive='
            '"libclang_rt.builtins-aarch64-android.a"', script)
        self.assertIn(
            'x86_64) builtins_archive='
            '"libclang_rt.builtins-x86_64-android.a"', script)
        self.assertIn(
            'capture_member_archive "$builtins_archive"', script)
        self.assertNotIn(
            'capture_member_archive '
            'libclang_rt.builtins-x86_64-android.a', script)

    def test_membership_opt_in_validated(self):
        result = self.run_gate({'ENGINE_MEMBERSHIP_ONLY': 'maybe'})
        self.assertNotEqual(result.returncode, 0)
        self.assertIn(b'invalid membership-only opt-in', result.stderr)


if __name__ == '__main__':
    unittest.main()
