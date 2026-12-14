#!/usr/bin/env bash
# Dedicated hosted-emulator lifetime. Never run against an existing device/AVD.
set -euo pipefail
for name in ENGINE_BUILD_ROOT ENGINE_TEMP_ROOT ENGINE_BUILD_JOBS ENGINE_NDK_VERSION \
  ENGINE_API ENGINE_ABI ENGINE_AVD_DEVICE ENGINE_EMULATOR_PORT \
  ENGINE_BOOT_SECONDS ENGINE_BOOT_POLL_SECONDS ENGINE_ADB_SECONDS ENGINE_PROBE_SECONDS \
  ENGINE_OUTPUT_BYTES ENGINE_TOKENS ENGINE_DOWNLOAD_SECONDS ENGINE_DEVICE_ROOT ANDROID_HOME FLUTTER_ROOT \
  ENGINE_ACCEPT_TERMS_SHA256 ENGINE_RUN_MODEL_SMOKE ENGINE_LINKER_MAP_MAX_BYTES ENGINE_NDK_TERMS_MAX_FILES \
  ENGINE_NDK_TERMS_MAX_BYTES ENGINE_NDK_PATCH_MAX_BYTES ENGINE_NDK_PATCH_FETCH_SECONDS \
  ENGINE_NDK_MEMBER_MAX_MEMBERS ENGINE_NDK_MEMBER_MAX_BYTES \
  ENGINE_NDK_MEMBER_MAX_TOOL_OUTPUT_BYTES ENGINE_NDK_MEMBER_LINE_OUTPUT_BYTES ENGINE_NDK_MEMBER_SECONDS \
  ENGINE_ANDROID_EVIDENCE_MAX_BYTES ENGINE_DIAGNOSTIC_SCAN_BYTES ENGINE_BUILD_MEMBER_QUERY_SECONDS \
  ENGINE_SIMD_INPUT_MAX_BYTES ENGINE_SIMD_SECONDS ENGINE_MEMBERSHIP_ONLY; do
  test -n "${!name:?required probe configuration}"
done
# The system image is unused in membership-only mode, where no emulator runs;
# require it to be set but allow it to be empty there. The target guard below
# still pins its exact value for the emulator path.
: "${ENGINE_SYSTEM_IMAGE?required probe configuration}"
python3 - <<'PY'
import math, os, re, sys
from pathlib import Path
sys.path.insert(0, 'tools/engine_probe')
from android import device_root
device_root(os.environ['ENGINE_DEVICE_ROOT'])
for name in ('ENGINE_BUILD_ROOT', 'ENGINE_TEMP_ROOT'):
    path = Path(os.environ[name])
    if '..' in path.parts or path.resolve().parent == path.resolve():
        raise SystemExit('invalid root: ' + name)
for key in ('BUILD_JOBS', 'API', 'EMULATOR_PORT', 'OUTPUT_BYTES', 'TOKENS',
            'LINKER_MAP_MAX_BYTES', 'NDK_TERMS_MAX_FILES', 'NDK_TERMS_MAX_BYTES',
            'NDK_PATCH_MAX_BYTES', 'NDK_PATCH_FETCH_SECONDS', 'NDK_MEMBER_MAX_MEMBERS',
            'NDK_MEMBER_MAX_BYTES', 'NDK_MEMBER_MAX_TOOL_OUTPUT_BYTES',
            'NDK_MEMBER_LINE_OUTPUT_BYTES', 'ANDROID_EVIDENCE_MAX_BYTES',
            'DIAGNOSTIC_SCAN_BYTES', 'SIMD_INPUT_MAX_BYTES'):
    value = os.environ['ENGINE_' + key]
    if not value.isascii() or not value.isdigit() or int(value) <= 0:
        raise SystemExit('invalid positive integer: ' + key)
