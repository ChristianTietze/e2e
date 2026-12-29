"""One serialized worker operation. Detached XCTest reads immutable numbered requests."""
import argparse
import base64
import fcntl
import hashlib
import json
import math
import os
from pathlib import Path
import re
import shutil
import signal
import subprocess
import sys
import time

os.umask(0o077)
root = Path("/tmp/e2e-ui-%d" % os.getuid())
root.mkdir(exist_ok=True)
if root.is_symlink() or root.stat().st_uid != os.getuid() or root.stat().st_mode & 0o077:
    sys.exit("Unsafe worker session directory")
active = root / "active"
# Recorded in each session this worker script starts; e2e 0.7 recorded none, e2e 0.8 recorded 2.
SCREENSHOT_DRIVER = 4
QUIT_DRIVER = 5
NAVIGATION_KEYS_DRIVER = 6
HOVER_DRIVER = 7
SCROLL_DRIVER = 8
DRIVER = str(SCROLL_DRIVER)
NAVIGATION_KEYS = ("up", "down", "left", "right", "home", "end", "pageup", "pagedown")
SCREENSHOT = "--screenshot"
payload = json.load(sys.stdin)
action, *args = payload["args"]

def capture(*cmd):
    return subprocess.check_output(cmd, text=True).strip()

def check():
    """The Xcode version and the desktop problems that leave a session possible."""
    problems = desktop_problems()
    for found in problems:
        if found["stopsSessions"]:
            raise ValueError(found["problem"] + "; " + found["hint"])
    runners = [p for p in capture("ps", "-axo", "comm=").splitlines()
               if re.search(r"-Runner\.app/Contents/MacOS/.*-Runner$", p)]
    if runners:
        raise ValueError("Test runner active on the worker: " + runners[0])
    return capture("xcodebuild", "-version"), problems

def runner_alive(session):
    pidfile = session / "pid"
    return (not (session / "ended").exists() and pidfile.exists()
            and subprocess.run(["kill", "-0", pidfile.read_text()], stderr=subprocess.DEVNULL).returncode == 0)

def test_output(session):
    logfile = session / "log"
    log = logfile.read_text(errors="replace") if logfile.exists() else ""
    # A test runner built by e2e 0.7 announces E2E_OUTPUT.
    match = re.search(r"^E2E_(?:TEST_)?OUTPUT (.+)$", log, re.M)
    return Path(match[1]) if match else None

def screenshot_completion(output, number):
    png = output / f"window-{number}.png"
    if png.exists():
        return png
    failure = output / f"screenshot-error-{number}"
    return failure if failure.exists() else None

def screenshot_png(path):
    return {"png": base64.b64encode(path.read_bytes()).decode()}

def wait_for_screenshot(session, output, number):
    deadline = time.monotonic() + 5
    try:
        while (completion := screenshot_completion(output, number)) is None:
            if not runner_alive(session):
                error = "Test runner ended before screenshot capture completed"
                break
            remaining = deadline - time.monotonic()
            if remaining <= 0:
                error = "Screenshot capture timed out"
                break
            time.sleep(min(0.1, remaining))
        if completion is None:
            # Capture can finish while checking the deadline or test runner.
            completion = screenshot_completion(output, number)
            if completion is None:
                return {"screenshotError": error}
        if completion.suffix == ".png":
            return screenshot_png(completion)
        return {"screenshotError": completion.read_text()}
    except (OSError, UnicodeError) as exc:
        return {"screenshotError": f"Could not read screenshot capture: {exc}"}

def runner_failure(session):
    """The last failure XCTest logged when the session's test failed, on one line without control characters; else None."""
    logfile = session / "log"
    log = logfile.read_text(errors="replace") if logfile.exists() else ""
    # XCTest logs an expected failure like any other, but then lets the test go on.
    end = re.search(r"^Test Case '-\[.+\]' failed \(", log, re.M)
    # A failure runs on over the line breaks of an element's title or label, up to the next log entry.
    failures = re.findall(r"^[^\n]+: error: -\[[^\n]+?\] : (.+?)\n(?=    t = |[^\n]+: error: -\[|\Z)",
                          log[:end.start()], re.M | re.S) if end else []
    return re.sub(r"[\x00-\x1f\x7f-\x9f]", "?", failures[-1].replace("\n", " ")) if failures else None

