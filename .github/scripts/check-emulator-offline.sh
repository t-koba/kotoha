#!/usr/bin/env bash
# Disposable API 35 AVD only. Keep adb and Flutter's loopback transport alive.
set -euo pipefail
[[ $ANDROID_SERIAL == emulator-5554 ]]

if [[ ${1:-} == disconnect ]]; then
  adb shell cmd connectivity airplane-mode enable
  adb shell svc wifi disable
fi

# Don't print or retain the connectivity dump. Require a positive observation,
# not just the absence of a connected network in potentially missing output.
for ((;;)); do
  mode=$(adb shell cmd connectivity airplane-mode)
  network=$(adb shell dumpsys connectivity | sed -n 's/^[[:space:]]*Active default network: //p')
  if [[ $mode == enabled && $network == none ]]; then
    echo 'Airplane mode enabled; Android reports no active default network.'
    exit 0
  fi
  # Allow asynchronous radio shutdown only at initial disconnection.
  if [[ ${1:-} != disconnect || $SECONDS -ge 30 ]]; then
    echo 'Cannot confirm emulator disconnection.' >&2
    exit 1
  fi
  sleep 1
done