port = int(os.environ['ENGINE_EMULATOR_PORT'])
# Android emulator protocol permits even console ports 5554 through 5682.
if port % 2 or not 5554 <= port <= 5682:
    raise SystemExit('invalid emulator console port')
for key in ('BOOT_SECONDS', 'BOOT_POLL_SECONDS', 'ADB_SECONDS', 'PROBE_SECONDS',
            'DOWNLOAD_SECONDS', 'NDK_MEMBER_SECONDS', 'BUILD_MEMBER_QUERY_SECONDS', 'SIMD_SECONDS'):
    value = float(os.environ['ENGINE_' + key])
    if not math.isfinite(value) or value <= 0:
        raise SystemExit('invalid finite positive timeout: ' + key)
if os.environ['ENGINE_MEMBERSHIP_ONLY'] not in ('true', 'false'):
    raise SystemExit('invalid membership-only opt-in')
if os.environ['ENGINE_RUN_MODEL_SMOKE'] not in ('true', 'false'):
    raise SystemExit('invalid model-smoke opt-in')
if os.environ['ENGINE_MEMBERSHIP_ONLY'] == 'true':
    if (os.environ['ENGINE_API'] != '35' or os.environ['ENGINE_ABI'] != 'arm64-v8a'
        or os.environ['ENGINE_RUN_MODEL_SMOKE'] != 'false'
        or os.environ['ENGINE_NDK_VERSION'] != '28.2.13676358'):
        raise SystemExit('unreviewed native target/toolchain')
elif (os.environ['ENGINE_API'] != '35' or os.environ['ENGINE_ABI'] != 'x86_64'
    or os.environ['ENGINE_SYSTEM_IMAGE'] != 'system-images;android-35;default;x86_64'
    or os.environ['ENGINE_NDK_VERSION'] != '28.2.13676358'):
    raise SystemExit('unreviewed native target/toolchain')
if not re.fullmatch('[0-9a-f]{64}', os.environ['ENGINE_ACCEPT_TERMS_SHA256']):
    raise SystemExit('invalid acceptance digest')
PY
export PATH="$ANDROID_HOME/cmdline-tools/latest/bin:$ANDROID_HOME/emulator:$ANDROID_HOME/platform-tools:$PATH"
# Refuse to guess SDK defaults; read the pinned Flutter SDK without bootstrapping it.
grep -qF 'val ndkVersion: String = "'"$ENGINE_NDK_VERSION"'"' \
  "$FLUTTER_ROOT/packages/flutter_tools/gradle/src/main/kotlin/FlutterExtension.kt"
python3 - <<'PY'
import json, os
from pathlib import Path
version = json.loads((Path(os.environ['FLUTTER_ROOT']) / 'bin/cache/flutter.version.json').read_text())
if version['frameworkRevision'] != 'c197ca5199e9ee5661e865596c9c07294dfab51c':
    raise SystemExit('unexpected Flutter source revision')