def runner_ended_message(session):
    failure = runner_failure(session)
    return "Test runner ended" + (f": {failure}" if failure else "")

def missing_receipt_message(number):
    return f"Request {number} has no receipt and its input may have reached the app"

def request_outcome(number, receipt):
    return {"outcome": "unknown" if receipt is None else "answered"} if number else {}

def request_refusal(session, number, receipt, *, alive, submitted):
    if alive:
        code, message = "missing_receipt", missing_receipt_message(number)
    else:
        code, message = "runner_ended", runner_ended_message(session)
    return dict(refusal={"code": code, "message": message}, session=session.name, request=number,
                submitted=submitted, **request_outcome(number, receipt))

def test_runner_gone(session):
    pidfile = session / "pid"
    cachefile = session / "cache"
    # The supervisor writes ended after the group is drained, so the PID may have been reused.
    supervisor_ended = cachefile.exists() and (session / "ended").exists()
    if pidfile.exists() and not supervisor_ended:
        try:
            os.killpg(int(pidfile.read_text()), 0)
        # macOS answers EPERM for a group whose only members are zombies.
        except (ProcessLookupError, PermissionError):
            pass
        else:
            return False
    # An older start could publish active before recording the group PID.
    if not cachefile.exists() and not pidfile.exists():
        result_bundle = str(root / session.name / "run.xcresult")
        if any(result_bundle in line.split() for line in capture("ps", "-axww", "-o", "command=").splitlines()):
            return False
    derived = (Path(cachefile.read_text()).resolve() / "Derived") if cachefile.exists() else root.resolve()
    for command in capture("ps", "-axo", "comm=").splitlines():
        executable = Path(command.strip())
        if executable.name == "ProofTests-Runner" and derived in executable.resolve().parents:
            return False
    return True

def quit_app(output):
    """Force-quits the process recorded for the session's app; why the app may still be running, or None when it is gone."""
    record = output / "app" if output else None
    if not record or not record.exists():
        return "The session has no record of the app's process, so the app may still be running"
    app = json.loads(record.read_text())
    def running():
        found = subprocess.run(["ps", "-p", str(app["pid"]), "-o", "lstart=,comm="], capture_output=True, text=True,
                               env=dict(os.environ, LC_ALL="C")).stdout.split(None, 5)
        if len(found) < 6:
            return False
        # The process ID may belong to another program or a newer instance of the app by now.
        started = time.mktime(time.strptime(" ".join(found[:5]), "%a %b %d %H:%M:%S %Y"))
        return started <= record.stat().st_mtime and Path(found[5].strip()).resolve() == Path(app["executable"]).resolve()
    if running():
        try:
            os.kill(app["pid"], signal.SIGKILL)
        except ProcessLookupError:
            pass
        except PermissionError:
            return f"Not permitted to quit the app, so process {app['pid']} is still running"
    for _ in range(50):
        if not running():
            return None
        time.sleep(0.1)
    return f"The app did not quit, so process {app['pid']} is still running"

def abort(session):
    if args not in ([], ["--quit"]):
        raise ValueError("Expected e2e ui --session ID abort [--quit]")
    if not (session / "cache").exists() and not test_runner_gone(session):
        raise ValueError("Test runner from an older e2e has no abort supervisor. End its process group on the worker, then retry abort. Evidence: " + str(session))
    (session / "abort").touch(exist_ok=True)
    for _ in range(100):
        if test_runner_gone(session):
            return
        time.sleep(0.1)
    raise ValueError("The session's test runner is still active. Inspect it on the worker and retry abort. Evidence: " + str(session))

