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
        self.archive = root / "ui/session/session.tar.gz"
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
    print(json.dumps({"session": "session", "evidence": "/guest/evidence"}))
else:
    (root / "released").touch()
""")
        self.client = [sys.executable, CLIENT, root, sys.executable, ssh]

    def stop(self, fetch_exit):
        return subprocess.run(
            [*self.client, str(fetch_exit), "--", "--session", "session", "stop"], capture_output=True, text=True
        )

    def test_reader_keeps_its_complete_archive_during_republication(self):
        with self.archive.open("rb") as reader:
            proc = self.stop(0)
            self.assertEqual(proc.returncode, 0, proc.stderr)
            self.assertEqual(Path(json.loads(proc.stdout)["evidence"]), self.archive.resolve())
            self.assertEqual(self.archive.read_bytes(), b"second complete archive")
            self.assertEqual(reader.read(), b"first complete archive")
            self.assertTrue(self.released.exists())

    def test_failed_fetch_preserves_previous_archive_and_guest_evidence(self):
        self.stop(255)
        self.assertEqual(self.archive.read_bytes(), b"first complete archive")
        self.assertFalse(self.released.exists())

    @unittest.expectedFailure  # Known bug: the fetch raises CalledProcessError, so the client exits 1 with a traceback.
    def test_fetch_from_unreachable_guest_forwards_ssh_exit_code(self):
        proc = self.stop(255)
        self.assertEqual((proc.returncode, proc.stderr), (255, "Guest unreachable. Check VirtualBuddy and the configured SSH address.\n"))