PY
test ! -e "$ENGINE_BUILD_ROOT" # clean Ninja dependency database, not stale history
mkdir -p "$ENGINE_BUILD_ROOT"
build=$(realpath "$ENGINE_BUILD_ROOT")
owner=$(mktemp -d "$ENGINE_TEMP_ROOT/kotoha-engine-XXXXXX")
run_diagnostic() {
  local stage_id="$1" command_id="$2"
  shift 2
  python3 tools/engine_probe/safe_command.py --stage "$stage_id" \
    --command-id "$command_id" --output "$build/failure-$command_id.json" \
    --max-output-bytes "$ENGINE_DIAGNOSTIC_SCAN_BYTES" -- "$@"
}
emulator_pid=''
cleanup() {
  status=$?
  trap - EXIT
  set +e
  if [[ -n "$emulator_pid" ]]; then
    # Kill only the owned session/process group. setsid isolates the emulator
    # (and any children it forks) in its own group; a negative PID addresses
    # that group alone, never an unrelated process. SIGKILL is deliberate: no
    # inherited-group process survives even if ADB/device cleanup has failed.
    # Detached helpers, cancellation and runner loss rely on runner teardown.
    kill -KILL -- -"$emulator_pid" 2>/dev/null
    killed=$?
    wait "$emulator_pid" 2>/dev/null
    waited=$?
    if [[ "$killed" != 0 || "$waited" != 137 ]]; then
      printf '%s\n' 'Android probe emulator cleanup failed.' >&2
      status=1
    fi
  fi
  # Member-debug captures use the validated map. Remove it only after the
  # probe stops, including any pending or interrupted validation copy.
  if ! rm -f -- "$build/llama-simple.map.pending" "$build/validated-linker-map/llama-simple.map" \
      "$build"/.linker-map-*/llama-simple.map "$build/ninja-deps.txt" 2>/dev/null; then
    printf '%s\n' 'Android probe build evidence cleanup failed.' >&2
    status=1
  fi
  if ! rm -r -- "$owner" 2>/dev/null; then
    printf '%s\n' 'Android probe owner cleanup failed.' >&2
    status=1
  fi
  if [[ "$status" != 0 ]]; then
    printf 'Android probe failed during %s (exit %d).\n' "${stage:-probe}" "$status" >&2
  elif [[ "$ENGINE_RUN_MODEL_SMOKE" == 'true' ]]; then
    printf '%s\n' 'Android probe captures, loader rejection and translation smoke passed.'
  else
    printf '%s\n' 'Android evidence capture passed; model fixtures and inference were not requested.'
  fi
  exit "$status"
}
trap cleanup EXIT
trap 'exit 1' INT TERM
stage=setup
export ANDROID_AVD_HOME="$owner/avd"
avd_name="kotoha-engine-${owner##*/}"
mkdir "$ANDROID_AVD_HOME"
ndk="$ANDROID_HOME/ndk/$ENGINE_NDK_VERSION"
stage="SDK installation"
if [[ "${ENGINE_MEMBERSHIP_ONLY}" == 'true' ]]; then
  # Membership-only mode captures build evidence without an emulator, so the
  # system image and emulator packages stay uninstalled and the image value
  # stays unused.
  run_diagnostic sdk_installation sdkmanager sdkmanager \
    "platform-tools" "ndk;$ENGINE_NDK_VERSION"
else
  run_diagnostic sdk_installation sdkmanager sdkmanager \
    "platform-tools" "emulator" "ndk;$ENGINE_NDK_VERSION" "$ENGINE_SYSTEM_IMAGE"
fi
stage="NDK terms capture"
cp "$ndk/source.properties" "$build/ndk.properties"
run_diagnostic ndk_terms_capture capture_ndk_terms python3 tools/engine_probe/capture_ndk_terms.py \
  --ndk "$ndk" --expected-version "$ENGINE_NDK_VERSION" \
  --max-files "$ENGINE_NDK_TERMS_MAX_FILES" --max-bytes "$ENGINE_NDK_TERMS_MAX_BYTES" \
  --output "$build/ndk-terms"
patch_capture_status=0
run_diagnostic ndk_patch_capture capture_patch_sources \
  python3 tools/engine_probe/capture_android_patch_sources.py \
  --ndk "$ndk" --output "$build/ndk-patch-sources" --max-bytes "$ENGINE_NDK_PATCH_MAX_BYTES" \
  --fetch-timeout-seconds "$ENGINE_NDK_PATCH_FETCH_SECONDS" || patch_capture_status=$?
stage="thin archive self-test"
run_diagnostic thin_selftest thin_selftest python3 tools/engine_probe/thin_archive_selftest.py \
  --ndk "$ndk" --temp-root "$owner" --output "$build/thin-selftest.json" \
  --max-bytes "$ENGINE_LINKER_MAP_MAX_BYTES" --timeout-seconds "$ENGINE_NDK_MEMBER_SECONDS"
