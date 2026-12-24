from importlib.machinery import SourceFileLoader
from importlib.util import module_from_spec, spec_from_loader
from pathlib import Path
import sys
import unittest

sys.dont_write_bytecode = True
script = str(Path(__file__).resolve().parents[2] / "scripts/check-wording")
loader = SourceFileLoader("check_wording", script)
check_wording = module_from_spec(spec_from_loader("check_wording", loader))
loader.exec_module(check_wording)


def flagged(text):
    return [hit.split(":")[1] for hit in check_wording.hits_in("doc", text)]


class CheckWordingTests(unittest.TestCase):
    def test_flags_a_retired_name_without_its_replacement(self):
        for line in [
            "Set `E2E_GUEST_ROOT` to the project folder on the worker.",
            "E2E_CLEAR_GUEST_OUT=0 on the Worker",
            "E2E_TIMEOUT_SSH=5",
            "The guest-ui skill drives the worker.",
            "pass --timeout-ssh 5",
            "click --label Save",
            'Read reply["step"]',
            'compare outcome with "observed"',
            "result-N holds the answer",
            "Guest runner active",
        ]:
            with self.subTest(line):
                self.assertIn("1", flagged(line))

    def test_allows_a_retired_name_next_to_its_replacement(self):
        for line in [
            "`E2E_GUEST_ROOT` is now `E2E_WORKER_ROOT`",
            "`E2E_TIMEOUT_SSH` to `E2E_CONNECT_TIMEOUT`",
            "Relink guest-ui as worker-ui",
            "--label became --text",
            "one step after the last run",
        ]:
            with self.subTest(line):
                self.assertEqual(flagged(line), [])

    def test_reads_swift_strings_and_comments_but_not_code(self):
        source = "\n".join([
            'let guest = run(guest) // compare with """',
            "/* a",
            "   guest */",
            'let a = #"say "guest" now"#',
            'let b = "\\(busy ? "guest busy" : "free")"',
            'let c = """',
            "  the guest",
            '  """; let guest = 2',
            'let d = "worker"; let guest = 3 // guest',
        ])
        self.assertEqual(flagged(check_wording.swift_prose(source)), ["3", "4", "5", "7", "9"])


if __name__ == "__main__":
    unittest.main()