def parse_start(args):
    parser = argparse.ArgumentParser(prog="e2e ui start")
    group = parser.add_mutually_exclusive_group(required=True)
    group.add_argument("--app")
    group.add_argument("--bundle-id")
    parser.add_argument("--idle", type=int, default=1800)
    parser.add_argument("--request-id", action="append", metavar="KEY")
    split = args.index("--") if "--" in args else len(args)
    opts = parser.parse_args(args[:split])
    if opts.request_id is not None and (len(opts.request_id) != 1 or not opts.request_id[0]):
        parser.error("--request-id requires one nonempty value and may appear only once")
    if opts.idle < 1:
        raise ValueError("idle must be positive")
    request_id = opts.request_id[0] if opts.request_id is not None else None
    target = {"appPath": opts.app} if opts.app is not None else {"bundle": opts.bundle_id}
    return request_id, dict(target, idle=opts.idle, args=args[split+1:])

def wait_for_start(session, proc=None):
    deadline = time.monotonic() + 60
    while True:
        running = runner_alive(session) if proc is None else proc.poll() is None
        # A test runner can announce readiness just before the supervisor exits.
        if test_output(session):
            return {"session": session.name}
        remaining = deadline - time.monotonic()
        if not running or remaining <= 0:
            break
        time.sleep(min(0.1, remaining))
    if active.resolve() == session.resolve():
        raise ValueError(f"Startup incomplete for session {session.name}; run e2e ui --session {session.name} status "
                         f"to inspect it or e2e ui --session {session.name} abort to end it")
    raise ValueError(f"Startup incomplete for session {session.name}; run e2e ui status before retrying start")

class Busy(Exception):
    """Another holder has the screen; the worker exits 75 as `e2e exec` does."""

def take_screen(session_name):
    """The open screen lock, held exclusively and recorded for this session; whoever keeps it open holds the screen."""
    directory = Path("/tmp/e2e-lock-%d" % os.getuid())
    directory.mkdir(exist_ok=True)
    screen = (directory / "screen.lock").open("a")
    try:
        fcntl.flock(screen, fcntl.LOCK_EX | fcntl.LOCK_NB)
    except BlockingIOError:
        screen.close()
        try:
            holder = (directory / "screen.holder").read_text().strip()
        except OSError:
            holder = ""
        raise Busy("worker busy: screen held" + (" by " + holder if holder else "") + "; retry when it ends")
    now = time.time()
    since = time.strftime("%Y-%m-%dT%H:%M:%S", time.gmtime(now)) + ".%03dZ" % (now % 1 * 1000)
    host = payload.get("host") or "unknown"
    (directory / "screen.holder").write_text("ui session %s since %s from host %s\n" % (session_name, since, host))
    return screen

def start(expected, lock_fd):
    request_id, launch = parse_start(args)
    if active.exists():
        session = active.resolve()
        record = session / "start-request"
        if request_id is not None and record.exists():
            saved = json.loads(record.read_text())
            if saved["key"] == request_id:
                if saved["launch"] != launch:
                    raise ValueError("This start does not match the launch operands for session "
                                     + session.name + " with the same --request-id")
                return wait_for_start(session)
        raise ValueError("Existing session " + session.name + ": use status and coordinate with its owner")
    screen = take_screen(expected)
    version, _ = check()
    config = launch.copy()
    if "appPath" in config:
        app = Path(config["appPath"]).resolve(strict=True)
        if not (app / "Contents/Info.plist").is_file():
            raise ValueError("Expected a macOS app bundle at " + str(app))
        config["appPath"] = str(app)
    files = payload["files"]
    digest = hashlib.sha256((version + json.dumps(files, sort_keys=True)).encode()).hexdigest()
    cache = root / digest
    cache.mkdir(exist_ok=True)
    cmd = ["-scheme", "WorkerDriverProof", "-destination", "platform=macOS,arch=arm64", "-derivedDataPath", str(cache / "Derived")]
    if not (cache / "ready").exists():
        for name, content in files.items():
            path = cache / name
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_text(content)
        print("Building the XCTest driver on the worker", file=sys.stderr, flush=True)
        subprocess.run(["xcodebuild", "build-for-testing", "-quiet", *cmd], cwd=cache, stdout=sys.stderr, check=True)
        (cache / "ready").touch()
    session = root / expected
    session.mkdir()
    (session / "config").write_text(json.dumps(config))
    (session / "cache").write_text(str(cache))
    (session / "driver").write_text(DRIVER)
    if request_id is not None:
        (session / "start-request").write_text(json.dumps({"key": request_id, "launch": launch}))
    with (session / "log").open("w") as log:
        proc = subprocess.Popen(
            [sys.executable, "-c", payload["supervisor"], str(session), str(lock_fd),
             "xcodebuild", "test-without-building", *cmd, "-parallel-testing-enabled", "NO",
             "-resultBundlePath", str(session / "run.xcresult")],
            cwd=cache, stdin=subprocess.DEVNULL, stdout=log, stderr=log,
            start_new_session=True, pass_fds=(lock_fd, screen.fileno()),
        )
    return wait_for_start(session, proc)