stage=configure
python3 tools/engine_probe/capture_configure_revision.py \
  --output "$build/ggml-configure-revision.json" --failure-output "$build/failure-cmake-configure.json" \
  --max-output-bytes "$ENGINE_DIAGNOSTIC_SCAN_BYTES" -- cmake -S tools/engine_probe -B "$build" -G Ninja \
  -DCMAKE_TOOLCHAIN_FILE="$ndk/build/cmake/android.toolchain.cmake" \
  -DANDROID_ABI="$ENGINE_ABI" -DANDROID_PLATFORM="android-$ENGINE_API" \
  -DANDROID_STL=c++_static -DCMAKE_BUILD_TYPE=Release -DCMAKE_EXPORT_COMPILE_COMMANDS=ON
stage=build
run_diagnostic build cmake_build cmake --build "$build" --target llama-simple \
  --parallel "$ENGINE_BUILD_JOBS"
stage="Android SIMD capture"
simd_capture_status=0
if [[ "${ENGINE_MEMBERSHIP_ONLY}" == 'true' ]]; then
  # Membership-only mode records no SIMD witness: no android-simd.json is
  # required, and the downstream gate below observes the zero status.
  printf 'Android SIMD capture stage skipped (membership-only mode).\n'
  simd_capture_status=0
else
  run_diagnostic android_simd_capture android_simd python3 tools/engine_probe/capture_android_simd.py \
    --build "$build" --ndk "$ndk" --ndk-version "$ENGINE_NDK_VERSION" --api "$ENGINE_API" \
    --max-bytes "$ENGINE_SIMD_INPUT_MAX_BYTES" --max-output-bytes "$ENGINE_OUTPUT_BYTES" \
    --timeout-seconds "$ENGINE_SIMD_SECONDS" --output "$build/android-simd.json" \
    --failure-output "$build/failure-android_simd-reason.json" || simd_capture_status=$?
fi
stage="linker map validation"
map_diagnostic=''
map_status=0
map_diagnostic=$(python3 tools/engine_probe/linker_map.py "$build/llama-simple.map.pending" \
  --max-bytes "$ENGINE_LINKER_MAP_MAX_BYTES" --output-dir "$build/validated-linker-map" \
  --build-root "$build" --ndk-root "$ndk" 2>&1) || map_status=$?
