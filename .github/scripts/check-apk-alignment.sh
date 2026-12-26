#!/usr/bin/env bash
set -euo pipefail
apk=${1:?Expected an APK path}
test -s "$apk"
python3 tools/android_16kb.py "$apk"
sdk="${ANDROID_SDK_ROOT:-${ANDROID_HOME:-}}"
if [[ -z "$sdk" || ! -d "$sdk/build-tools" ]]; then
  echo "Android SDK build-tools directory not found" >&2
  exit 1
fi
zipalign="$(
  find "$sdk/build-tools" -mindepth 2 -maxdepth 2 -type f -name zipalign -print |
    sort -V | tail -n 1
)"
if [[ -z "$zipalign" || ! -x "$zipalign" ]]; then
  echo "Android SDK zipalign tool not found" >&2
  exit 1
fi
"$zipalign" -c -P 16 4 "$apk"
echo "Android APK ZIP 16 KB alignment preflight passed"
