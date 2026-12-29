"""Run with python3 -m unittest discover -s Tests/UI."""
from contextlib import contextmanager, nullcontext, redirect_stdout
import fcntl
import io
import json
import os
from pathlib import Path
import plistlib
import shlex
import signal
import subprocess
import sys
import tarfile
import tempfile
import time
import unittest
from unittest.mock import patch

CLIENT = Path(__file__).resolve().parents[2] / "Sources/e2e/UI/client.py"
OLD = "a" * 32
CURRENT = "b" * 32
# What xcodebuild logs when an action ends the test; the failure stands for %s.
FAILED_TEST_LOG = """\
    t =     4.65s         Synthesize event
/tmp/ProofTests/WorkerDriver.swift:108: error: -[ProofTests.WorkerDriver testDriveWorkerDesktop] : %s
    t =     5.00s Tear Down
Test Case '-[ProofTests.WorkerDriver testDriveWorkerDesktop]' failed (5.258 seconds).
Test Suite 'WorkerDriver' failed at 2026-12-29 11:14:48.383.
"""
KEYED_START = ("start", "--request-id", "TextEdit", "--bundle-id", "com.apple.TextEdit")
NO_APP_RECORD = "The session has no record of the app's process, so the app may still be running"
WINDOW_PNG = b"\x89PNG\r\n\x1a\nfixture window bytes"


def wait_for(condition, description):
    deadline = time.monotonic() + 10
    while not condition():
        if time.monotonic() >= deadline:
            raise AssertionError(f"Timed out waiting for {description}")
        time.sleep(0.02)


def record_pid(path):
    pending = path.with_suffix(".pending")
    pending.write_text(str(os.getpid()))
    pending.replace(path)


def gate_publication():
    marker = Path(os.environ["FAKE_PUBLICATION_GATE"])
    symlink_to = Path.symlink_to

    def publish(path, *args, **kwargs):
        record_pid(marker)
        wait_for(marker.with_suffix(".resume").exists, "publication gate to open")
        return symlink_to(path, *args, **kwargs)

    Path.symlink_to = publish


def fake_xcodebuild(args):
    if args[0] == "-version":
        print("Fake Xcode")
    if args[0] != "test-without-building":
        return
    launch_log = Path(os.environ["FAKE_LAUNCH_LOG"])
    with launch_log.open("a") as launches:
        launches.write("launch\n")
    if "FAKE_READINESS_GATE" in os.environ:
        gate = Path(os.environ["FAKE_READINESS_GATE"])
        gate.touch()
        wait_for(gate.with_suffix(".resume").exists, "readiness gate to open")
        if os.environ.get("FAKE_FAIL_BEFORE_READY") == "1":
            sys.exit(1)
    output = tempfile.mkdtemp(prefix="test-output.", dir=os.environ["FAKE_OUTPUT_ROOT"])
    print(f"E2E_TEST_OUTPUT {output}", flush=True)


@contextmanager
def simulate_receipt_wait(worker_root, scenario):
    session = (worker_root / "active").resolve()
    elapsed_tenths = 0
    run = subprocess.run

    def publish_receipt():
        output = worker_root / "test-output"
        output.mkdir(exist_ok=True)
        (session / "log").write_text(f"E2E_TEST_OUTPUT {output}\n")
        (output / "receipt-1").write_text(os.environ["FAKE_WAIT_RECEIPT"])
        (output / "window-1.png").write_bytes(b"fixture window")

    def advance(seconds):
        nonlocal elapsed_tenths
        elapsed_tenths += round(seconds * 10)
        if scenario == "end":
            (session / "log").write_text(os.environ.get("FAKE_END_LOG", ""))
            (session / "ended").touch()
        if scenario == "boundary" and elapsed_tenths == 600:
            publish_receipt()

    def probe(argv, *args, **kwargs):
        if argv[:2] != ["kill", "-0"]:
            return run(argv, *args, **kwargs)
        if scenario == "probe" and elapsed_tenths == 600:
            publish_receipt()
        return subprocess.CompletedProcess(argv, 0)

    with patch("time.sleep", side_effect=advance), patch("subprocess.run", side_effect=probe):
        yield


@contextmanager
def simulate_screenshot_wait(worker_root, scenario):
    session = (worker_root / "active").resolve()
    output = worker_root / "test-output"
    elapsed = 0.0
    exists = Path.exists

    def publish_png():
        pending = output / "pending.png"
        pending.write_bytes(WINDOW_PNG)
        pending.replace(output / "window-1.png")

    def advance(seconds):
        nonlocal elapsed
        elapsed += seconds
        if elapsed == 0.1:
            (output / "receipt-1").write_text('{"ok": "ok"}')
        elif scenario == "png" or (scenario == "deadline" and elapsed >= 5.1):
            publish_png()
        elif scenario in ("ended", "ended_with_png"):
            (session / "ended").touch()

    def observe(path):
        found = exists(path)
        if found and path == session / "ended" and scenario == "ended_with_png":
            publish_png()
        return found

    with patch("time.monotonic", side_effect=lambda: elapsed), patch("time.sleep", side_effect=advance), \
            patch.object(Path, "exists", new=observe):
        yield


def screen_lock_directory(worker_root):
    return worker_root.with_name(worker_root.name + "-lock")


def fake_ssh(worker_root, command):
    if command.startswith("tar "):
        failure = int(os.environ.get("FAKE_FETCH_EXIT", "0"))
        sys.exit(failure or subprocess.run(command, shell=True).returncode)
    python, option, source = shlex.split(command)
    assert (python, option) == ("python3", "-c")
    payload = json.load(sys.stdin)
    start = payload["args"][0] == "start"
    if start and "FAKE_PUBLICATION_GATE" in os.environ:
        payload["supervisor"] = (f"import runpy\nrunpy.run_path({__file__!r})['gate_publication']()\n"
                                 + payload["supervisor"])
    if start and "FAKE_WORKER_PID" in os.environ:
        def disconnect(signum, frame):
            sys.exit(255)
        signal.signal(signal.SIGTERM, disconnect)
        record_pid(Path(os.environ["FAKE_WORKER_PID"]))
    sys.stdin = io.StringIO(json.dumps(payload))

    def isolated_path(path, *parts):
        if path == "/tmp/e2e-ui-%d" % os.getuid():
            return worker_root
        if path == "/tmp/e2e-lock-%d" % os.getuid():
            return screen_lock_directory(worker_root)
        return Path(path, *parts)

    worker = compile(source, "worker.py", "exec")
    scenario = os.environ.get("FAKE_RECEIPT_WAIT")
    clock = simulate_receipt_wait(worker_root, scenario) if scenario else nullcontext()
    if "FAKE_SCREENSHOT_WAIT" in os.environ:
        clock = simulate_screenshot_wait(worker_root, os.environ["FAKE_SCREENSHOT_WAIT"])
    with patch("pathlib.Path", side_effect=isolated_path), clock:
        if start and os.environ.get("FAKE_DROP_START_REPLY") == "1":
            with redirect_stdout(io.StringIO()) as reply:
                exec(worker, {"__name__": "__main__"})
            try:
                (worker_root / "fake-dropped-start-reply").touch(exist_ok=False)
            except FileExistsError:
                print(reply.getvalue(), end="")
            else:
                sys.exit(255)
        else:
            exec(worker, {"__name__": "__main__"})


