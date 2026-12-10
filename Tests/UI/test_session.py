"""Run with python3 -m unittest discover -s Tests/UI."""
from contextlib import redirect_stdout
import io
import json
import os
from pathlib import Path
import shlex
import subprocess
import sys
import tarfile
import tempfile
import unittest
from unittest.mock import patch

CLIENT = Path(__file__).resolve().parents[2] / "Sources/e2e/UI/client.py"
OLD = "a" * 32
CURRENT = "b" * 32


def fake_ssh(worker_root, command):
    if command.startswith("tar "):
        failure = int(os.environ.get("FAKE_FETCH_EXIT", "0"))
        sys.exit(failure or subprocess.run(command, shell=True).returncode)
    python, option, source = shlex.split(command)
    assert (python, option) == ("python3", "-c")
    payload = sys.stdin.read()
    dropped_reply = worker_root / "fake-dropped-start-reply"
    drop_start_reply = (os.environ.get("FAKE_DROP_START_REPLY") == "1"
                        and json.loads(payload)["args"][0] == "start"
                        and not dropped_reply.exists())
    sys.stdin = io.StringIO(payload)

    def isolated_path(path, *parts):
        if path == "/tmp/e2e-ui-%d" % os.getuid():
            return worker_root
        return Path(path, *parts)

    worker = compile(source, "worker.py", "exec")
    with patch("pathlib.Path", side_effect=isolated_path):
        if drop_start_reply:
            with redirect_stdout(io.StringIO()):
                exec(worker, {"__name__": "__main__"})
            dropped_reply.touch()
            sys.exit(255)
        exec(worker, {"__name__": "__main__"})


class SessionTests(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name).resolve()
        self.worker = self.root / "worker"

    def ui(self, *args, env=None):
        transport = [sys.executable, __file__, "--fake-ssh", str(self.worker)]
        return subprocess.run(
            [sys.executable, CLIENT, self.root / "output", *transport, "--", *args],
            env=env, capture_output=True, text=True,
        )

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
                         f"Test runner ended; run e2e ui --session {CURRENT} stop to collect evidence")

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

    def start_environment(self):
        tools = self.root / "bin"
        tools.mkdir()
        stubs = {
            "stat": 'id -un',
            "ps": ':',
            "xcodebuild": '''case "$1" in
    -version) echo "Fake Xcode" ;;
    test-without-building)
        echo launch >> "$FAKE_LAUNCH_LOG"
        output=$(mktemp -d "$FAKE_OUTPUT_ROOT/test-output.XXXXXX")
        echo "E2E_TEST_OUTPUT $output"
        ;;
esac''',
        }
        for name, body in stubs.items():
            tool = tools / name
            tool.write_text("#!/bin/sh\n" + body + "\n")
            tool.chmod(0o700)

        return dict(os.environ, PATH=str(tools) + os.pathsep + os.environ["PATH"],
                    FAKE_LAUNCH_LOG=str(self.root / "launches"), FAKE_OUTPUT_ROOT=str(self.root))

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
        app_args = ("--request-id", "app value")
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
        self.assertEqual(config["args"], ["--request-id", "app value"])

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
        session = self.worker / CURRENT
        session.mkdir(parents=True, mode=0o700)
        self.worker.chmod(0o700)
        (self.worker / "active").symlink_to(session)
        (session / "driver").write_text("2")
        (session / "ended").touch()

        failed = self.ui("--session", CURRENT, "stop", env=dict(os.environ, FAKE_FETCH_EXIT="255"))
        self.assertEqual(failed.returncode, 255, failed.stderr)
        self.assertEqual(failed.stderr.splitlines()[-1], "Session archive not fetched; the worker keeps the evidence. "
                         f"Retry with: e2e ui --session {CURRENT} stop")

        retried = self.ui("--session", CURRENT, "stop")
        self.assertEqual(retried.returncode, 0, retried.stderr)
        archive = self.root / "output/sessions" / CURRENT / "session.tar.gz"
        self.assertEqual(json.loads(retried.stdout), {"session": CURRENT, "evidence": str(archive)})
        with tarfile.open(archive) as published:
            self.assertIn("./ended", published.getnames())
        self.assertFalse((self.worker / "active").exists())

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
    else:
        unittest.main()
