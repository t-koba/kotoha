import json
import signal
import tempfile
import unittest
from contextlib import nullcontext, redirect_stdout
from io import StringIO
from pathlib import Path
from types import SimpleNamespace
from unittest.mock import MagicMock, patch

from tools import ios_lifecycle_log as capture


ACCEPTED = "[KotohaTextImport] nativeRequest=accepted"
SHOWN = "[KotohaTextImport] nativePresentation=shown"
APP_INACTIVE = (
    "[KotohaAccessibilityState] event=lifecycle-inactive state=inactive "
    "appResumed=false semanticsEnabled=true"
)
SUMMARY_ENV = {
    "KOTOHA_GITHUB_RUN_ID": "123456",
    "KOTOHA_GITHUB_RUN_ATTEMPT": "2",
    "KOTOHA_GITHUB_SHA": "a" * 40,
}


def record(message, **metadata):
    return json.dumps(dict(eventMessage=message, **metadata)).encode() + b"\n"


class LifecycleLogTest(unittest.TestCase):
    def test_only_exact_allowlisted_messages_leave_chunked_records(self):
        data = (
            b'not JSON\n[]\n' + record({"message": ACCEPTED})
            + record(ACCEPTED + " document.txt")
            + record("[KotohaTextImport] nativeRequest=unknown")
            + record(ACCEPTED, path="document.txt", device="simulator-id")
            + record("KotohaAccessibilityState event=lifecycle-inactive lifecycle=inactive "
                     "appResumed=false semanticsEnabled=true")
            + record("KotohaAccessibilityState event=lifecycle-resumed lifecycle=inactive "
                     "appResumed=true semanticsEnabled=true")
            + record("[KotohaAccessibilityState] event=lifecycle-resumed state=inactive "
                     "appResumed=true semanticsEnabled=true")
            + record("KotohaAccessibilityState event=lifecycle-inactive lifecycle=inactive "
                     "appResumed=false semanticsEnabled=true userText=secret")
            + record(SHOWN)
        )
        chunks = (data[i:i + 17] for i in range(0, len(data), 17))
        self.assertEqual(list(capture.allowed_messages(chunks)), [ACCEPTED, APP_INACTIVE, SHOWN])

    def test_sidecar_rejects_unallowlisted_lifecycle_details(self):
        with tempfile.TemporaryDirectory() as directory:
            output = Path(directory) / "summary.json"
            with self.assertRaises(ValueError):
                capture.write_lifecycle_summary(
                    output, "captured", [APP_INACTIVE + " userText=private"]
                )
            self.assertFalse(output.exists())

    def test_discards_oversized_record_and_stops_at_fifty_signals(self):
        def chunks():
            # Ignoring the oversized prefix must not admit a valid-looking suffix.
            for _ in range(9):
                yield b" " * 8192
            yield record(SHOWN)
            yield record(ACCEPTED) * 50
            self.fail("read more input after reaching the cap")

        self.assertEqual(list(capture.allowed_messages(chunks())), [ACCEPTED] * 50)

    @patch.object(
        capture.subprocess,
        "run",
        side_effect=capture.subprocess.TimeoutExpired("xcrun", 5),
    )
    def test_discovery_timeout_is_typed_for_retry(self, run):
        with self.assertRaises(capture.CaptureFailure) as failure:
            capture.booted_target("26.2", "iPhone 17")
        self.assertEqual(failure.exception.category, "simulator discovery timed out")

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
        run.return_value.returncode = 0
        run.return_value.stdout = json.dumps({"devices": inventory}).encode()
        self.assertEqual(capture.booted_target("26.2", "iPhone 17"), "match")
        inventory[runtime].append(device("iPhone 17", "Booted", "ambiguous"))
        run.return_value.stdout = json.dumps({"devices": inventory}).encode()
        self.assertIsNone(capture.booted_target("26.2", "iPhone 17"))