if [[ "$map_status" != 0 ]]; then
  diagnostic=${map_diagnostic##*$'\n'}
  if [[ ${#diagnostic} -le 512 && "$diagnostic" != *'/'* && "$diagnostic" != *$'\\'* &&
      "$diagnostic" != *'0x'* && ("$diagnostic" == *' on map line '* ||
      "$diagnostic" == *'output='* || "$diagnostic" == *'candidate='*) ]]; then
    printf 'Android probe linker-map validation failed (exit %d): %s\n' "$map_status" "$diagnostic" >&2
  else
    printf 'Android probe linker-map validation failed (exit %d); unsafe diagnostic withheld.\n' \
      "$map_status" >&2
  fi
  exit "$map_status"
fi
stage="Ninja link input collection"
ninja -C "$build" -t query bin/llama-simple > "$build/link-inputs.txt" 2>/dev/null
stage="linker contribution audit"
audit_summary=$(python3 tools/engine_probe/linker_contribution_audit.py "$build" \
  --max-bytes "$ENGINE_LINKER_MAP_MAX_BYTES")
printf '%s\n' "$audit_summary" > "$build/linker-contribution-audit.json"
stage="NDK member capture"
llvm_relative=toolchains/llvm/prebuilt/linux-x86_64/bin
llvm="$ndk/$llvm_relative"
member_capture_status=0
capture_member_archive() {
  local archive_name="$1" component="$2" report="$3"
  local status
  local component_id="${component//[^A-Za-z0-9_-]/_}"
  run_diagnostic ndk_member_capture "ndk_member_$component_id" \
    python3 tools/engine_probe/capture_ndk_member_debug.py \
    --archive-manifest "$build/validated-linker-map/llama-simple.map.archives.json" \
    --linker-map "$build/validated-linker-map/llama-simple.map" --ndk-root "$ndk" \
    --llvm-ar "$llvm/llvm-ar" --llvm-dwarfdump "$llvm/llvm-dwarfdump" \
    --temp-root "$owner" --output "$build/ndk-member-debug/$report" \
    --archive-name "$archive_name" --component "$component" \
    --max-members "$ENGINE_NDK_MEMBER_MAX_MEMBERS" \
    --max-object-bytes "$ENGINE_NDK_MEMBER_MAX_BYTES" \
    --max-tool-output-bytes "$ENGINE_NDK_MEMBER_MAX_TOOL_OUTPUT_BYTES" \
    --max-line-table-output-bytes "$ENGINE_NDK_MEMBER_LINE_OUTPUT_BYTES" \
    --max-diagnostic-bytes "$ENGINE_OUTPUT_BYTES" \
    --timeout-seconds "$ENGINE_NDK_MEMBER_SECONDS" || {
      status=$?
      printf 'Android probe %s member capture failed (exit %d).\n' "$component" "$status" >&2
      return "$status"
    }
}
capture_member_archive libc++_static.a libcxx ndk-member-debug.json || member_capture_status=1
capture_member_archive libc++abi.a libcxxabi libcxxabi.json || member_capture_status=1
capture_member_archive libunwind.a libunwind libunwind.json || member_capture_status=1
builtins_archive=""
case "$ENGINE_ABI" in
  x86_64) builtins_archive="libclang_rt.builtins-x86_64-android.a" ;;
  arm64-v8a) builtins_archive="libclang_rt.builtins-aarch64-android.a" ;;
esac
if [ -n "$builtins_archive" ]; then
  capture_member_archive "$builtins_archive" compiler-rt compiler-rt.json || member_capture_status=1
else
  member_capture_status=1
fi
stage="Ninja evidence collection"
ninja -C "$build" -t deps > "$build/ninja-deps.txt" 2>/dev/null
capture_status=0
run_diagnostic ninja_evidence ninja_reads python3 tools/engine_probe/ninja_reads.py \
  --build "$build" --source "$build/_deps/llama_cpp-src" \
  --ndk "$ndk" --probe "$PWD/tools/engine_probe" --max-bytes "$ENGINE_LINKER_MAP_MAX_BYTES" \
  --query-timeout-seconds "$ENGINE_BUILD_MEMBER_QUERY_SECONDS" \
  --failure-output "$build/failure-ninja_reads-detail.json" || capture_status=$?
stage="ELF linkage capture"
"$llvm/llvm-readelf" -h -l -d "$build/bin/llama-simple" 2>/dev/null |
  python3 tools/engine_probe/android_linkage.py --executable "$build/bin/llama-simple" \
    --output "$build/android-linkage.json" --max-input-bytes "$ENGINE_OUTPUT_BYTES" \
    --max-evidence-bytes "$ENGINE_ANDROID_EVIDENCE_MAX_BYTES"
stage="executable and tool identity"
{
  (cd "$build" && sha256sum bin/llama-simple) &&
    (cd "$ndk" && sha256sum "$llvm_relative/clang" "$llvm_relative/llvm-readelf")
} > "$build/executable-tool-sha256.txt" 2>/dev/null
stage="compiler-read capture"
if [[ "$capture_status" != 0 ]]; then exit "$capture_status"; fi
stage="NDK patch-source capture"
if [[ "$patch_capture_status" != 0 ]]; then exit "$patch_capture_status"; fi
stage="NDK member capture"
if [[ "$member_capture_status" != 0 ]]; then exit "$member_capture_status"; fi
# SIMD witnessing is independent of the linker/member evidence. Retain all
# bounded build evidence above, but do not acquire fixtures or run inference
# after the witness fails closed.
stage="Android SIMD capture"
if [[ "$simd_capture_status" != 0 ]]; then exit "$simd_capture_status"; fi
# The default manual dispatch captures build and branch evidence without any
# model fixture access. Automatic reviewed pushes preserve the full developer
# smoke; manual model/template probes require explicit opt-in.
if [[ "$ENGINE_RUN_MODEL_SMOKE" != 'true' ]]; then
  stage="evidence-only complete"
  exit 0
