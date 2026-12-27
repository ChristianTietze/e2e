"""Host transport for the bundled XCTest driver on the worker."""
import base64
import json
import os
from pathlib import Path
import shlex
import socket
import subprocess
import sys
import tempfile
import uuid

root = Path(__file__).parent
split = sys.argv.index("--", 2)
args = sys.argv[split + 1:]
recovery_options = None
if args[:1] == ["--json-refusals"]:
    cwd = os.getcwd()
    recovery_options, args = json.loads(args[1]), args[2:]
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
    if recovery_options is not None:
        payload["json_refusals"] = True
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
    payload["host"] = socket.gethostname()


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


def refusal_actions(reply, recovery_options):
    prefix = ["e2e", "ui", *recovery_options, "--session", reply["session"]]

    def command_action(action, purpose, when, *operands, destructive=False):
        return dict(kind="command", argv=[*prefix, action, *operands], purpose=purpose, destructive=destructive, when=when)

    quit_flag = args[1:] if args[0] == "stop" else []
    actions = []
    if reply.get("outcome") == "unknown":
        request = reply["request"]
        actions.append(command_action("status", f"Check for the receipt for request {request}", "always"))
        actions.append(dict(kind="inspect_app", purpose=f"Inspect the app on the worker to verify the effect of request {request}",
                            destructive=False, when="request_unresolved"))
        if reply["refusal"]["code"] == "missing_receipt":
            actions.append(command_action("abort", "End the test runner and collect evidence after inspection",
                                          "same_request_unknown_and_alive", *quit_flag, destructive=True))
    actions.append(command_action("stop", "Collect evidence from the ended test runner; "
                                  "add --quit to quit the app, which may still be running", "same_request_ended", *quit_flag))
    return actions


command = "python3 -c " + shlex.quote("\n".join((root / name).read_text() for name in ("desktop.py", "worker.py")))
reply = json.loads(ssh(command, input=json.dumps(payload), stdout=subprocess.PIPE, text=True).stdout)
if recovery_options is not None and "refusal" in reply:
    reply.update(cwd=cwd, actions=refusal_actions(reply, recovery_options))
    print(json.dumps(reply, ensure_ascii=False))
    sys.exit(1)
if "png" in reply:
    png = reply.pop("png")
    try:
        output = Path(sys.argv[1]) / "sessions" / reply["session"]
        output.mkdir(parents=True, exist_ok=True)
        path = output.resolve() / ("window-%d.png" % reply["request"])
        with tempfile.TemporaryDirectory(dir=output) as staging:
            pending = Path(staging) / path.name
            pending.write_bytes(base64.b64decode(png, validate=True))
            pending.replace(path)
        reply["screenshot"] = str(path)
    except (OSError, TypeError, ValueError) as exc:
        if args[0] == "observe":
            raise
        reply["screenshotError"] = f"Could not save screenshot: {exc}"
if args[0] in ("stop", "abort") and "evidence" in reply:
    folder = Path(sys.argv[1]) / "sessions" / reply["session"]
    folder.mkdir(parents=True, exist_ok=True)
    path = folder / "session.tar.gz"
    retry = "Retry with: e2e ui --session %s %s" % (reply["session"], " ".join(args))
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