class SessionTests(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name).resolve()
        self.worker = self.root / "worker"

    @contextmanager
    def running_ui(self, *args, env=None):
        transport = [sys.executable, __file__, "--fake-ssh", str(self.worker)]
        command = [sys.executable, CLIENT, self.root / "output", *transport, "--", *args]
        with subprocess.Popen(command, env=env, stdout=subprocess.PIPE, stderr=subprocess.PIPE,
                              text=True, start_new_session=True) as process:
            try:
                yield process
            finally:
                if process.poll() is None:
                    os.killpg(process.pid, signal.SIGKILL)

    def finish_ui(self, process):
        stdout, stderr = process.communicate(timeout=15)
        return subprocess.CompletedProcess(process.args, process.returncode, stdout, stderr)

    def ui(self, *args, env=None):
        with self.running_ui(*args, env=env) as process:
            return self.finish_ui(process)

    def test_only_matching_id_can_use_active_session(self):
        session = self.worker / CURRENT
        session.mkdir(parents=True, mode=0o700)
        self.worker.chmod(0o700)
        (self.worker / "active").symlink_to(session)
        (session / "pid").write_text(str(os.getpid()))

        discovery = self.ui("status")
        self.assertEqual(discovery.returncode, 0, discovery.stderr)
        self.assertEqual(json.loads(discovery.stdout), {"session": CURRENT})

        actions = [
            ("observe",), ("click", "--id", "target"), ("read", "--text", "Target"),
            ("type", "text"), ("key", "a"), ("relaunch",), ("stop",), ("abort",),
        ]
        for action in actions:
            with self.subTest(action=action):
                bare = self.ui(*action)
                self.assertEqual(bare.returncode, 1, bare.stderr)
                self.assertIn("Expected a session ID", bare.stderr)

        for action in [("status",), *actions]:
            with self.subTest(action=action):
                stale = self.ui("--session", OLD, *action)
                self.assertEqual(stale.returncode, 1, stale.stderr)
                self.assertEqual(stale.stderr.strip(), f"Expected session {OLD} but active session is {CURRENT}")

        scoped = self.ui("--session", CURRENT, "status")
        self.assertEqual(scoped.returncode, 0, scoped.stderr)
        self.assertEqual(json.loads(scoped.stdout), {
            "session": CURRENT, "alive": True, "request": 0, "receipt": None, "log": str(session / "log"),
        })

    def test_status_reports_the_last_request_and_whether_it_has_a_receipt(self):
        session = self.worker / CURRENT
        session.mkdir(parents=True, mode=0o700)
        self.worker.chmod(0o700)
        (self.worker / "active").symlink_to(session)
        (session / "driver").write_text("2")
        (session / "pid").write_text(str(os.getpid()))
        output = self.root / "test-output"
        output.mkdir()
        (session / "log").write_text("E2E_TEST_OUTPUT %s\n" % output)
        (session / "request-1").write_text('["type", "a"]')
        (output / "receipt-1").write_text('{"ok": "ok"}')

        answered = self.ui("--session", CURRENT, "status")
        self.assertEqual(answered.returncode, 0, answered.stderr)
        self.assertEqual(json.loads(answered.stdout), {
            "session": CURRENT, "alive": True, "request": 1, "receipt": {"ok": "ok"},
            "outcome": "answered", "log": str(session / "log"),
        })

        (session / "request-2").write_text('["type", "b"]')
        unknown = self.ui("--session", CURRENT, "status")
        self.assertEqual(json.loads(unknown.stdout), {
            "session": CURRENT, "alive": True, "request": 2, "receipt": None,
            "outcome": "unknown", "log": str(session / "log"),
        })

    def test_input_after_the_test_runner_ended_is_refused_with_stop(self):
        session = self.worker / CURRENT
        session.mkdir(parents=True, mode=0o700)
        self.worker.chmod(0o700)
        (self.worker / "active").symlink_to(session)
        (session / "driver").write_text("2")
        (session / "ended").touch()
        (session / "request-1").write_text('["type", "a"]')

        refused = self.ui("--session", CURRENT, "type", "b")
        self.assertEqual(refused.returncode, 1, refused.stderr)
        self.assertEqual(refused.stdout, "")
        self.assertEqual(refused.stderr.strip(),
                         f"Test runner ended; run e2e ui --session {CURRENT} stop to collect evidence; "
                         "add --quit to quit the app, which may still be running")

    def test_the_failure_that_ended_the_test_runner_is_named(self):
        failure = "Element Button, {{299.0, 1379.0}, {82.0, 32.0}}, identifier: 'off', title: 'off' is not hittable"
        logged = FAILED_TEST_LOG % failure
        session = self.session_waiting_for_its_first_request()
        ending = dict(os.environ, FAKE_RECEIPT_WAIT="end", FAKE_END_LOG=logged)
        ended = self.ui("--session", CURRENT, "click", "--id", "off", env=ending)
        self.assertEqual((ended.returncode, ended.stdout), (1, ""))
        self.assertEqual(ended.stderr, f"Action outcome unknown; Test runner ended: {failure}; "
                         "inspect status for this session before issuing another action\n")

        refused = self.ui("--session", CURRENT, "type", "b")
        self.assertEqual(refused.returncode, 1, refused.stderr)
        self.assertEqual(refused.stderr.strip(),
                         f"Test runner ended: {failure}; run e2e ui --session {CURRENT} stop to collect evidence; "
                         "add --quit to quit the app, which may still be running")
        structured = self.ui("--json-refusals", "[]", "--session", CURRENT, "type", "b")
        self.assertEqual(json.loads(structured.stdout)["refusal"], {"code": "runner_ended", "message": f"Test runner ended: {failure}"})
        self.assertEqual(json.loads(self.ui("--session", CURRENT, "status").stdout)["failure"], failure)

        expected_issue = "/tmp/ProofTests/WorkerDriver.swift:190: error: -[ProofTests.WorkerDriver testDriveWorkerDesktop] : No screenshot\n"
        for log, failure in [
            (FAILED_TEST_LOG % "title: '\x1b[31mred\x9b' is not hittable", "title: '?[31mred?' is not hittable"),
            (FAILED_TEST_LOG % "label: 'first line\nsecond line' is not hittable", "label: 'first line second line' is not hittable"),
            (expected_issue + FAILED_TEST_LOG % "'off' is not hittable", "'off' is not hittable"),
            (FAILED_TEST_LOG.replace("    t =     5.00s Tear Down\n", "") % "'off' is not hittable", "'off' is not hittable"),
        ]:
            with self.subTest(log=log):
                (session / "log").write_text(log)
                self.assertEqual(json.loads(self.ui("--session", CURRENT, "status").stdout)["failure"], failure)

    def test_a_runner_that_ended_without_a_failed_test_names_no_failure(self):
        passed = (FAILED_TEST_LOG % "Failed to capture a screenshot").replace("' failed ", "' passed ")
        for name, log in (("no-issue", ""), ("expected-issue", passed)):
            with self.subTest(log=log):
                self.session_waiting_for_its_first_request(name)
                ended = self.ui("--session", CURRENT, "type", "a", env=dict(os.environ, FAKE_RECEIPT_WAIT="end", FAKE_END_LOG=log))
                self.assertEqual(ended.stderr, "Action outcome unknown; inspect status for this session before issuing another action\n")
                self.assertNotIn("failure", json.loads(self.ui("--session", CURRENT, "status").stdout))

    def test_structured_ended_refusal_preserves_requests_and_recovers_the_archive(self):
        prefix = ["e2e", "ui", "--session", CURRENT]
        stop = {"kind": "command", "argv": [*prefix, "stop"],
                "purpose": "Collect evidence from the ended test runner; add --quit to quit the app, which may still be running", "destructive": False,
                "when": "same_request_ended"}
        for outcome in (None, "answered", "unknown"):
            with self.subTest(outcome=outcome):
                self.worker = self.root / f"worker-{outcome}"
                session = self.worker / CURRENT
                session.mkdir(parents=True, mode=0o700)
                self.worker.chmod(0o700)
                (self.worker / "active").symlink_to(session)
                (session / "driver").write_text("3")
                (session / "ended").touch()
                output = self.worker / "test-output"
                output.mkdir()
                (session / "log").write_text(f"E2E_TEST_OUTPUT {output}\n")
                if outcome is not None:
                    (session / "request-1").write_text('["type", "a"]')
                if outcome == "answered":
                    (output / "receipt-1").write_text('{"ok": "ok"}')

                refused = self.ui("--json-refusals", "[]", "--session", CURRENT, "observe", "--tree-only")
                self.assertEqual(refused.returncode, 1, refused.stderr)
                self.assertEqual(refused.stderr, "")
                expected = {
                    "refusal": {"code": "runner_ended", "message": "Test runner ended"},
                    "session": CURRENT, "request": 0 if outcome is None else 1, "submitted": False,
                    "cwd": str(Path.cwd()), "actions": [stop],
                }
                if outcome is not None:
                    expected["outcome"] = outcome
                if outcome == "unknown":
                    expected["actions"] = [
                        {"kind": "command", "argv": [*prefix, "status"],
                         "purpose": "Check for the receipt for request 1", "destructive": False,
                         "when": "always"},
                        {"kind": "inspect_app", "purpose": "Inspect the app on the worker to verify the effect of request 1",
                         "destructive": False, "when": "request_unresolved"},
                        stop,
                    ]
                reply = json.loads(refused.stdout)
                self.assertEqual(reply, expected)
                requests = [] if outcome is None else ["request-1"]
                self.assertEqual(sorted(path.name for path in session.glob("request-*")), requests)

                recovered = self.ui(*reply["actions"][-1]["argv"][2:])
                self.assertEqual(recovered.returncode, 0, recovered.stderr)
                archive = self.root / "output" / "sessions" / CURRENT / "session.tar.gz"
                self.assertEqual(json.loads(recovered.stdout), {"session": CURRENT, "evidence": str(archive)})
                with tarfile.open(archive) as evidence:
                    self.assertIn("./ended", evidence.getnames())
                    self.assertEqual([name for name in evidence.getnames() if name.startswith("./request-")],
                                     [f"./{name}" for name in requests])
                    if requests:
                        with evidence.extractfile("./request-1") as original:
                            self.assertEqual(json.load(original), ["type", "a"])
                    self.assertEqual("test-output/receipt-1" in evidence.getnames(), outcome == "answered")
                self.assertEqual(json.loads(self.ui("status").stdout), {"session": None})

    def test_input_after_a_request_without_receipt_is_refused_with_status(self):
        session = self.worker / CURRENT
        session.mkdir(parents=True, mode=0o700)
        self.worker.chmod(0o700)
        (self.worker / "active").symlink_to(session)
        (session / "driver").write_text("2")
        (session / "pid").write_text(str(os.getpid()))
        (session / "request-1").write_text('["type", "a"]')

        refused = self.ui("--session", CURRENT, "type", "b")
        self.assertEqual(refused.returncode, 1, refused.stderr)
        self.assertEqual(refused.stdout, "")
        self.assertEqual(refused.stderr.strip(),
                         f"Request 1 has no receipt and its input may have reached the app; "
                         f"run e2e ui --session {CURRENT} status before retry, and if the outcome stays unknown, "
                         f"verify the app's state, then run e2e ui --session {CURRENT} abort")

    def session_waiting_for_its_first_request(self, name="worker"):
        self.worker = self.root / name
        session = self.worker / CURRENT
        session.mkdir(parents=True, mode=0o700)
        self.worker.chmod(0o700)
        (self.worker / "active").symlink_to(session)
        (session / "driver").write_text("3")
        (session / "pid").write_text(str(os.getpid()))
        (session / "cache").write_text(str(self.worker / "cache"))
        return session

    def assert_unknown_refusal(self, result, *, submitted, ended=False, session_id=CURRENT, stop=("stop",)):
        self.assertEqual(result.returncode, 1, result.stderr)
        self.assertEqual(result.stderr, "")
        prefix = ["e2e", "ui", "--session", session_id]
        actions = [
            {"kind": "command", "argv": [*prefix, "status"], "purpose": "Check for the receipt for request 1",
             "destructive": False, "when": "always"},
            {"kind": "inspect_app", "purpose": "Inspect the app on the worker to verify the effect of request 1",
             "destructive": False, "when": "request_unresolved"},
        ]
        if not ended:
            actions.append({"kind": "command", "argv": [*prefix, "abort", *stop[1:]],
                            "purpose": "End the test runner and collect evidence after inspection",
                            "destructive": True, "when": "same_request_unknown_and_alive"})
        actions.append({"kind": "command", "argv": [*prefix, *stop],
                        "purpose": "Collect evidence from the ended test runner; add --quit to quit the app, which may still be running",
                        "destructive": False, "when": "same_request_ended"})
        reply = json.loads(result.stdout)
        self.assertEqual(reply, {
            "refusal": {
                "code": "runner_ended" if ended else "missing_receipt",
                "message": "Test runner ended" if ended else "Request 1 has no receipt and its input may have reached the app",
            },
            "session": session_id, "request": 1, "outcome": "unknown", "submitted": submitted,
            "cwd": str(Path.cwd()), "actions": actions,
        })
        return reply

    def test_missing_receipt_identifies_the_submitted_request_and_leaves_it_for_status(self):
        session = self.session_waiting_for_its_first_request()
        output = self.worker / "test-output"
        output.mkdir()
        (session / "log").write_text(f"E2E_TEST_OUTPUT {output}\n")
        opted_in = ("--json-refusals", "[]", "--session", CURRENT)
        timed_out = self.ui(*opted_in, "type", "a", env=dict(os.environ, FAKE_RECEIPT_WAIT="timeout"))
        self.assert_unknown_refusal(timed_out, submitted=True)
        before = {path.name: path.read_bytes() for path in session.glob("request-*")}
        self.assertEqual(before, {"request-1": b'["type", "a"]'})

        blocked = self.ui(*opted_in, "type", "b")
        reply = self.assert_unknown_refusal(blocked, submitted=False)
        self.assertEqual({path.name: path.read_bytes() for path in session.glob("request-*")}, before)

        (output / "receipt-1").write_text('{"ok": "ok"}')
        scoped = self.ui(*reply["actions"][0]["argv"][2:])
        self.assertEqual(scoped.returncode, 0, scoped.stderr)
        self.assertEqual(json.loads(scoped.stdout), {
            "session": CURRENT, "alive": True, "request": 1, "receipt": {"ok": "ok"},
            "outcome": "answered", "log": str(session / "log"),
        })

    def test_legacy_wait_timeout_has_empty_stdout_and_its_original_diagnostic(self):
        session = self.session_waiting_for_its_first_request()
        timed_out = self.ui("--session", CURRENT, "type", "a", env=dict(os.environ, FAKE_RECEIPT_WAIT="timeout"))
        self.assertEqual(timed_out.returncode, 1, timed_out.stderr)
        self.assertEqual(timed_out.stdout, "")
        self.assertEqual(timed_out.stderr, "Action outcome unknown; inspect status for this session before issuing another action\n")
        self.assertEqual({path.name: path.read_bytes() for path in session.glob("request-*")},
                         {"request-1": b'["type", "a"]'})

    def test_runner_ending_after_an_action_is_submitted_reports_that_request(self):
        session = self.session_waiting_for_its_first_request()
        ended = self.ui("--json-refusals", "[]", "--session", CURRENT, "type", "a",
                        env=dict(os.environ, FAKE_RECEIPT_WAIT="end"))
        self.assert_unknown_refusal(ended, submitted=True, ended=True)
        self.assertEqual({path.name: path.read_bytes() for path in session.glob("request-*")},
                         {"request-1": b'["type", "a"]'})

    def test_receipt_at_wait_boundary_returns_the_usual_driver_reply(self):
        cases = [
            ("boundary", False, ("click", "--id", "missing"), {"error": "No matching element"}, 1),
            ("probe", True, ("observe",), {"tree": "window"}, 0),
        ]
        for scenario, opted_in, action, receipt, exit_code in cases:
            with self.subTest(scenario=scenario):
                session = self.session_waiting_for_its_first_request(scenario)
                options = ("--json-refusals", "[]") if opted_in else ()
                received = self.ui(*options, "--session", CURRENT, *action,
                                   env=dict(os.environ, FAKE_RECEIPT_WAIT=scenario, FAKE_WAIT_RECEIPT=json.dumps(receipt)))
                self.assertEqual(received.returncode, exit_code, received.stderr)
                self.assertEqual(received.stderr, "")
                expected = dict(receipt, session=CURRENT, request=1)
                if action == ("observe",):
                    path = self.root / "output" / "sessions" / CURRENT / "window-1.png"
                    expected["screenshot"] = str(path)
                    self.assertEqual(path.read_bytes(), b"fixture window")
                self.assertEqual(json.loads(received.stdout), expected)
                self.assertEqual(json.loads((session / "request-1").read_text()), list(action))

    def live_session(self, driver, name="worker"):
        """An active session whose driver has already written the receipt for request 1."""
        self.worker = self.root / name
        session = self.worker / CURRENT
        session.mkdir(parents=True, mode=0o700)
        self.worker.chmod(0o700)
        (self.worker / "active").symlink_to(session)
        (session / "driver").write_text(driver)
        (session / "pid").write_text(str(os.getpid()))
        output = self.worker / "test-output"
        output.mkdir()
        (session / "log").write_text("E2E_TEST_OUTPUT %s\n" % output)
        (output / "receipt-1").write_text('{"ok": "ok"}')
        return session

    def test_screenshot_flag_is_an_optional_trailing_operand_for_type(self):
        session = self.live_session("4")
        for args in [("--screenshot", "text"), ("text", "--screenshot", "--screenshot")]:
            with self.subTest(args=args):
                refused = self.ui("--session", CURRENT, "type", *args)
                self.assertEqual(refused.returncode, 1, refused.stderr)
                self.assertEqual(refused.stderr.strip(), "Invalid action arguments; see e2e ui --help")
                self.assertFalse((session / "request-1").exists())

        typed = self.ui("--session", CURRENT, "type", "--screenshot")
        self.assertEqual(typed.returncode, 0, typed.stderr)
        self.assertEqual(json.loads(typed.stdout), {"ok": "ok", "session": CURRENT, "request": 1})
        self.assertEqual(json.loads((session / "request-1").read_text()), ["type", "--screenshot"])

    def test_screenshot_flag_refuses_an_older_driver_without_consuming_a_request(self):
        session = self.live_session("3")
        refused = self.ui("--session", CURRENT, "type", "first", "--screenshot")
        self.assertEqual(refused.returncode, 1, refused.stderr)
        self.assertEqual(refused.stderr.strip(), f"Session {CURRENT} has no post-input screenshot support; "
                         "stop it, then start a new session.")
        self.assertFalse((session / "request-1").exists())

        typed = self.ui("--session", CURRENT, "type", "second")
        self.assertEqual(typed.returncode, 0, typed.stderr)
        self.assertEqual(json.loads(typed.stdout), {"ok": "ok", "session": CURRENT, "request": 1})
        self.assertEqual(json.loads((session / "request-1").read_text()), ["type", "second"])

    def test_screenshot_reply_waits_for_the_png_and_publishes_it_atomically(self):
        for scenario in ("png", "deadline", "ended_with_png"):
            with self.subTest(scenario=scenario):
                session = self.live_session("4", name=f"worker-{scenario}")
                (self.worker / "test-output" / "receipt-1").unlink()
                path = self.root / "output" / "sessions" / CURRENT / "window-1.png"
                path.parent.mkdir(parents=True, exist_ok=True)
                path.write_bytes(b"existing screenshot")
                with path.open("rb") as reader:
                    typed = self.ui("--session", CURRENT, "type", "--screenshot", "--screenshot",
                                    env=dict(os.environ, FAKE_SCREENSHOT_WAIT=scenario))
                    self.assertEqual(typed.returncode, 0, typed.stderr)
                    self.assertEqual(reader.read(), b"existing screenshot")
                self.assertEqual(json.loads((session / "request-1").read_text()),
                                 ["--screenshot", "type", "--screenshot"])
                self.assertEqual(json.loads(typed.stdout),
                                 {"ok": "ok", "session": CURRENT, "request": 1, "screenshot": str(path)})
                self.assertEqual(path.read_bytes(), WINDOW_PNG)
                self.assertEqual(list(path.parent.iterdir()), [path])

    def test_capture_timeout_preserves_the_receipt_and_blocks_new_requests_until_completion(self):
        session = self.live_session("4")
        output = self.worker / "test-output"
        (output / "receipt-1").unlink()
        typed = self.ui("--session", CURRENT, "type", "hello", "--screenshot",
                        env=dict(os.environ, FAKE_SCREENSHOT_WAIT="timeout"))
        self.assertEqual(typed.returncode, 0, typed.stderr)
        self.assertEqual(json.loads(typed.stdout), {
            "ok": "ok", "session": CURRENT, "request": 1, "screenshotError": "Screenshot capture timed out",
        })
        self.assertFalse((self.root / "output" / "sessions" / CURRENT / "window-1.png").exists())

        status = self.ui("--session", CURRENT, "status")
        self.assertEqual(status.returncode, 0, status.stderr)
        self.assertEqual(json.loads(status.stdout), {
            "session": CURRENT, "alive": True, "request": 1, "receipt": {"ok": "ok"},
            "outcome": "answered", "log": str(session / "log"),
        })
        for action in (("observe",), ("stop",), ("type", "second", "--screenshot")):
            with self.subTest(action=action):
                blocked = self.ui("--json-refusals", "[]", "--session", CURRENT, *action)
                self.assertEqual(blocked.returncode, 1, blocked.stderr)
                self.assertEqual(blocked.stdout, "")
                self.assertIn("Screenshot capture for request 1 is still in progress", blocked.stderr)
                self.assertFalse((session / "request-2").exists())

        (output / "screenshot-error-1").write_text("No window to capture")
        (output / "receipt-2").write_text('{"ok": "window tree"}')
        observed = self.ui("--session", CURRENT, "observe", "--tree-only")
        self.assertEqual(observed.returncode, 0, observed.stderr)
        self.assertEqual(json.loads(observed.stdout), {"ok": "window tree", "session": CURRENT, "request": 2})

    def test_capture_failures_return_success_and_keep_the_delivery_receipt(self):
        cases = [
            ("reported", "No window to capture"),
            ("ended", "Test runner ended before screenshot capture completed"),
            ("read", "Could not read screenshot capture:"),
            ("write", "Could not save screenshot:"),
        ]
        for scenario, error in cases:
            with self.subTest(scenario=scenario):
                session = self.live_session("4", name=f"worker-{scenario}")
                output = self.worker / "test-output"
                path = self.root / "output" / "sessions" / CURRENT / "window-1.png"
                env = None
                if scenario == "reported":
                    (output / "screenshot-error-1").write_text(error)
                elif scenario == "ended":
                    (session / "cache").write_text(str(self.worker / "cache"))
                    (output / "receipt-1").unlink()
                    env = dict(os.environ, FAKE_SCREENSHOT_WAIT="ended")
                elif scenario == "read":
                    (output / "window-1.png").mkdir()
                elif scenario == "write":
                    (output / "window-1.png").write_bytes(WINDOW_PNG)
                    path.mkdir(parents=True)

                typed = self.ui("--session", CURRENT, "type", "hello", "--screenshot", env=env)
                self.assertEqual(typed.returncode, 0, typed.stderr)
                reply = json.loads(typed.stdout)
                self.assertTrue(reply.pop("screenshotError").startswith(error))
                self.assertEqual(reply, {"ok": "ok", "session": CURRENT, "request": 1})
                self.assertFalse(path.is_file())
                if path.parent.exists():
                    self.assertEqual(list(path.parent.iterdir()), [path])
                    self.assertEqual(list(path.iterdir()), [])
                status = self.ui("--session", CURRENT, "status")
                self.assertEqual(status.returncode, 0, status.stderr)
                self.assertEqual(json.loads(status.stdout), {
                    "session": CURRENT, "alive": scenario != "ended", "request": 1,
                    "receipt": {"ok": "ok"}, "outcome": "answered", "log": str(session / "log"),
                })

    def test_screenshot_requests_keep_complete_operands_and_point_normalization(self):
        requests = [
            (("click", "--id", "--screenshot"), ["click", "--id", "--screenshot"]),
            (("click", "--text", "--screenshot"), ["click", "--text", "--screenshot"]),
            (("click", "--text", "--screenshot", "--screenshot"), ["--screenshot", "click", "--text", "--screenshot"]),
            (("click", "--secondary", "--point", "10", "20.50", "--screenshot"),
             ["--screenshot", "click", "--secondary", "--point", "10.0", "20.5"]),
            (("key", "cmd+x", "--screenshot"), ["--screenshot", "key", "cmd+x"]),
            (("drag", "--from", "12", "30", "--to", "45", "30", "--screenshot"),
             ["--screenshot", "drag", "--from", "12.0", "30.0", "--to", "45.0", "30.0"]),
        ]
        for index, (action, request) in enumerate(requests):
            with self.subTest(action=action):
                session = self.live_session("4", name=f"worker-{index}")
                png = WINDOW_PNG + bytes([index])
                (self.worker / "test-output" / "window-1.png").write_bytes(png)
                result = self.ui("--session", CURRENT, *action)
                self.assertEqual(result.returncode, 0, result.stderr)
                self.assertEqual(json.loads((session / "request-1").read_text()), request)
                reply = {"ok": "ok", "session": CURRENT, "request": 1}
                if request[0] == "--screenshot":
                    path = self.root / "output" / "sessions" / CURRENT / "window-1.png"
                    reply["screenshot"] = str(path)
                    self.assertEqual(path.read_bytes(), png)
                self.assertEqual(json.loads(result.stdout), reply)

    def test_worker_refuses_a_misplaced_or_repeated_screenshot_flag(self):
        session = self.live_session("4")
        for action in [
            ("click", "--screenshot", "--secondary", "--id", "Row"),
            ("click", "--secondary", "--text", "Row", "--screenshot", "--screenshot"),
            ("click", "--point", "10", "--screenshot"),
            ("key", "--screenshot", "cmd+x"),
            ("key", "cmd+x", "--screenshot", "--screenshot"),
            ("drag", "--from", "12", "30", "--screenshot", "--to", "45", "30"),
            ("drag", "--from", "12", "30", "--to", "45", "30", "--screenshot", "--screenshot"),
            ("read", "--text", "Row", "--screenshot"),
        ]:
            with self.subTest(action=action):
                rejected = self.ui("--session", CURRENT, *action)
                self.assertEqual(rejected.returncode, 1, rejected.stderr)
                self.assertEqual(rejected.stdout, "")
                self.assertEqual(rejected.stderr.strip(), "Invalid action arguments; see e2e ui --help")
                self.assertFalse((session / "request-1").exists())

    def test_screenshot_after_a_selector_error_preserves_the_error_and_leaves_the_driver_available(self):
        session = self.live_session("4")
        output = self.worker / "test-output"
        receipt = {"error": 'Found 0 matches for --id "Missing"'}
        (output / "receipt-1").write_text(json.dumps(receipt))
        click = self.ui("--session", CURRENT, "click", "--id", "Missing", "--screenshot")
        self.assertEqual(click.returncode, 1, click.stderr)
        self.assertEqual(click.stderr, "")
        self.assertEqual(json.loads(click.stdout), dict(receipt, session=CURRENT, request=1))
        self.assertFalse((self.root / "output" / "sessions" / CURRENT / "window-1.png").exists())
        self.assertFalse((output / "screenshot-error-1").exists())

        status = self.ui("--session", CURRENT, "status")
        self.assertEqual(status.returncode, 0, status.stderr)
        self.assertEqual(json.loads(status.stdout), {
            "session": CURRENT, "alive": True, "request": 1, "receipt": receipt,
            "outcome": "answered", "log": str(session / "log"),
        })
        (output / "receipt-2").write_text('{"ok": "window tree"}')
        observed = self.ui("--session", CURRENT, "observe", "--tree-only")
        self.assertEqual(observed.returncode, 0, observed.stderr)
        self.assertEqual(json.loads(observed.stdout), {"ok": "window tree", "session": CURRENT, "request": 2})

    def test_click_writes_the_request_the_driver_reads(self):
        requests = [
            (("click", "--id", "Row"), ["click", "--id", "Row"]),
            (("click", "--point", "10", "20.5"), ["click", "--point", "10.0", "20.5"]),
            (("click", "--secondary", "--id", "Row"), ["click", "--secondary", "--id", "Row"]),
            (("click", "--secondary", "--text", "Revert"), ["click", "--secondary", "--text", "Revert"]),
            (("click", "--secondary", "--point", "10", "20.5"), ["click", "--secondary", "--point", "10.0", "20.5"]),
        ]
        for number, (action, request) in enumerate(requests):
            with self.subTest(action=action):
                session = self.live_session("3", name="worker-%d" % number)
                sent = self.ui("--session", CURRENT, *action)
                self.assertEqual(sent.returncode, 0, sent.stderr)
                self.assertEqual(json.loads((session / "request-1").read_text()), request)

    def test_worker_refuses_a_misplaced_or_repeated_secondary_flag(self):
        session = self.live_session("3")
        for action in [
            ("read", "--secondary", "--id", "Row"),
            ("click", "--id", "Row", "--secondary"),
            ("click", "--secondary", "--secondary", "--id", "Row"),
            ("click", "--secondary"),
        ]:
            with self.subTest(action=action):
                refused = self.ui("--session", CURRENT, *action)
                self.assertEqual(refused.returncode, 1, refused.stderr)
                self.assertEqual(refused.stderr.strip(), "Invalid action arguments; see e2e ui --help")
                self.assertFalse((session / "request-1").exists())

    def test_a_session_started_by_0_8_refuses_a_secondary_click(self):
        session = self.live_session("2")
        refused = self.ui("--session", CURRENT, "click", "--secondary", "--id", "Row")
        self.assertEqual(refused.returncode, 1, refused.stderr)
        self.assertEqual(refused.stderr.strip(), f"Session {CURRENT} was started by e2e 0.8, whose driver has no "
                         "secondary click; stop it, then start a new session.")
        self.assertFalse((session / "request-1").exists())

    def test_key_presses_navigation_keys_with_and_without_modifiers(self):
        for number, chord in enumerate(("up", "down", "left", "right", "home", "end", "pageup", "pagedown",
                                        "cmd+opt+down", "cmd+ctrl+up")):
            with self.subTest(chord=chord):
                session = self.live_session("6", name="worker-%d" % number)
                pressed = self.ui("--session", CURRENT, "key", chord)
                self.assertEqual(pressed.returncode, 0, pressed.stderr)
                self.assertEqual(json.loads((session / "request-1").read_text()), ["key", chord])

    def test_a_session_started_by_an_older_driver_refuses_navigation_keys_and_still_presses_others(self):
        session = self.live_session("5")
        for action in (("key", "up"), ("key", "cmd+opt+down"), ("key", "cmd+opt+down", "--screenshot")):
            with self.subTest(action=action):
                refused = self.ui("--session", CURRENT, *action)
                self.assertEqual(refused.returncode, 1, refused.stderr)
                self.assertEqual(refused.stderr.strip(), f"Session {CURRENT} was started by an older e2e, whose driver "
                                 f"cannot press {action[1]}; stop it, then start a new session.")
                self.assertFalse((session / "request-1").exists())
        self.assertEqual(self.ui("--session", CURRENT, "key", "cmd+d").returncode, 0)

    def test_hover_writes_the_request_the_driver_reads(self):
        line = ("--from", "12", "30.5", "--to", "45", "30")
        sent = ("--from", "12.0", "30.5", "--to", "45.0", "30.0")
        for number, (operands, request) in enumerate([
            (("--id", "Row"), ["hover", "--id", "Row"]),
            (("--text", "--screenshot"), ["hover", "--text", "--screenshot"]),
            (("--point", "10", "20.50"), ["hover", "--point", "10.0", "20.5"]),
            (("--point", "10", "20.50", "--screenshot"), ["--screenshot", "hover", "--point", "10.0", "20.5"]),
            (line, ["hover", *sent, "--steps", "10"]),
            ((*line, "--screenshot"), ["--screenshot", "hover", *sent, "--steps", "10"]),
            (("--from", " 12", "3_0.5", "--to", "45", "3e1"), ["hover", *sent, "--steps", "10"]),
            ((*line, "--steps", "1"), ["hover", *sent, "--steps", "1"]),
            ((*line, "--steps", "100", "--screenshot"), ["--screenshot", "hover", *sent, "--steps", "100"]),
        ]):
            with self.subTest(operands=operands):
                session = self.live_session("7", name="worker-%d" % number)
                (self.worker / "test-output" / "window-1.png").write_bytes(WINDOW_PNG)
                hovered = self.ui("--session", CURRENT, "hover", *operands)
                self.assertEqual(hovered.returncode, 0, hovered.stderr)
                self.assertEqual(json.loads((session / "request-1").read_text()), request)

    def test_worker_refuses_malformed_hover_operands(self):
        session = self.live_session("7")
        line = ("--from", "12", "30.5", "--to", "45", "30")
        for operands in [
            (), ("--point", "10"), ("--point", "10", "inf"), ("--secondary", "--id", "Row"), line[:3], (*line[:5], "x"),
            (*line, "--steps"), (*line, "--steps", "0"), (*line, "--steps", "101"), (*line, "--steps", "2.5"), (*line, "--steps", "05"),
            (*line, "--pace", "2"), ("--steps", "2", *line), ("--id", "Row", "--steps", "2"),
        ]:
            with self.subTest(operands=operands):
                refused = self.ui("--session", CURRENT, "hover", *operands)
                self.assertEqual(refused.returncode, 1, refused.stderr)
                self.assertEqual(refused.stderr.strip(), "Invalid action arguments; see e2e ui --help")
                self.assertFalse((session / "request-1").exists())

    def test_scroll_writes_the_request_the_driver_reads(self):
        for number, (operands, request) in enumerate([
            (("--id", "Row", "--by", "0", "-10000"), ["scroll", "--id", "Row", "--by", "0", "-10000"]),
            (("--text", "--by", "--by", "10000", "0"), ["scroll", "--text", "--by", "--by", "10000", "0"]),
            (("--point", "10", "20.50", "--by", "-5", "120", "--screenshot"),
             ["--screenshot", "scroll", "--point", "10.0", "20.5", "--by", "-5", "120"]),
        ]):
            with self.subTest(operands=operands):
                session = self.live_session("8", name="worker-%d" % number)
                (self.worker / "test-output" / "window-1.png").write_bytes(WINDOW_PNG)
                scrolled = self.ui("--session", CURRENT, "scroll", *operands)
                self.assertEqual(scrolled.returncode, 0, scrolled.stderr)
                self.assertEqual(json.loads((session / "request-1").read_text()), request)

    def test_a_newly_started_session_takes_a_scroll(self):
        started = self.ui(*KEYED_START, env=self.start_environment())
        self.assertEqual(started.returncode, 0, started.stderr)
        session_id = json.loads(started.stdout)["session"]
        session = self.worker / session_id
        wait_for((session / "ended").exists, "the fake runner to end")
        # This process stands in for a runner that is alive and answers.
        (session / "ended").unlink()
        (session / "pid").write_text(str(os.getpid()))
        output = Path((session / "log").read_text().split("E2E_TEST_OUTPUT ")[1].splitlines()[0])
        (output / "receipt-1").write_text('{"ok": "ok"}')
        scrolled = self.ui("--session", session_id, "scroll", "--id", "Row", "--by", "0", "-10")
        self.assertEqual(scrolled.returncode, 0, scrolled.stderr)

    def test_worker_refuses_malformed_scroll_operands_and_amounts_beyond_the_limit(self):
        session = self.live_session("8")
        row = ("--id", "Row")
        for operands in [
            (), row, ("--by", "0", "-10"), (*row, "--by", "-10"), (*row, "--to", "0", "-10"), ("--point", "10", "--by", "0", "-10"),
            ("--secondary", *row, "--by", "0", "-10"), ("--from", "1", "2", "--to", "3", "4", "--by", "0", "-10"),
            *((*row, "--by", *amounts) for amounts in [("0", "10001"), ("-10001", "0"), ("0", "-1e10"), ("0", "1.5"),
                                                       ("0", "99999"), ("0", "+5"), ("0", "nan"), ("0", "5\n"), ("0", "")]),
        ]:
            with self.subTest(operands=operands):
                refused = self.ui("--session", CURRENT, "scroll", *operands)
                self.assertEqual(refused.returncode, 1, refused.stderr)
                self.assertEqual(refused.stderr.strip(), "Invalid action arguments; see e2e ui --help")
                self.assertFalse((session / "request-1").exists())

    def test_a_session_started_by_an_older_driver_refuses_to_scroll(self):
        session = self.live_session("7")
        for operands in (("--id", "Row", "--by", "0", "-10"), ("--point", "1", "2", "--by", "0", "-10", "--screenshot")):
            with self.subTest(operands=operands):
                refused = self.ui("--session", CURRENT, "scroll", *operands)
                self.assertEqual(refused.returncode, 1, refused.stderr)
                self.assertEqual(refused.stderr.strip(), f"Session {CURRENT} was started by an older e2e, whose driver "
                                 "cannot scroll; stop it, then start a new session.")
                self.assertFalse((session / "request-1").exists())

    def test_a_session_started_by_an_older_driver_refuses_to_hover(self):
        session = self.live_session("6")
        for operands in (("--id", "Row"), ("--point", "1", "2", "--screenshot"), ("--from", "1", "2", "--to", "3", "4")):
            with self.subTest(operands=operands):
                refused = self.ui("--session", CURRENT, "hover", *operands)
                self.assertEqual(refused.returncode, 1, refused.stderr)
                self.assertEqual(refused.stderr.strip(), f"Session {CURRENT} was started by an older e2e, whose driver "
                                 "cannot hover; stop it, then start a new session.")
                self.assertFalse((session / "request-1").exists())

    def test_a_session_started_by_an_older_driver_refuses_to_quit_the_app(self):
        session = self.live_session("4")
        refused = self.ui("--session", CURRENT, "stop", "--quit")
        self.assertEqual(refused.returncode, 1, refused.stderr)
        self.assertEqual(refused.stderr.strip(), f"Session {CURRENT} was started by an older e2e, whose driver cannot "
                         "quit the app; stop it without --quit.")
        self.assertFalse((session / "request-1").exists())

    def test_stop_quit_ends_the_session_and_reports_an_app_that_did_not_quit(self):
        for index, (receipt, expected) in enumerate([
            ({"ok": "ok"}, {"ok": "ok", "request": 1}),
            (None, {"quitError": NO_APP_RECORD}),
        ]):
            with self.subTest(receipt=receipt):
                session = self.session_waiting_for_its_first_request(name=f"worker-{index}")
                (session / "driver").write_text("5")
                output = self.worker / "test-output"
                output.mkdir()
                (session / "log").write_text(f"E2E_TEST_OUTPUT {output}\n")
                with self.running_ui("--session", CURRENT, "stop", "--quit") as stop:
                    wait_for((session / "request-1").exists, "the stop request")
                    self.assertEqual(json.loads((session / "request-1").read_text()), ["stop", "--quit"])
                    if receipt:
                        pending = output / "pending"
                        pending.write_text(json.dumps(receipt))
                        pending.replace(output / "receipt-1")
                    (session / "ended").touch()
                    stopped = self.finish_ui(stop)
                self.assertEqual(stopped.returncode, 0, stopped.stderr)
                archive = self.root / "output/sessions" / CURRENT / "session.tar.gz"
                self.assertEqual(json.loads(stopped.stdout),
                                 {"session": CURRENT, "evidence": str(archive), **expected})
                self.assertTrue(archive.is_file())
                self.assertEqual(json.loads(self.ui("status").stdout), {"session": None})

    def test_stop_waits_for_a_test_runner_that_already_answered_a_stop(self):
        for index, request in enumerate((["stop"], ["stop", "--quit"])):
            with self.subTest(request=request):
                session = self.live_session("5", name=f"worker-{index}")
                (session / "request-1").write_text(json.dumps(request))
                refused = self.ui("--session", CURRENT, "stop", "--quit")
                self.assertEqual(refused.returncode, 1, refused.stderr)
                self.assertEqual(refused.stderr.strip(), "Test runner is shutting down; retry stop")
                self.assertFalse((session / "request-2").exists())

    def test_structured_refusal_of_stop_quit_repeats_quit_in_its_recovery(self):
        session = self.session_waiting_for_its_first_request()
        (session / "driver").write_text("5")
        (session / "request-1").write_text('["type", "a"]')
        refused = self.ui("--json-refusals", "[]", "--session", CURRENT, "stop", "--quit")
        self.assert_unknown_refusal(refused, submitted=False, stop=("stop", "--quit"))

    def ended_session_of_an_app(self, name, app):
        """A session whose test runner has ended after launching `app`, a dict with its pid and executable."""
        session = self.live_session("5", name=name)
        (session / "cache").write_text(str(self.worker / "cache"))
        (session / "request-1").write_text('["type", "a"]')
        (session / "ended").touch()
        if app:
            (self.worker / "test-output/app").write_text(json.dumps(app))

    def test_quit_after_the_test_runner_ended_ends_only_the_process_the_session_launched(self):
        for action in ("stop", "abort"):
            for index, (flags, executable, recorded, quits) in enumerate([
                (["--quit"], "/bin/sleep", "after launch", True),
                ([], "/bin/sleep", "after launch", False),
                (["--quit"], "/bin/cat", "after launch", False),
                (["--quit"], "/bin/sleep", "before launch", False),
            ]):
                with self.subTest(action=action, flags=flags, executable=executable, recorded=recorded), \
                        subprocess.Popen(["/bin/sleep", "60"]) as app:
                    try:
                        self.ended_session_of_an_app(f"{action}-{index}", {"pid": app.pid, "executable": executable})
                        if recorded == "before launch":
                            os.utime(self.worker / "test-output/app", (time.time() - 60,) * 2)
                        ended = self.ui("--session", CURRENT, action, *flags)
                        self.assertEqual(ended.returncode, 0, ended.stderr)
                        reply = json.loads(ended.stdout)
                        self.assertNotIn("quitError", reply)
                        self.assertTrue(Path(reply["evidence"]).is_file())
                        self.assertEqual(json.loads(self.ui("status").stdout), {"session": None})
                        if quits:
                            self.assertEqual(app.wait(timeout=5), -signal.SIGKILL)
                        else:
                            self.assertIsNone(app.poll())
                    finally:
                        app.kill()

    def test_quit_of_an_unknown_process_ends_the_session_with_a_quit_error(self):
        for action in ("stop", "abort"):
            with self.subTest(action=action):
                self.ended_session_of_an_app(action, None)
                ended = self.ui("--session", CURRENT, action, "--quit")
                self.assertEqual(ended.returncode, 0, ended.stderr)
                self.assertEqual(json.loads(ended.stdout)["quitError"], NO_APP_RECORD)
                self.assertEqual(json.loads(self.ui("status").stdout), {"session": None})

    def test_check_and_start_refuse_a_locked_screen(self):
        env = self.start_environment(screen_locked=True)
        for arguments in (("check",), KEYED_START):
            with self.subTest(arguments=arguments):
                refused = self.ui(*arguments, env=env)
                self.assertEqual((refused.returncode, refused.stdout), (1, ""))
                self.assertEqual(refused.stderr.splitlines()[-1], "The worker's screen is locked; unlock it, and turn off the "
                                 "password after sleep or screen saver in System Settings > Lock Screen")
        self.assertEqual(json.loads(self.ui("status", env=env).stdout), {"session": None})

    def test_check_passes_when_the_screen_state_cannot_be_read(self):
        env = self.start_environment()
        for answer in (b"", b'<?xml version="1.0"?><plist><dict>', plistlib.dumps({"IOConsoleUsers": 1}),
                       plistlib.dumps({"IOConsoleUsers": ["someone"]})):
            with self.subTest(answer=answer):
                (self.root / "ioreg.plist").write_bytes(answer)
                checked = self.ui("check", env=env)
                self.assertEqual((checked.returncode, checked.stderr), (0, ""))
                self.assertEqual(json.loads(checked.stdout), {"xcode": "Fake Xcode"})

    def test_check_warns_about_settings_that_a_session_can_start_with(self):
        env = self.start_environment()
        self.assertEqual(json.loads(self.ui("check", env=env).stdout), {"xcode": "Fake Xcode"})
        user = subprocess.check_output(["id", "-un"], text=True).strip()
        automation = ("UI automation on the worker asks for a password; run `automationmodetool "
                      "enable-automationmode-without-authentication` on the worker as an administrator")
        autologin = (f"The worker does not sign in {user} automatically, so UI tests fail after a restart until someone "
                     f"signs in; choose {user} for automatic login in System Settings > Users & Groups; "
                     "FileVault must be off for it")
        for settings, warnings in [
            ({"FAKE_AUTOMATION": "requires"}, [automation]),
            ({"FAKE_AUTOLOGIN": ""}, [autologin]),
            ({"FAKE_AUTOLOGIN": "someone-else"}, [autologin]),
        ]:
            with self.subTest(settings=settings):
                checked = self.ui("check", env=dict(env, **settings))
                self.assertEqual(checked.returncode, 0, checked.stderr)
                self.assertEqual(json.loads(checked.stdout), {"xcode": "Fake Xcode", "warnings": warnings})
        started = self.ui(*KEYED_START, env=dict(env, FAKE_AUTOMATION="requires", FAKE_AUTOLOGIN=""))
        self.assertEqual(started.returncode, 0, started.stderr)

    def start_environment(self, screen_locked=False):
        login = {"kCGSSessionOnConsoleKey": True}
        if screen_locked:
            login["CGSSessionScreenIsLocked"] = True
        (self.root / "ioreg.plist").write_bytes(plistlib.dumps({"IOConsoleUsers": [login]}))
        tools = self.root / "bin"
        tools.mkdir()
        stubs = {
            "stat": 'id -un',
            "ps": ':',
            "ioreg": f"cat {shlex.quote(str(self.root / 'ioreg.plist'))}",
            "automationmodetool": 'echo "This device ${FAKE_AUTOMATION:-DOES NOT REQUIRE} user authentication to enable Automation Mode."',
            "defaults": 'echo "${FAKE_AUTOLOGIN-$(id -un)}"',
            "xcodebuild": f"exec {shlex.quote(sys.executable)} {shlex.quote(__file__)} --fake-xcodebuild \"$@\"",
        }
        for name, body in stubs.items():
            tool = tools / name
            tool.write_text("#!/bin/sh\n" + body + "\n")
            tool.chmod(0o700)

        return dict(os.environ, PATH=str(tools) + os.pathsep + os.environ["PATH"],
                    FAKE_LAUNCH_LOG=str(self.root / "launches"), FAKE_OUTPUT_ROOT=str(self.root))

    def worker_lock_is_held(self):
        with (self.worker / "lock").open("a") as lock:
            try:
                fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
            except BlockingIOError:
                return True
        return False

    def screen_is_held(self):
        directory = screen_lock_directory(self.worker)
        directory.mkdir(exist_ok=True)
        with (directory / "screen.lock").open("a") as screen:
            try:
                fcntl.flock(screen, fcntl.LOCK_EX | fcntl.LOCK_NB)
            except BlockingIOError:
                return True
        return False

    def test_start_refuses_a_held_screen_and_names_its_holder(self):
        directory = screen_lock_directory(self.worker)
        directory.mkdir(parents=True)
        (directory / "screen.holder").write_text("run on /Users/runner/work/app since 2026-12-13T10:00:00.000Z from host mac\n")
        with (directory / "screen.lock").open("a") as screen:
            fcntl.flock(screen, fcntl.LOCK_EX)
            refused = self.ui("start", "--bundle-id", "com.apple.TextEdit", env=self.start_environment())

        self.assertEqual(refused.returncode, 75, refused.stderr)
        self.assertEqual(refused.stdout, "")
        self.assertIn("worker busy: screen held by run on /Users/runner/work/app since 2026-12-13T10:00:00.000Z "
                      "from host mac; retry when it ends", refused.stderr)
        self.assertFalse((self.root / "launches").exists())

    def test_a_session_holds_the_screen_until_its_test_runner_ends(self):
        readiness = self.root / "waiting-for-readiness"
        env = dict(self.start_environment(), FAKE_READINESS_GATE=str(readiness))
        with self.running_ui("start", "--bundle-id", "com.apple.TextEdit", env=env) as start:
            wait_for(readiness.exists, "the test runner to reach the readiness gate")
            session = (self.worker / "active").resolve().name
            self.assertTrue(self.screen_is_held(), "the session does not hold the screen")
            holder = (screen_lock_directory(self.worker) / "screen.holder").read_text()
            self.assertRegex(holder, r"^ui session %s since 20\d\d-\d\d-\d\dT[0-9:.]+Z from host .+\n$" % session)
            readiness.with_suffix(".resume").touch()
            started = self.finish_ui(start)

        self.assertEqual(started.returncode, 0, started.stderr)
        wait_for(lambda: (self.worker / session / "ended").exists(), "the test runner to end")
        wait_for(lambda: not self.screen_is_held(), "the screen to be freed")

    def assert_start_recovery(self, result, session):
        self.assertEqual(result.returncode, 1, result.stderr)
        self.assertEqual(result.stdout, "")
        self.assertIn(f"Startup incomplete for session {session}", result.stderr)
        self.assertIn(f"e2e ui --session {session} status", result.stderr)
        self.assertIn(f"e2e ui --session {session} abort", result.stderr)

    def test_disconnected_start_can_identify_its_session(self):
        env = dict(self.start_environment(), FAKE_DROP_START_REPLY="1")
        start = self.ui("start", "--bundle-id", "com.apple.TextEdit", env=env)
        self.assertEqual(start.returncode, 255, start.stderr)
        self.assertIn("Worker unreachable", start.stderr)
        announced = start.stderr.splitlines()[0]
        self.assertRegex(announced, r"^Starting worker session [0-9a-f]{32}$")
        expected = announced.split()[-1]

        discovery = self.ui("status")
        self.assertEqual(discovery.returncode, 0, discovery.stderr)
        self.assertEqual(json.loads(discovery.stdout), {"session": expected})
        scoped = self.ui("--session", expected, "status")
        self.assertEqual(scoped.returncode, 0, scoped.stderr)
        self.assertEqual(json.loads(scoped.stdout)["session"], expected)

        refused = self.ui("start", "--request-id", "new", "--bundle-id", "com.apple.TextEdit", env=env)
        self.assertEqual(refused.returncode, 1, refused.stderr)
        self.assertIn(f"Existing session {expected}: use status and coordinate with its owner", refused.stderr)

    def test_disconnected_keyed_start_recovers_the_session_without_relaunching(self):
        env = dict(self.start_environment(), FAKE_DROP_START_REPLY="1")
        app = self.root / "Text Editor.app"
        (app / "Contents").mkdir(parents=True)
        (app / "Contents" / "Info.plist").touch()
        app_args = ("--request-id", "app value", "--screenshot")
        start = self.ui("start", "--request-id", "TextEdit 1", "--app", str(app), "--", *app_args, env=env)
        self.assertEqual(start.returncode, 255, start.stderr)
        self.assertEqual(start.stdout, "")
        self.assertIn("Worker unreachable", start.stderr)

        published = self.ui("status")
        self.assertEqual(published.returncode, 0, published.stderr)
        session_id = json.loads(published.stdout)["session"]
        self.assertRegex(session_id, r"^[0-9a-f]{32}$")
        self.assertIn(session_id, start.stderr)
        app.rename(self.root / "Moved.app")

        retry = self.ui("start", "--idle", "1800", "--app", str(app), "--request-id", "TextEdit 1",
                        "--", *app_args, env=env)
        self.assertEqual(retry.returncode, 0, retry.stderr)
        self.assertEqual(json.loads(retry.stdout), {"session": session_id})
        self.assertIn("candidate", retry.stderr.lower())
        self.assertNotIn(session_id, retry.stderr)
        self.assertEqual((self.root / "launches").read_text().splitlines(), ["launch"])

        scoped = self.ui("--session", session_id, "status")
        self.assertEqual(scoped.returncode, 0, scoped.stderr)
        self.assertEqual(json.loads(scoped.stdout)["request"], 0)
        config = json.loads((self.worker / session_id / "config").read_text())
        self.assertEqual(config["args"], ["--request-id", "app value", "--screenshot"])

    def test_competing_keyed_starts_share_one_published_session(self):
        env = self.start_environment()
        readiness = self.root / "waiting-for-readiness"
        second_pid = self.root / "second-worker"
        with self.running_ui(*KEYED_START, env=dict(env, FAKE_READINESS_GATE=str(readiness))) as first:
            wait_for(readiness.exists, "the first test runner to reach the readiness gate")
            published = (self.worker / "active").resolve().name
            with self.running_ui(*KEYED_START, env=dict(env, FAKE_WORKER_PID=str(second_pid))) as second:
                wait_for(second_pid.exists, "the competing worker command")
                self.assertIsNone(first.poll())
                self.assertIsNone(second.poll())
                readiness.with_suffix(".resume").touch()
                replies = [self.finish_ui(first), self.finish_ui(second)]

        for reply in replies:
            self.assertEqual(reply.returncode, 0, reply.stderr)
            self.assertEqual(json.loads(reply.stdout), {"session": published})
        self.assertEqual((self.root / "launches").read_text().splitlines(), ["launch"])
        status = self.ui("--session", published, "status", env=env)
        self.assertEqual(status.returncode, 0, status.stderr)
        self.assertEqual(json.loads(status.stdout)["request"], 0)

    def test_unpublished_start_can_be_replaced_after_worker_and_supervisor_exit(self):
        env = self.start_environment()
        publication = self.root / "waiting-for-publication"
        worker_pid = self.root / "first-worker"
        with self.running_ui(*KEYED_START, env=dict(env, FAKE_PUBLICATION_GATE=str(publication),
                                                   FAKE_WORKER_PID=str(worker_pid))) as first:
            wait_for(publication.exists, "the supervisor to reach the publication gate")
            supervisor = int(publication.read_text())
            try:
                os.kill(int(worker_pid.read_text()), signal.SIGTERM)
                lost = self.finish_ui(first)
                self.assertEqual(lost.returncode, 255, lost.stderr)
                initial = lost.stderr.splitlines()[0].split()[-1]
                self.assertFalse((self.worker / "active").is_symlink())
                self.assertFalse((self.root / "launches").exists())
                self.assertTrue(self.worker_lock_is_held(), "the detached supervisor lost the inherited lock")
            finally:
                os.kill(supervisor, signal.SIGKILL)

        retried = self.ui(*KEYED_START, env=env)
        self.assertEqual(retried.returncode, 0, retried.stderr)
        published = (self.worker / "active").resolve().name
        self.assertEqual(json.loads(retried.stdout), {"session": published})
        self.assertNotEqual(published, initial)
        self.assertEqual((self.root / "launches").read_text().splitlines(), ["launch"])

    def test_retry_after_publication_waits_for_existing_test_runner_readiness(self):
        env = self.start_environment()
        readiness = self.root / "waiting-for-readiness"
        worker_pid = self.root / "first-worker"
        with self.running_ui(*KEYED_START, env=dict(env, FAKE_READINESS_GATE=str(readiness),
                                                   FAKE_WORKER_PID=str(worker_pid))) as first:
            wait_for(readiness.exists, "the test runner to reach the readiness gate")
            os.kill(int(worker_pid.read_text()), signal.SIGTERM)
            lost = self.finish_ui(first)
            self.assertEqual(lost.returncode, 255, lost.stderr)

        status = self.ui("status", env=env)
        self.assertEqual(status.returncode, 0, status.stderr)
        published = json.loads(status.stdout)["session"]
        self.assertRegex(published, r"^[0-9a-f]{32}$")
        with self.running_ui(*KEYED_START, env=env) as retry:
            wait_for(self.worker_lock_is_held, "the retry to acquire the worker lock and wait for readiness")
            with self.assertRaises(subprocess.TimeoutExpired):
                retry.wait(timeout=0.2)
            readiness.with_suffix(".resume").touch()
            recovered = self.finish_ui(retry)

        self.assertEqual(recovered.returncode, 0, recovered.stderr)
        self.assertEqual(json.loads(recovered.stdout), {"session": published})
        self.assertEqual((self.root / "launches").read_text().splitlines(), ["launch"])

    def test_published_start_that_exits_before_readiness_reports_scoped_recovery(self):
        env = self.start_environment()
        readiness = self.root / "waiting-for-readiness"
        failed_env = dict(env, FAKE_READINESS_GATE=str(readiness), FAKE_FAIL_BEFORE_READY="1")
        with self.running_ui(*KEYED_START, env=failed_env) as first:
            wait_for(readiness.exists, "the test runner to reach the readiness gate")
            published = (self.worker / "active").resolve().name
            readiness.with_suffix(".resume").touch()
            self.assert_start_recovery(self.finish_ui(first), published)

        self.assert_start_recovery(self.ui(*KEYED_START, env=env), published)
        scoped = self.ui("--session", published, "status", env=env)
        self.assertEqual(scoped.returncode, 0, scoped.stderr)
        self.assertEqual(json.loads(scoped.stdout), {
            "session": published, "alive": False, "request": 0, "receipt": None,
            "log": str(self.worker / published / "log"),
        })
        self.assertEqual((self.root / "launches").read_text().splitlines(), ["launch"])

        aborted = self.ui("--session", published, "abort", env=env)
        self.assertEqual(aborted.returncode, 0, aborted.stderr)
        self.assertEqual(json.loads(aborted.stdout)["session"], published)
        self.assertEqual(json.loads(self.ui("status", env=env).stdout), {"session": None})

    def test_stop_keeps_the_session_while_its_test_runner_outlives_the_supervisor(self):
        env = self.start_environment()
        readiness = self.root / "waiting-for-readiness"
        gated_env = dict(env, FAKE_READINESS_GATE=str(readiness), FAKE_FAIL_BEFORE_READY="1")
        with self.running_ui(*KEYED_START, env=gated_env) as first:
            wait_for(readiness.exists, "the test runner to reach the readiness gate")
            session = (self.worker / "active").resolve()
            os.kill(int((session / "pid").read_text()), signal.SIGKILL)
            try:
                self.assertEqual(self.finish_ui(first).returncode, 1)
                refused = self.ui("--session", session.name, "stop", env=env)
                self.assertEqual(refused.returncode, 1, refused.stderr)
                self.assertEqual(refused.stdout, "")
                self.assertIn(f"e2e ui --session {session.name} abort", refused.stderr)
                self.assertEqual(json.loads(self.ui("status", env=env).stdout), {"session": session.name})
                scoped = self.ui("--session", session.name, "status", env=env)
                self.assertEqual(scoped.returncode, 0, scoped.stderr)
                self.assertEqual(json.loads(scoped.stdout), {
                    "session": session.name, "alive": True, "request": 0, "receipt": None,
                    "log": str(session / "log"),
                })
                observe = self.ui("--json-refusals", "[]", "--session", session.name, "observe", "--tree-only", env=env)
                self.assertEqual(observe.returncode, 1, observe.stderr)
                self.assertEqual(observe.stdout, "")
                self.assertEqual(observe.stderr.strip(),
                                 f"Test runner ended; run e2e ui --session {session.name} stop to collect evidence; "
                                 "add --quit to quit the app, which may still be running")
                (session / "request-1").write_text('["type", "a"]')
                blocked = self.ui("--json-refusals", "[]", "--session", session.name, "observe", "--tree-only", env=env)
                self.assert_unknown_refusal(blocked, submitted=False, session_id=session.name)
                self.assertEqual({path.name: path.read_bytes() for path in session.glob("request-*")},
                                 {"request-1": b'["type", "a"]'})
            finally:
                readiness.with_suffix(".resume").touch()

        recovered = self.ui("--session", session.name, "abort", env=env)
        self.assertEqual(recovered.returncode, 0, recovered.stderr)
        self.assertEqual(json.loads(recovered.stdout)["session"], session.name)

    def test_stop_releases_an_ended_session_when_its_process_group_id_was_reused(self):
        env = self.start_environment()
        started = self.ui(*KEYED_START, env=env)
        self.assertEqual(started.returncode, 0, started.stderr)
        session_id = json.loads(started.stdout)["session"]
        session = self.worker / session_id
        wait_for((session / "ended").exists, "the test runner to end before stop")

        with subprocess.Popen(["/bin/sleep", "30"], start_new_session=True) as unrelated:
            try:
                (session / "pid").write_text(str(unrelated.pid))
                scoped = self.ui("--session", session_id, "status", env=env)
                self.assertEqual(scoped.returncode, 0, scoped.stderr)
                self.assertEqual(json.loads(scoped.stdout), {
                    "session": session_id, "alive": False, "request": 0, "receipt": None,
                    "log": str(session / "log"),
                })
                stopped = self.ui("--session", session_id, "stop", env=env)
                self.assertEqual(stopped.returncode, 0, stopped.stderr)
                archive = self.root / "output/sessions" / session_id / "session.tar.gz"
                self.assertEqual(json.loads(stopped.stdout), {"session": session_id, "evidence": str(archive)})
                self.assertEqual(json.loads(self.ui("status", env=env).stdout), {"session": None})
                self.assertIsNone(unrelated.poll())
            finally:
                unrelated.terminate()

    def test_keyed_start_refuses_changed_operands_and_other_keys(self):
        env = self.start_environment()
        target = ("--bundle-id", "com.apple.TextEdit")
        start = self.ui("start", "--request-id", "Edit", *target, "--", "first", "second", env=env)
        self.assertEqual(start.returncode, 0, start.stderr)
        session_id = json.loads(start.stdout)["session"]
        for operands in [
            ("--app", "com.apple.TextEdit", "--", "first", "second"),
            ("--bundle-id", "com.apple.Preview", "--", "first", "second"),
            (*target, "--idle", "60", "--", "first", "second"),
            (*target, "--", "second", "first"),
        ]:
            with self.subTest(operands=operands):
                refused = self.ui("start", "--request-id", "Edit", *operands, env=env)
                self.assertEqual(refused.returncode, 1, refused.stderr)
                self.assertEqual(refused.stdout, "")
                self.assertIn("does not match the launch operands", refused.stderr)
        for key in [(), ("--request-id", "edit"), ("--request-id", "different")]:
            with self.subTest(key=key):
                refused = self.ui("start", *key, *target, "--", "first", "second", env=env)
                self.assertEqual(refused.returncode, 1, refused.stderr)
                self.assertIn(f"Existing session {session_id}: use status and coordinate with its owner", refused.stderr)

        scoped = self.ui("--session", session_id, "status")
        self.assertEqual(scoped.returncode, 0, scoped.stderr)
        self.assertEqual(json.loads(scoped.stdout)["request"], 0)
        self.assertEqual((self.root / "launches").read_text().splitlines(), ["launch"])

    def test_start_request_id_requires_one_nonempty_value(self):
        env = self.start_environment()
        for key in [
            ("--request-id",),
            ("--request-id", ""),
            ("--request-id=",),
            ("--request-id", "one", "--request-id=one"),
        ]:
            with self.subTest(key=key):
                refused = self.ui("start", "--bundle-id", "com.apple.TextEdit", *key, env=env)
                self.assertEqual(refused.returncode, 2, refused.stderr)
                self.assertIn("usage: e2e ui start", refused.stderr)
                self.assertIn("--request-id", refused.stderr)

    def test_stop_retried_after_a_failed_fetch_publishes_and_releases(self):
        env = self.start_environment()
        started = self.ui(*KEYED_START, env=env)
        self.assertEqual(started.returncode, 0, started.stderr)
        session = json.loads(started.stdout)["session"]
        wait_for((self.worker / session / "ended").exists, "the test runner to end before stop")

        failed = self.ui("--session", session, "stop", env=dict(env, FAKE_FETCH_EXIT="255"))
        self.assertEqual(failed.returncode, 255, failed.stderr)
        self.assertEqual(failed.stderr.splitlines()[-1], "Session archive not fetched; the worker keeps the evidence. "
                         f"Retry with: e2e ui --session {session} stop")

        recovered = self.ui(*KEYED_START, env=env)
        self.assertEqual(recovered.returncode, 0, recovered.stderr)
        self.assertEqual(json.loads(recovered.stdout), {"session": session})
        self.assertEqual((self.root / "launches").read_text().splitlines(), ["launch"])

        retried = self.ui("--session", session, "stop", env=env)
        self.assertEqual(retried.returncode, 0, retried.stderr)
        archive = self.root / "output/sessions" / session / "session.tar.gz"
        self.assertEqual(json.loads(retried.stdout), {"session": session, "evidence": str(archive)})
        with tarfile.open(archive) as published:
            self.assertIn("./ended", published.getnames())
        self.assertEqual(json.loads(self.ui("status", env=env).stdout), {"session": None})

        fresh = self.ui(*KEYED_START, env=env)
        self.assertEqual(fresh.returncode, 0, fresh.stderr)
        new_session = json.loads(fresh.stdout)["session"]
        self.assertNotEqual(new_session, session)
        self.assertEqual(json.loads(self.ui("status", env=env).stdout), {"session": new_session})
        self.assertEqual((self.root / "launches").read_text().splitlines(), ["launch", "launch"])

    def test_a_session_started_by_0_7_takes_only_status_and_abort(self):
        session = self.worker / CURRENT
        session.mkdir(parents=True, mode=0o700)
        self.worker.chmod(0o700)
        (self.worker / "active").symlink_to(session)
        (session / "ended").touch()

        for action in [("observe",), ("click", "--id", "target"), ("type", "text"), ("stop",)]:
            with self.subTest(action=action):
                refused = self.ui("--session", CURRENT, *action)
                self.assertEqual(refused.returncode, 1, refused.stderr)
                self.assertEqual(refused.stderr.strip(),
                                 f"Session {CURRENT} was started by e2e 0.7; abort it, then start a new session.")

        status = self.ui("--session", CURRENT, "status")
        self.assertEqual(status.returncode, 0, status.stderr)
        aborted = self.ui("--session", CURRENT, "abort")
        self.assertEqual(aborted.returncode, 0, aborted.stderr)
        self.assertEqual(json.loads(aborted.stdout)["evidence"], str(self.root / "output/sessions" / CURRENT / "session.tar.gz"))
        self.assertFalse((self.worker / "active").exists())

    def test_status_on_a_session_started_by_0_7_reads_its_result_receipts(self):
        session = self.worker / CURRENT
        session.mkdir(parents=True, mode=0o700)
        self.worker.chmod(0o700)
        (self.worker / "active").symlink_to(session)
        (session / "ended").touch()
        output = self.root / "test-output"
        output.mkdir()
        (session / "log").write_text("E2E_OUTPUT %s\n" % output)
        (session / "request-1").write_text('["type", "a"]')
        (output / "result-1").write_text('{"ok": "ok"}')

        status = self.ui("--session", CURRENT, "status")
        self.assertEqual(status.returncode, 0, status.stderr)
        self.assertEqual(json.loads(status.stdout), {
            "session": CURRENT, "alive": False, "request": 1, "receipt": {"ok": "ok"},
            "outcome": "answered", "log": str(session / "log"),
        })


if __name__ == "__main__":
    if sys.argv[1:2] == ["--fake-ssh"]:
        fake_ssh(Path(sys.argv[2]), sys.argv[3])
    elif sys.argv[1:2] == ["--fake-xcodebuild"]:
        fake_xcodebuild(sys.argv[2:])
    else:
        unittest.main()
