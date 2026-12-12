import os
import subprocess
import sys
import unittest
from pathlib import Path
from tempfile import TemporaryDirectory


class AndroidNdkTest(unittest.TestCase):
    def test_only_zip_errors_retry_within_attempt_budget(self):
        for scenario, attempts, status, calls in (
            ('recover', 3, 0, 2),
            ('persistent', 2, 17, 2),
            ('unrelated', 3, 17, 1),
        ):
            with self.subTest(scenario=scenario), TemporaryDirectory() as tmp:
                root = Path(tmp)
                pin = root / 'packages/flutter_tools/gradle/src/main/kotlin/FlutterExtension.kt'
                pin.parent.mkdir(parents=True)
                pin.write_text('val ndkVersion: String = "27.1.42"\n')
                manager = root / 'cmdline-tools/latest/bin/sdkmanager'
                manager.parent.mkdir(parents=True)
                manager.write_text('''#!/bin/sh
set -eu
[ "$1" = "--sdk_root=$ANDROID_HOME" ] && [ "$2" = 'ndk;27.1.42' ] || exit 2
cd "$ANDROID_HOME"
echo call >> calls
if [ "$SCENARIO" = unrelated ]; then
    echo 'License not accepted' >&2
elif [ "$SCENARIO" = recover ] && [ -f failed ]; then
    mkdir -p ndk/27.1.42
    cd ndk/27.1.42
    echo 'Pkg.Revision = 27.1.42' > source.properties
    touch ndk-build
    chmod +x ndk-build
    exit 0
else
    touch failed
    echo 'Error reading Zip content from a SeekableByteChannel.' >&2
fi
exit 17
''')
                manager.chmod(0o755)
                result = subprocess.run(
                    [sys.executable, Path(__file__).with_name('android_ndk.py')],
                    env=dict(os.environ, FLUTTER_ROOT=tmp, ANDROID_HOME=tmp,
                             SCENARIO=scenario, KOTOHA_NDK_INSTALL_ATTEMPTS=str(attempts)),
                    capture_output=True, text=True, timeout=10,
                )
                self.assertEqual(result.returncode, status, result.stdout + result.stderr)
                self.assertEqual((root / 'calls').read_text(), 'call\n' * calls)