def finite_numbers(operands):
    """The operands as finite numbers, or None when one is not."""
    try:
        numbers = [float(value) for value in operands]
    except ValueError:
        return None
    return numbers if all(map(math.isfinite, numbers)) else None

def line_request(operands):
    """`--from X Y --to X Y` as the driver reads it, or None when the operands are something else."""
    if len(operands) != 6 or operands[0] != "--from" or operands[3] != "--to":
        return None
    coordinates = finite_numbers(operands[1:3] + operands[4:])
    return ["--from", *map(repr, coordinates[:2]), "--to", *map(repr, coordinates[2:])] if coordinates else None

def target_request(operands, allows_point):
    """The operands of an element or a point as the driver reads them, or None when they are neither."""
    if allows_point and len(operands) == 3 and operands[0] == "--point":
        coordinates = finite_numbers(operands[1:])
        return ["--point", *map(repr, coordinates)] if coordinates else None
    return operands if len(operands) == 2 and operands[0] in ("--id", "--text") else None

def numbered_request(action, operands):
    if action == "observe":
        valid = operands in ([], ["--tree-only"])
    elif action == "relaunch":
        valid = not operands
    elif action == "stop":
        valid = operands in ([], ["--quit"])
    elif action == "type":
        valid = len(operands) == 1
    elif action == "key":
        valid = len(operands) == 1 and re.fullmatch(
            r"(?:(?:cmd|shift|ctrl|opt)\+)*(?:return|tab|escape|delete|%s|[^+])" % "|".join(NAVIGATION_KEYS), operands[0])
    elif action == "drag":
        line = line_request(operands)
        return [action, *line] if line else None
    elif action == "hover" and operands[:1] == ["--from"]:
        steps = operands[6:] or ["--steps", "10"]
        line = line_request(operands[:6])
        valid = line and len(steps) == 2 and steps[0] == "--steps" and re.fullmatch(r"[1-9][0-9]?|100", steps[1])
        return [action, *line, *steps] if valid else None
    elif action == "scroll":
        # macOS keeps scrolling by the whole amount even after the test runner has ended, so the amount has a limit.
        amount = r"-?(?:0|[1-9][0-9]{0,3}|10000)"
        by = operands[-3:]
        target = target_request(operands[:-3], allows_point=True)
        valid = target and by[0] == "--by" and all(re.fullmatch(amount, value) for value in by[1:])
        return [action, *target, *by] if valid else None
    elif action in ("read", "click", "hover"):
        button = operands[:1] if action == "click" and operands[:1] == ["--secondary"] else []
        target = target_request(operands[len(button):], allows_point=action != "read")
        return [action, *button, *target] if target else None
    else:
        valid = False
    return [action, *operands] if valid else None