fi
# Total download deadline in addition to per-network-I/O timeout. No retries.
stage="fixture acquisition"
run_diagnostic fixture_acquisition acquire_fixtures timeout "${ENGINE_DOWNLOAD_SECONDS}s" \
  python3 tools/engine_probe/acquire.py --directory "$owner/model" \
  --accept-terms-sha256 "$ENGINE_ACCEPT_TERMS_SHA256" \
  --timeout-seconds "$ENGINE_DOWNLOAD_SECONDS"
stage="emulator setup"
test -c /dev/kvm
sudo chmod a+rw /dev/kvm
# Refuse occupied console/ADB ports before launch; never attach to another AVD.
python3 - <<'PYPORT'
import os, socket
sockets = []
for port in (int(os.environ['ENGINE_EMULATOR_PORT']), int(os.environ['ENGINE_EMULATOR_PORT']) + 1):
    sock = socket.socket()
    sock.bind(('127.0.0.1', port))
    sockets.append(sock)
PYPORT
run_diagnostic emulator_setup create_avd bash -c \
  'printf "no\n" | avdmanager create avd --name "$1" --package "$2" --device "$3"' \
  _ "$avd_name" "$ENGINE_SYSTEM_IMAGE" "$ENGINE_AVD_DEVICE"
test -s "$ANDROID_AVD_HOME/$avd_name.ini"
# Disable job control so the background child is not already a group leader:
# setsid then execs without forking and its group ID is exactly $!.
set +m
# Cleanup kills this group, not unrelated processes.
setsid emulator -avd "$avd_name" -port "$ENGINE_EMULATOR_PORT" -no-window -no-audio \
  -no-boot-anim -no-snapshot -gpu swiftshader_indirect -accel on > /dev/null 2>&1 &
emulator_pid=$!
export ENGINE_SERIAL="emulator-$ENGINE_EMULATOR_PORT"
export emulator_pid
# Every ADB command selects the owned emulator, including the boot poll.
stage="emulator boot"
run_diagnostic emulator_boot boot_poll timeout "${ENGINE_BOOT_SECONDS}s" bash -c '
  until [[ "$(timeout "${ENGINE_ADB_SECONDS}s" adb -s "$ENGINE_SERIAL" shell -T getprop sys.boot_completed | tr -d "\r")" == 1 ]]; do
    kill -0 "$emulator_pid" || exit 1
    sleep "$ENGINE_BOOT_POLL_SECONDS"
  done'
stage=smoke
run_diagnostic smoke android_runtime_probe python3 tools/engine_probe/android.py \
  --adb "$ANDROID_HOME/platform-tools/adb" --serial "$ENGINE_SERIAL" \
  --avd-name "$avd_name" --device-root "$ENGINE_DEVICE_ROOT" \
  --executable "$build/bin/llama-simple" --fixture-dir "$owner/model" \
  --accept-terms-sha256 "$ENGINE_ACCEPT_TERMS_SHA256" --tokens "$ENGINE_TOKENS" \
  --timeout-seconds "$ENGINE_PROBE_SECONDS" --adb-timeout-seconds "$ENGINE_ADB_SECONDS" \
  --output-bytes "$ENGINE_OUTPUT_BYTES" --runtime-output "$build/android-runtime-providers.json" \
  --max-evidence-bytes "$ENGINE_ANDROID_EVIDENCE_MAX_BYTES"
