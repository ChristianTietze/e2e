"""Host transport for the bundled guest XCTest driver."""
import base64
import json
from pathlib import Path
import shlex
import subprocess
import sys

root = Path(__file__).parent
split = sys.argv.index("--", 2)
args = sys.argv[split + 1:]
if args[0].startswith("_"):
    sys.exit("Unknown UI command")
payload = {"args": args}
if args[0] == "start":
    files = {}
    for directory in ("GuestDriverProof.xcodeproj", "ProofApp", "ProofTests"):
        for path in sorted((root / directory).rglob("*")):
            if path.is_file():
                files[str(path.relative_to(root))] = path.read_text()
    payload["files"] = files
command = "python3 -c " + shlex.quote((root / "guest.py").read_text())
proc = subprocess.run(sys.argv[2:split] + [command], input=json.dumps(payload),
                      stdout=subprocess.PIPE, text=True)
if proc.returncode:
    if proc.returncode == 255:
        print("Guest unreachable. Check VirtualBuddy and the configured SSH address.", file=sys.stderr)
    sys.exit(proc.returncode)
reply = json.loads(proc.stdout)
if "png" in reply:
    output = Path(sys.argv[1]) / "ui" / reply["session"]
    output.mkdir(parents=True, exist_ok=True)
    path = output / ("window-%d.png" % reply["step"])
    path.write_bytes(base64.b64decode(reply.pop("png")))
    reply["screenshot"] = str(path.resolve())
if args[0] == "stop" and "evidence" in reply:
    import tempfile
    folder = Path(sys.argv[1]) / "ui" / reply["session"]
    folder.mkdir(parents=True, exist_ok=True)
    path = folder / "session.tar.gz"
    with tempfile.TemporaryDirectory(dir=folder) as staging:
        pending = Path(staging) / path.name
        fetch = "tar czf - -C " + shlex.quote(reply["evidence"]) + " ."
        results = reply.pop("results", None)
        if results:
            guest_results = Path(results)
            fetch += " -C " + shlex.quote(str(guest_results.parent)) + " " + shlex.quote(guest_results.name)
        with pending.open("xb") as archive:
            subprocess.run(sys.argv[2:split] + [fetch], stdout=archive, check=True)
        pending.replace(path)
    subprocess.run(sys.argv[2:split] + [command], input=json.dumps({"args": ["_release", reply["session"]]}),
                   text=True, stdout=subprocess.DEVNULL, check=True)
    reply["evidence"] = str(path.resolve())
print(json.dumps(reply, ensure_ascii=False))
sys.exit(int("error" in reply))
