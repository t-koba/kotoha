"""Run the XCUI command with best-effort, allowlisted live Simulator diagnostics."""
import json
import os
import re
import select
import signal
import subprocess
import sys
import time
from pathlib import Path

try:
    from tools.ci_summary import run_metadata
except ImportError:
    from ci_summary import run_metadata


# Allowlisted native-import messages and fixed-shape Flutter lifecycle records.
SIGNALS = tuple(f"[KotohaTextImport] {signal}" for signal in """
    nativeRequest=rejected_invalidLimit
    nativeRequest=rejected_detached
    nativeRequest=rejected_busy
    nativeRequest=rejected_noActiveScene
    nativeRequest=accepted
    nativePresentation=attempted
    nativePresentation=failed
    nativePresentation=shown
    nativePresentation=abandoned
    nativeDismissal=adaptive
    nativeDismissal=pickerCancelled
""".split())
_ACCESSIBILITY_MESSAGE = re.compile(
    r"^KotohaAccessibilityState event=(?P<event>init|accessibility-features|"
    r"lifecycle-(?:detached|inactive|resumed|hidden|paused)) "
    r"lifecycle=(?P<state>unknown|detached|inactive|resumed|hidden|paused) "
    r"appResumed=(?P<resumed>true|false) semanticsEnabled=(?P<semantics>true|false)$"
)
_ACCESSIBILITY_SIGNAL = re.compile(
    r"^\[KotohaAccessibilityState\] event=(?P<event>init|accessibility-features|"
    r"lifecycle-(?:detached|inactive|resumed|hidden|paused)) "
    r"state=(?P<state>unknown|detached|inactive|resumed|hidden|paused) "
    r"appResumed=(?P<resumed>true|false) semanticsEnabled=(?P<semantics>true|false)$"
)
MAX_RECORD_BYTES = 64 * 1024  # Bound partial NDJSON records kept in memory.
MAX_SIGNALS = 50
_CAPTURE_STATES = frozenset({"captured", "partial", "no_signals", "unavailable"})
_MAX_SUMMARY_BYTES = 8192


def _normalize_message(message):
    if message in SIGNALS:
        return message
    if not isinstance(message, str):
        return None
    match = _ACCESSIBILITY_MESSAGE.fullmatch(message)
    if match is None:
        match = _ACCESSIBILITY_SIGNAL.fullmatch(message)
        if match is None:
            return None
        event = match.group("event")
        state = match.group("state")
        return message if not event.startswith("lifecycle-") or event == f"lifecycle-{state}" else None
    event = match.group("event")
    state = match.group("state")
    if event.startswith("lifecycle-") and event != f"lifecycle-{state}":
        return None
    return (
        f"[KotohaAccessibilityState] event={event} state={state} "
        f"appResumed={match.group('resumed')} semanticsEnabled={match.group('semantics')}"
    )


class CaptureFailure(Exception):
    def __init__(self, category):
        self.category = category


def allowed_messages(chunks):
    pending = b""
    emitted = 0
    for chunk in chunks:
        *lines, tail = chunk.split(b"\n")
        for line in lines:
            record = pending + line if pending is not None else b""
            pending = b""
            if not 0 < len(record) <= MAX_RECORD_BYTES:
                continue
            try:
                value = json.loads(record)
            except (ValueError, RecursionError):
                continue
            message = value.get("eventMessage") if isinstance(value, dict) else None
            safe_message = _normalize_message(message)
            if safe_message is not None:
                yield safe_message
                emitted += 1
                if emitted == MAX_SIGNALS:
                    return
        if pending is not None:
            pending = pending + tail if len(pending) + len(tail) <= MAX_RECORD_BYTES else None


def booted_target(os_version, name):
    try:
        result = subprocess.run(
            ["xcrun", "simctl", "list", "devices", "booted", "--json"],
            stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, check=False, timeout=5,
        )
    except OSError:
        raise CaptureFailure("simulator discovery spawn failed") from None
    except subprocess.TimeoutExpired:
        raise CaptureFailure("simulator discovery timed out") from None
    except subprocess.SubprocessError:
        raise CaptureFailure("simulator discovery failed") from None
    if result.returncode != 0:
        raise CaptureFailure("simulator discovery exited nonzero")
    try:
        inventory = json.loads(result.stdout)
    except (TypeError, ValueError, RecursionError):
        raise CaptureFailure("simulator discovery response invalid") from None
    groups = inventory.get("devices") if isinstance(inventory, dict) else None
    if not isinstance(groups, dict):
        raise CaptureFailure("simulator discovery response invalid")
    runtime = "com.apple.CoreSimulator.SimRuntime.iOS-" + os_version.replace(".", "-")
    devices = groups.get(runtime)
    if devices is None:
        return None
    if (not isinstance(devices, list) or
            any(not isinstance(device, dict) or
                not all(isinstance(device.get(key), str) for key in ("name", "state", "udid"))
                for device in devices)):
        raise CaptureFailure("simulator discovery response invalid")
    matches = [
        device["udid"] for device in devices
        if device["name"] == name and device["state"] == "Booted"
    ]
    if len(matches) == 1 and isinstance(matches[0], str) and matches[0]:
        return matches[0]
    return None


def signal_group(process, sig):
    try:
        os.killpg(process.pid, sig)
    except ProcessLookupError:
        pass


def stop(process):
    signal_group(process, signal.SIGINT)
    try:
        process.wait(timeout=1)
    except subprocess.TimeoutExpired:
        signal_group(process, signal.SIGKILL)
        process.wait()