def refuse_older_driver(session, request, screenshot_requested):
    """Raises when the driver that the session started with cannot carry out the request."""
    driver = int((session / "driver").read_text())
    if screenshot_requested and driver < SCREENSHOT_DRIVER:
        raise ValueError(f"Session {session.name} has no post-input screenshot support; "
                         "stop it, then start a new session.")
    if request == ["stop", "--quit"] and driver < QUIT_DRIVER:
        raise ValueError(f"Session {session.name} was started by an older e2e, whose driver cannot quit the app; "
                         "stop it without --quit.")
    if request[:2] == ["click", "--secondary"] and driver == 2:
        raise ValueError(f"Session {session.name} was started by e2e 0.8, whose driver has no secondary click; "
                         "stop it, then start a new session.")
    if request[0] == "key" and request[1].split("+")[-1] in NAVIGATION_KEYS and driver < NAVIGATION_KEYS_DRIVER:
        raise ValueError(f"Session {session.name} was started by an older e2e, whose driver cannot press "
                         f"{request[1]}; stop it, then start a new session.")
    for name, first_driver in (("hover", HOVER_DRIVER), ("scroll", SCROLL_DRIVER)):
        if request[0] == name and driver < first_driver:
            raise ValueError(f"Session {session.name} was started by an older e2e, whose driver cannot {name}; "
                             "stop it, then start a new session.")

