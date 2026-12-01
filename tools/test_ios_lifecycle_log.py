import json
import signal
import unittest
from contextlib import redirect_stdout
from io import StringIO
from unittest.mock import patch

from tools import ios_lifecycle_log as capture


ACCEPTED = "[KotohaTextImport] nativeRequest=accepted"
SHOWN = "[KotohaTextImport] nativePresentation=shown"


def record(message, **metadata):
    return json.dumps(dict(eventMessage=message, **metadata)).encode() + b"\n"


class LifecycleLogTest(unittest.TestCase):
    def test_only_exact_allowlisted_messages_leave_chunked_records(self):
        data = (
            b'not JSON\n[]\n' + record({"message": ACCEPTED})
            + record(ACCEPTED + " document.txt")
            + record("[KotohaTextImport] nativeRequest=unknown")
            + record(ACCEPTED, path="document.txt", device="simulator-id")
            + record(SHOWN)
        )
        chunks = (data[i:i + 17] for i in range(0, len(data), 17))
        self.assertEqual(list(capture.allowed_messages(chunks)), [ACCEPTED, SHOWN])

    def test_discards_oversized_record_and_stops_at_fifty_signals(self):
        def chunks():
            # Ignoring the oversized prefix must not admit a valid-looking suffix.
            for _ in range(9):
                yield b" " * 8192
            yield record(SHOWN)
            yield record(ACCEPTED) * 50
            self.fail("read more input after reaching the cap")

        self.assertEqual(list(capture.allowed_messages(chunks())), [ACCEPTED] * 50)

    @patch.object(capture.subprocess, "run")
    def test_selects_only_the_matching_booted_destination(self, run):
        def device(name, state, udid):
            return dict(name=name, state=state, udid=udid)

        runtime = "com.apple.CoreSimulator.SimRuntime.iOS-26-2"
        inventory = {
            runtime: [device("iPhone 17", "Shutdown", "not-booted"),
                      device("iPhone 16", "Booted", "wrong-name"),
                      device("iPhone 17", "Booted", "match")],
            "com.apple.CoreSimulator.SimRuntime.iOS-26-1": [
                device("iPhone 17", "Booted", "wrong-os")],
        }
        run.return_value.stdout = json.dumps({"devices": inventory}).encode()
        self.assertEqual(capture.booted_target("26.2", "iPhone 17"), "match")
        inventory[runtime].append(device("iPhone 17", "Booted", "ambiguous"))
        run.return_value.stdout = json.dumps({"devices": inventory}).encode()
        self.assertIsNone(capture.booted_target("26.2", "iPhone 17"))


@patch.object(capture, "stop")
@patch.object(capture, "capture")
@patch.object(capture.subprocess, "Popen")
class LifecycleLogProcessTest(unittest.TestCase):
    def setUp(self):
        for sig in (signal.SIGINT, signal.SIGTERM):
            self.addCleanup(signal.signal, sig, signal.getsignal(sig))

    def test_diagnostic_failure_preserves_xcodebuild_exit_status(self, popen, diagnostics, stop):
        child = popen.return_value
        status = 42
        child.poll.return_value = None

        def exit_child(**_):
            child.poll.return_value = status
            return status

        child.wait.side_effect = exit_child
        diagnostics.side_effect = OSError("capture failed")
        with redirect_stdout(StringIO()):
            self.assertEqual(capture.main("26.2", "iPhone 17", ["xcodebuild", "test"]), status)
        stop.assert_not_called()

    def test_unexpected_diagnostic_error_cleans_up_running_xcodebuild(self, popen, diagnostics, stop):
        child = popen.return_value
        child.poll.return_value = None
        diagnostics.side_effect = RuntimeError("unexpected capture error")

        with self.assertRaisesRegex(RuntimeError, "unexpected capture error"):
            capture.main("26.2", "iPhone 17", ["xcodebuild", "test"])
        stop.assert_called_once_with(child)

    def test_sigterm_cleans_up_xcodebuild_and_returns_143(self, popen, diagnostics, stop):
        child = popen.return_value
        child.poll.return_value = None
        child.wait.side_effect = AssertionError("waited for a cancelled child")
        # A missing wrapper handler should fail the test, not terminate the runner.
        signal.signal(signal.SIGTERM, signal.SIG_IGN)
        diagnostics.side_effect = lambda *_: signal.raise_signal(signal.SIGTERM)

        self.assertEqual(capture.main("26.2", "iPhone 17", ["xcodebuild", "test"]), 143)
        stop.assert_called_once_with(child)
