import json
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest


CLIENT = Path(__file__).resolve().parents[2] / "Sources/e2e/UI/client.py"


class ArchiveTests(unittest.TestCase):
    def setUp(self):
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        root = Path(directory.name)
        self.archive = root / "sessions/session/session.tar.gz"
        self.archive.parent.mkdir(parents=True)
        self.archive.write_bytes(b"first complete archive")
        self.released = root / "released"

        ssh = root / "ssh.py"
        ssh.write_text("""
import json
from pathlib import Path
import sys
root = Path(__file__).parent
if sys.argv[-1].startswith("tar "):
    sys.stdout.buffer.write(b"second complete archive")
    sys.exit(int(sys.argv[1]))
elif json.load(sys.stdin)["args"][0] == "stop":
    print(json.dumps({"session": "session", "evidence": "/worker/evidence"}))
elif sys.argv[2] == "0":
    (root / "released").touch()
else:
    sys.exit(int(sys.argv[2]))
""")
        self.client = [sys.executable, CLIENT, root, sys.executable, ssh]

    def stop(self, fetch_exit, release_exit=0, args=()):
        return subprocess.run(
            [*self.client, str(fetch_exit), str(release_exit), "--", "--session", "session", "stop", *args],
            capture_output=True, text=True,
        )

    def test_reader_keeps_its_complete_archive_during_republication(self):
        with self.archive.open("rb") as reader:
            proc = self.stop(0)
            self.assertEqual(proc.returncode, 0, proc.stderr)
            self.assertEqual(Path(json.loads(proc.stdout)["evidence"]), self.archive.resolve())
            self.assertEqual(self.archive.read_bytes(), b"second complete archive")
            self.assertEqual(reader.read(), b"first complete archive")
            self.assertTrue(self.released.exists())

    def test_failed_fetch_preserves_previous_archive_and_worker_evidence(self):
        self.stop(255)
        self.assertEqual(self.archive.read_bytes(), b"first complete archive")
        self.assertFalse(self.released.exists())

    def test_fetch_from_unreachable_worker_forwards_ssh_exit_code(self):
        proc = self.stop(255)
        self.assertEqual((proc.returncode, proc.stdout, proc.stderr), (255, "", (
            "Worker unreachable. Verify the worker is running and reachable at E2E_SSH_HOST.\n"
            "Session archive not fetched; the worker keeps the evidence. Retry with: e2e ui --session session stop\n"
        )))

    def test_the_retry_command_repeats_quit(self):
        self.assertTrue(self.stop(2, args=["--quit"]).stderr.endswith("Retry with: e2e ui --session session stop --quit\n"))

    def test_failed_fetch_forwards_the_remote_exit_code(self):
        proc = self.stop(2)
        self.assertEqual((proc.returncode, proc.stdout, proc.stderr), (2, "", (
            "Session archive not fetched; the worker keeps the evidence. Retry with: e2e ui --session session stop\n"
        )))

    def test_failed_release_keeps_the_fetched_archive_and_names_it(self):
        proc = self.stop(0, release_exit=255)
        self.assertEqual((proc.returncode, proc.stdout, proc.stderr), (255, "", (
            "Worker unreachable. Verify the worker is running and reachable at E2E_SSH_HOST.\n"
            "Session archive saved to %s, but the worker kept the session. Retry with: e2e ui --session session stop\n"
            % self.archive.resolve()
        )))
        self.assertEqual(self.archive.read_bytes(), b"second complete archive")
        self.assertFalse(self.released.exists())