def run(lock_fd):
    expected = payload.get("session")
    if action == "_release":
        expected = args[0] if len(args) == 1 else None
    if action == "check":
        if expected is not None or args:
            raise ValueError("check takes no arguments")
        version, problems = check()
        reply = {"xcode": version}
        if problems:
            reply["warnings"] = [found["problem"] + "; " + found["hint"] for found in problems]
        return reply
    if action == "status" and args:
        raise ValueError("Use e2e ui [--session ID] status")
    if expected is None:
        if action == "status":
            return {"session": active.resolve().name if active.exists() else None}
        raise ValueError("Expected a session ID; see e2e ui --help")
    if not isinstance(expected, str) or not re.fullmatch(r"[0-9a-f]{32}", expected):
        raise ValueError("Invalid session ID")
    if action == "start":
        return start(expected, lock_fd)
    if not active.exists():
        raise ValueError("Session " + expected + " is no longer active")
    session = active.resolve()
    if session.name != expected:
        raise ValueError("Expected session " + expected + " but active session is " + session.name)
    if action not in ("status", "abort", "_release") and not (session / "driver").exists():
        raise ValueError("Session " + session.name + " was started by e2e 0.7; abort it, then start a new session.")
    if action == "abort":
        abort(session)
    alive, output = runner_alive(session), test_output(session)
    abort_requested = (session / "abort").exists()
    number = max((int(p.name.split("-")[1]) for p in session.glob("request-*")), default=0)
    # A test runner built by e2e 0.7 writes result-N.
    receipt_name = "receipt-%d" if (session / "driver").exists() else "result-%d"
    def receipt(i):
        nonlocal output
        if i and output is None:
            output = test_output(session)
        path = output / (receipt_name % i) if output else None
        return json.loads(path.read_text()) if path and path.exists() else None
    last = receipt(number)
    # Whether the last request has a receipt; nothing to say before the first request.
    outcome = request_outcome(number, last)
    if action == "_release":
        if (alive and not abort_requested) or not test_runner_gone(session):
            raise ValueError("Session changed; evidence retained")
        active.unlink()
        shutil.rmtree(session)
        if output:
            shutil.rmtree(output, ignore_errors=True)
        return {"released": session.name}
    if action == "status":
        if abort_requested or not alive:
            alive = not test_runner_gone(session)
        failure = None if alive else runner_failure(session)
        return dict(session=session.name, alive=alive, request=number, receipt=last, **outcome,
                    **({"failure": failure} if failure else {}), log=str(session / "log"))
    def ended_session(**fields):
        reply = dict(session=session.name, **fields, evidence=str(session), testOutput=str(output) if output else None)
        quit_error = quit_app(output) if args == ["--quit"] else None
        if quit_error:
            reply["quitError"] = quit_error
        return reply
    if action == "abort":
        return ended_session(request=number, receipt=last, **outcome)
    if abort_requested:
        raise ValueError("Abort requested; retry e2e ui --session " + session.name + " abort to collect evidence")
    if action == "stop" and not alive:
        if not test_runner_gone(session):
            raise ValueError(f"The session's test runner is still active; run e2e ui --session {session.name} abort")
        return ended_session()
    previous = json.loads((session / f"request-{number}").read_text()) if last else []
    if action == "stop" and previous[:1] == ["stop"]:
        raise ValueError("Test runner is shutting down; retry stop")
    json_refusals = payload.get("json_refusals") is True
    unknown = number > 0 and last is None
    if json_refusals and (not alive or unknown):
        effective_alive = alive or not test_runner_gone(session)
        if unknown or not effective_alive:
            return request_refusal(session, number, last, alive=effective_alive, submitted=False)
    if not alive:
        raise ValueError(runner_ended_message(session) + "; run e2e ui --session " + session.name + " stop to collect evidence; "
                         "add --quit to quit the app, which may still be running")
    if unknown:
        raise ValueError(f"{missing_receipt_message(number)}; "
                         f"run e2e ui --session {session.name} status before retry, and if the outcome stays unknown, "
                         f"verify the app's state, then run e2e ui --session {session.name} abort")
    if previous[:1] == [SCREENSHOT] and "ok" in last and screenshot_completion(output, number) is None:
        raise ValueError(f"Screenshot capture for request {number} is still in progress; "
                         f"retry after it completes or run e2e ui --session {session.name} abort if it stays stuck")
    request = numbered_request(action, args)
    screenshot_requested = (request is None and action in ("click", "hover", "scroll", "drag", "type", "key")
                            and args[-1:] == [SCREENSHOT])
    if screenshot_requested:
        request = numbered_request(action, args[:-1])
    if request is None:
        raise ValueError("Invalid action arguments; see e2e ui --help")
    refuse_older_driver(session, request, screenshot_requested)
    if screenshot_requested:
        # A leading marker in the numbered request is distinct from any literal operand.
        request = [SCREENSHOT, *request]
    number += 1
    temp = session / "pending"
    temp.write_text(json.dumps(request))
    temp.rename(session / ("request-%d" % number))
    for _ in range(600):
        reply = receipt(number)
        if reply is not None or not runner_alive(session):
            break
        time.sleep(.1)
    if reply is None:
        effective_alive = runner_alive(session) or not test_runner_gone(session)
        # A receipt can arrive on the final sleep or during the liveness check.
        reply = receipt(number)
        if reply is None:
            if request == ["stop", "--quit"] and not effective_alive:
                return ended_session()
            if json_refusals:
                return request_refusal(session, number, reply, alive=effective_alive, submitted=True)
            failure = None if effective_alive else runner_failure(session)
            ended = f"Test runner ended: {failure}; " if failure else ""
            raise ValueError(f"Action outcome unknown; {ended}inspect status for this session before issuing another action")

    reply.update(session=session.name, request=number)
    if screenshot_requested and "ok" in reply:
        reply.update(wait_for_screenshot(session, output, number))
    elif request == ["observe"]:
        png = output / ("window-%d.png" % number)
        if png.exists():
            reply.update(screenshot_png(png))
    if action == "stop":
        for _ in range(300):
            if not runner_alive(session) and test_runner_gone(session):
                reply["evidence"] = str(session)
                reply["testOutput"] = str(output)
                break
            time.sleep(.1)
        if "evidence" not in reply:
            raise ValueError("Test runner is still shutting down; retry stop")
    return reply

with (root / "lock").open("a") as lock:
    fcntl.flock(lock, fcntl.LOCK_EX)
    try:
        print(json.dumps(run(lock.fileno())))
    except Busy as exc:
        print(exc, file=sys.stderr)
        sys.exit(75)
    except (ValueError, OSError, subprocess.CalledProcessError) as exc:
        sys.exit(str(exc))