class LogStreamEndedEarly(Exception):
    def __init__(self, status):
        self.status = status


def log_chunks(stream, running):
    drain_until = None
    while True:
        if drain_until is None and not running():
            # Ask log stream to exit and drain any final buffered events.
            signal_group(stream, signal.SIGINT)
            drain_until = time.monotonic() + 1
        if drain_until is not None and time.monotonic() >= drain_until:
            return
        eof = False
        if select.select([stream.stdout], [], [], 0.25)[0]:
            chunk = os.read(stream.stdout.fileno(), 8192)
            if chunk:
                yield chunk
                continue
            eof = True
        if drain_until is None and running():
            # The process can exit even if another writer still holds stdout open.
            status = stream.poll()
            if eof or status is not None:
                raise LogStreamEndedEarly(status)
        if eof:
            return


def capture(test, running, os_version, name):
    while running():
        try:
            udid = booted_target(os_version, name)
        except CaptureFailure as error:
            if error.category != "simulator discovery timed out":
                raise
            # Simulator services can be slow while xcodebuild boots the test
            # destination. Keep polling at a bounded interval instead of
            # abandoning lifecycle evidence after one transient timeout.
            try:
                test.wait(timeout=5)
            except subprocess.TimeoutExpired:
                pass
            continue
        if udid and running():
            break
        try:
            test.wait(timeout=1)
        except subprocess.TimeoutExpired:
            pass
    else:
        print("iOS XCUI lifecycle diagnostics unavailable: no matching booted simulator during tests.", flush=True)
        return "unavailable", []

    predicate = " OR ".join(f"eventMessage == {json.dumps(message)}" for message in SIGNALS)
    predicate += ' OR eventMessage BEGINSWITH "KotohaAccessibilityState event="'
    try:
        stream = subprocess.Popen(
            ["xcrun", "simctl", "spawn", udid, "log", "stream", "--style", "ndjson",
             "--level", "debug", "--predicate", f'process == "Runner" AND ({predicate})'],
            stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, start_new_session=True,
        )
    except (OSError, ValueError, subprocess.SubprocessError):
        raise CaptureFailure("log stream start failed") from None
    signals = []
    capture_state = "captured"
    try:
        for message in allowed_messages(log_chunks(stream, running)):
            print(message, flush=True)
            signals.append(message)
    except LogStreamEndedEarly as error:
        if not signals:
            raise
        capture_state = "partial"
        detail = f" (status {error.status:d})" if error.status is not None else ""
        count = len(signals)
        label = "signal" if count == 1 else "signals"
        print(
            f"iOS XCUI lifecycle diagnostics stream ended early; retained "
            f"{count} allowlisted {label}{detail}.",
            flush=True,
        )
    finally:
        with stream.stdout:
            stop(stream)
    if not signals:
        print("No allowlisted iOS XCUI lifecycle signals captured.", flush=True)
    return (capture_state if signals else "no_signals"), signals


def write_lifecycle_summary(path, capture_state, signals):
    if (not isinstance(capture_state, str) or capture_state not in _CAPTURE_STATES
            or not isinstance(signals, list) or len(signals) > MAX_SIGNALS
            or any(_normalize_message(message) != message for message in signals)):
        raise ValueError
    record = {
        "schema_version": 2,
        **run_metadata(os.environ),
        "capture_state": capture_state,
        "signals": signals,
    }
    encoded = (json.dumps(record, sort_keys=True, separators=(",", ":")) + "\n").encode("utf-8")
    if len(encoded) > _MAX_SUMMARY_BYTES:
        raise ValueError
    Path(path).write_bytes(encoded)


def main(os_version, name, command, summary_output=None):
    cancelled = None

    def cancel(signum, _frame):
        nonlocal cancelled
        cancelled = signum

    for sig in (signal.SIGINT, signal.SIGTERM):
        signal.signal(sig, cancel)
    test = subprocess.Popen(command, start_new_session=True)

    def running():
        return cancelled is None and test.poll() is None

    capture_state = "unavailable"
    signals = []
    try:
        try:
            capture_state, signals = capture(test, running, os_version, name)
        except LogStreamEndedEarly as error:
            detail = f" (status {error.status:d})" if error.status is not None else ""
            print(f"iOS XCUI lifecycle diagnostics unavailable: log stream ended early{detail}.", flush=True)
        except CaptureFailure as error:
            print(f"iOS XCUI lifecycle diagnostics unavailable: {error.category}.", flush=True)
        except (OSError, ValueError, RecursionError, subprocess.SubprocessError):
            print("iOS XCUI lifecycle diagnostics unavailable: live capture failed.", flush=True)
        while running():
            try:
                test.wait(timeout=1)
            except subprocess.TimeoutExpired:
                pass
        status = test.poll()
        if status is None:
            return 128 + cancelled
        return status if status >= 0 else 128 - status
    finally:
        if test.poll() is None:
            stop(test)
        if summary_output is not None:
            try:
                write_lifecycle_summary(summary_output, capture_state, signals)
            except (OSError, ValueError):
                print("Unable to write sanitized iOS XCUI lifecycle summary.", flush=True)


if __name__ == "__main__":
    sys.exit(main(
        sys.argv[1], sys.argv[2], sys.argv[3:],
        summary_output=os.environ.get("KOTOHA_IOS_XCUI_LIFECYCLE_SUMMARY"),
    ))
