"""Host transport for the bundled XCTest driver on the worker."""
import base64
import json
from pathlib import Path
import shlex
import subprocess
import sys
import uuid

root = Path(__file__).parent
split = sys.argv.index("--", 2)
args = sys.argv[split + 1:]
expected = None
if args and args[0] == "--session":
    if len(args) < 3 or not args[1] or args[1].startswith("-"):
        sys.exit("Expected --session ID ACTION")
    expected, args = args[1], args[2:]
if not args or args[0].startswith(("_", "-")):
    sys.exit("Unknown UI command")
if expected is not None and args[0] in ("start", "check"):
    sys.exit(args[0] + " does not take --session")
payload = {"args": args}
if expected is not None:
    payload["session"] = expected
if args[0] == "start":
    session = uuid.uuid4().hex
    payload["session"] = session
    print("Starting worker session " + session, file=sys.stderr, flush=True)
    print("This is a candidate session ID. Use the ID from stdout after a successful start.",
          file=sys.stderr, flush=True)
    files = {}
    for directory in ("WorkerDriverProof.xcodeproj", "ProofApp", "ProofTests"):
        for path in sorted((root / directory).rglob("*")):
            if path.is_file():
                files[str(path.relative_to(root))] = path.read_text()
    payload["files"] = files
    payload["supervisor"] = (root / "supervisor.py").read_text()


def ssh(remote, hint=None, **kwargs):
    """Runs `remote` on the worker; on failure, explains it on stderr and exits with ssh's code."""
    proc = subprocess.run(sys.argv[2:split] + [remote], **kwargs)
    if proc.returncode:
        if proc.returncode == 255:
            print("Worker unreachable. Verify the worker is running and reachable at E2E_SSH_HOST.", file=sys.stderr)
        if hint:
            print(hint, file=sys.stderr)
        sys.exit(proc.returncode)
    return proc


command = "python3 -c " + shlex.quote((root / "worker.py").read_text())
reply = json.loads(ssh(command, input=json.dumps(payload), stdout=subprocess.PIPE, text=True).stdout)
if "png" in reply:
    output = Path(sys.argv[1]) / "sessions" / reply["session"]
    output.mkdir(parents=True, exist_ok=True)
    path = output / ("window-%d.png" % reply["request"])
    path.write_bytes(base64.b64decode(reply.pop("png")))
    reply["screenshot"] = str(path.resolve())
if args[0] in ("stop", "abort") and "evidence" in reply:
    import tempfile
    folder = Path(sys.argv[1]) / "sessions" / reply["session"]
    folder.mkdir(parents=True, exist_ok=True)
    path = folder / "session.tar.gz"
    retry = "Retry with: e2e ui --session %s %s" % (reply["session"], args[0])
    with tempfile.TemporaryDirectory(dir=folder) as staging:
        pending = Path(staging) / path.name
        fetch = "tar czf - -C " + shlex.quote(reply["evidence"]) + " ."
        test_output = reply.pop("testOutput", None)
        if test_output:
            test_output = Path(test_output)
            fetch += " -C " + shlex.quote(str(test_output.parent)) + " " + shlex.quote(test_output.name)
        with pending.open("xb") as archive:
            ssh(fetch, hint="Session archive not fetched; the worker keeps the evidence. " + retry, stdout=archive)
        pending.replace(path)
    ssh(command, hint="Session archive saved to %s, but the worker kept the session. %s" % (path.resolve(), retry),
        input=json.dumps({"args": ["_release", reply["session"]]}), text=True, stdout=subprocess.DEVNULL)
    reply["evidence"] = str(path.resolve())
print(json.dumps(reply, ensure_ascii=False))
sys.exit(int("error" in reply))