class LifecycleLogStreamTest(unittest.TestCase):
    def run_stream(self, chunks, stream_status=None, finish_on_timeout=False, summary_output=None):
        for sig in (signal.SIGINT, signal.SIGTERM):
            self.addCleanup(signal.signal, sig, signal.getsignal(sig))
        test, stream = MagicMock(), MagicMock()
        test.poll.return_value = None
        stream.poll.return_value = stream_status
        chunks = iter(chunks)

        def finish_test(**_):
            test.poll.return_value = 42
            return 42

        def select_next(*_):
            chunk = next(chunks)
            if chunk is None:
                if finish_on_timeout:
                    finish_test()
                return [], [], []
            read.return_value = chunk
            return [stream.stdout], [], []

        def finish_stream(**_):
            if stream_status is None:
                stream.poll.return_value = -signal.SIGINT
            return stream.poll.return_value

        test.wait.side_effect = finish_test
        stream.wait.side_effect = finish_stream
        with (
            patch.dict(capture.os.environ, SUMMARY_ENV),
            patch.object(capture, "booted_target", return_value="simulator-id"),
            patch.object(capture.subprocess, "Popen", side_effect=[test, stream]) as popen,
            patch.object(capture.select, "select", side_effect=select_next),
            patch.object(capture.os, "read") as read,
            patch.object(capture.time, "monotonic", return_value=0),
            patch.object(capture, "signal_group"),
            redirect_stdout(StringIO()) as output,
        ):
            self.assertEqual(
                capture.main("26.2", "iPhone 17", ["xcodebuild", "test"], summary_output), 42
            )
            predicate = popen.call_args_list[1].args[0][-1]
            self.assertIn('eventMessage BEGINSWITH "KotohaAccessibilityState event="', predicate)
        stream.wait.assert_called_once_with(timeout=1)
        stream.stdout.__exit__.assert_called_once()
        return output.getvalue().splitlines()

    def test_premature_stream_end_reports_only_fixed_category_and_available_status(self):
        category = "iOS XCUI lifecycle diagnostics unavailable: log stream ended early"
        self.assertEqual(
            self.run_stream([record("private log record", device="simulator-id"), b""], 3),
            [category + " (status 3)."],
        )
        self.assertEqual(self.run_stream([b""]), [category + "."])
        self.assertEqual(self.run_stream([None], 3), [category + " (status 3)."])

    def test_intentional_teardown_is_a_healthy_empty_capture(self):
        self.assertEqual(
            self.run_stream([None, b""], 3, finish_on_timeout=True),
            ["No allowlisted iOS XCUI lifecycle signals captured."],
        )

    def test_early_stream_exit_preserves_allowlisted_prefix_in_run_summary(self):
        with tempfile.TemporaryDirectory() as directory:
            summary = Path(directory) / "lifecycle.json"
            output = self.run_stream([record(ACCEPTED), b""], 137, summary_output=summary)
            record_value = json.loads(summary.read_bytes())

        self.assertEqual(output, [
            ACCEPTED,
            "iOS XCUI lifecycle diagnostics stream ended early; retained 1 allowlisted "
            "signal (status 137).",
        ])
        self.assertEqual(record_value, {
            "schema_version": 2,
            "run_id": 123456,
            "attempt": 2,
            "sha": "a" * 40,
            "capture_state": "partial",
            "signals": [ACCEPTED],
        })

    def test_signal_cap_is_not_a_stream_failure(self):
        self.assertEqual(self.run_stream([record(ACCEPTED) * 50], 3), [ACCEPTED] * 50)


