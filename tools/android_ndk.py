"""Provision the pinned Flutter SDK's NDK before Gradle configures the app."""

import os
from pathlib import Path
import re
import subprocess
import sys


def main():
    attempts = int(os.environ['KOTOHA_NDK_INSTALL_ATTEMPTS'])
    if attempts < 1:
        sys.exit('Expected a positive NDK install attempt count')
    flutter = Path(os.environ['FLUTTER_ROOT'])
    extension = flutter / 'packages/flutter_tools/gradle/src/main/kotlin/FlutterExtension.kt'
    pins = re.findall(r'^\s*val ndkVersion: String = "([0-9]+\.[0-9]+\.[0-9]+)"\s*$',
                      extension.read_text(), re.MULTILINE)
    if len(pins) != 1:
        sys.exit('Expected one literal Flutter ndkVersion')
    version = pins[0]
    sdk = Path(os.environ['ANDROID_HOME'])
    ndk = sdk / 'ndk' / version
    properties = ndk / 'source.properties'
    tool = ndk / 'ndk-build'

    def installed():
        if not (properties.is_file() and tool.is_file() and os.access(tool, os.X_OK)):
            return False
        revisions = re.findall(r'^Pkg\.Revision[ \t]*=(.*)$', properties.read_text(), re.MULTILINE)
        return len(revisions) == 1 and revisions[0].strip() == version

    if installed():
        return
    manager = sdk / 'cmdline-tools/latest/bin/sdkmanager'
    for attempt in range(1, attempts + 1):
        print(f'Installing NDK {version} ({attempt}/{attempts})', flush=True)
        bad_zip = False
        with subprocess.Popen([manager, f'--sdk_root={sdk}', f'ndk;{version}'],
                              stdin=subprocess.DEVNULL, stdout=subprocess.PIPE,
                              stderr=subprocess.STDOUT) as proc:
            for line in proc.stdout:
                sys.stdout.buffer.write(line)
                bad_zip |= b'Error reading Zip content from a SeekableByteChannel.' in line
        if proc.returncode:
            if bad_zip and attempt < attempts:
                continue
            sys.exit(proc.returncode)
        if not installed():
            sys.exit(f'sdkmanager did not provision NDK {version}')
        return


if __name__ == '__main__':
    main()