class LifecycleLogFailureCategoryTest(unittest.TestCase):
    def setUp(self):
        for sig in (signal.SIGINT, signal.SIGTERM):
            self.addCleanup(signal.signal, sig, signal.getsignal(sig))

    def run_main(self, popen, run=None, booted_target=None):
        child = MagicMock()
        child.poll.return_value = None

        def finish(**_):
            child.poll.return_value = 42
            return 42

        child.wait.side_effect = finish
        target = (
            patch.object(capture, "booted_target", side_effect=booted_target)
            if booted_target is not None else nullcontext())
        run_command = (
            patch.object(capture.subprocess, "run", side_effect=run)
            if run is not None else nullcontext())
        with (patch.object(capture.subprocess, "Popen", side_effect=popen(child)),
              run_command, target, redirect_stdout(StringIO()) as output):
            status = capture.main("26.2", "iPhone 17", ["xcodebuild", "test"])
        self.assertEqual(status, 42)
        return output.getvalue().splitlines()

    def test_simulator_discovery_failures_have_fixed_categories_and_keep_test_status(self):
        failures = (
            (OSError("private spawn detail"), "simulator discovery spawn failed"),
            ([SimpleNamespace(returncode=7, stdout=b"private response")],
             "simulator discovery exited nonzero"),
            ([SimpleNamespace(returncode=0, stdout=b"not JSON")],
             "simulator discovery response invalid"),
            ([SimpleNamespace(returncode=0, stdout=b"{}")],
             "simulator discovery response invalid"),
        )
        for result, category in failures:
            with self.subTest(category=category, result=type(result).__name__):
                output = self.run_main(lambda child: [child], run=result)
                self.assertEqual(output, [
                    f"iOS XCUI lifecycle diagnostics unavailable: {category}."
                ])
                self.assertNotIn("private", " ".join(output))

    def test_transient_simulator_discovery_timeout_retries_until_target_is_booted(self):
        test = MagicMock()
        test.wait.side_effect = capture.subprocess.TimeoutExpired("xcodebuild", 5)
        running = MagicMock(side_effect=[True, True, True, False])
        with (
            patch.object(
                capture,
                "booted_target",
                side_effect=[
                    capture.CaptureFailure("simulator discovery timed out"),
                    "simulator-id",
                ],
            ),
            patch.object(capture.subprocess, "Popen") as popen,
            patch.object(capture, "log_chunks", return_value=[]),
            patch.object(capture, "stop"),
            redirect_stdout(StringIO()) as output,
        ):
            state, signals = capture.capture(test, running, "26.2", "iPhone 17")

        self.assertEqual((state, signals), ("no_signals", []))
        test.wait.assert_called_once_with(timeout=5)
        popen.assert_called_once()
        self.assertEqual(output.getvalue().splitlines(), [
            "No allowlisted iOS XCUI lifecycle signals captured."
        ])

    def test_log_stream_start_failure_has_fixed_category_and_keeps_test_status(self):
        output = self.run_main(
            lambda child: [child, OSError("raw detail")],
            booted_target=lambda *_: "sim",
        )
        self.assertEqual(output, [
            "iOS XCUI lifecycle diagnostics unavailable: log stream start failed."
        ])
        self.assertNotIn("raw detail", " ".join(output))


@patch.object(capture, "stop")
@patch.object(capture, "capture")
@patch.object(capture.subprocess, "Popen")
class LifecycleLogProcessTest(unittest.TestCase):
    def setUp(self):
        for sig in (signal.SIGINT, signal.SIGTERM):
            self.addCleanup(signal.signal, sig, signal.getsignal(sig))

    def test_diagnostic_and_sidecar_failures_preserve_xcodebuild_exit_status(self, popen, diagnostics, stop):
        child = popen.return_value
        status = 42
        child.poll.return_value = None

        def exit_child(**_):
            child.poll.return_value = status
            return status

        child.wait.side_effect = exit_child
        diagnostics.side_effect = OSError("capture failed")
        with tempfile.TemporaryDirectory() as directory, patch.dict(capture.os.environ, SUMMARY_ENV):
            missing_parent = Path(directory) / "missing" / "summary.json"
            with redirect_stdout(StringIO()) as output:
                self.assertEqual(
                    capture.main("26.2", "iPhone 17", ["xcodebuild", "test"], missing_parent),
                    status,
                )
        self.assertIn("Unable to write sanitized iOS XCUI lifecycle summary.", output.getvalue())
        stop.assert_not_called()

    def test_sidecar_is_run_bound_and_contains_only_fixed_capture_states_and_signals(
        self, popen, diagnostics, stop
    ):
        child = popen.return_value
        child.poll.return_value = 42
        cases = (
            ("captured", [ACCEPTED, SHOWN, APP_INACTIVE]),
            ("partial", [ACCEPTED]),
            ("no_signals", []),
            ("unavailable", []),
        )
        for capture_state, signals in cases:
            with self.subTest(capture_state=capture_state), tempfile.TemporaryDirectory() as directory:
                diagnostics.return_value = (capture_state, signals)
                output = Path(directory) / "summary.json"
                with patch.dict(capture.os.environ, SUMMARY_ENV):
                    self.assertEqual(
                        capture.main("26.2", "iPhone 17", ["xcodebuild", "test"], output), 42
                    )
                self.assertEqual(json.loads(output.read_bytes()), {
                    "schema_version": 2,
                    "run_id": 123456,
                    "attempt": 2,
                    "sha": "a" * 40,
                    "capture_state": capture_state,
                    "signals": signals,
                })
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

        def terminate(*_):
            signal.raise_signal(signal.SIGTERM)
            return "unavailable", []

        diagnostics.side_effect = terminate
        self.assertEqual(capture.main("26.2", "iPhone 17", ["xcodebuild", "test"]), 143)
        stop.assert_called_once_with(child)
