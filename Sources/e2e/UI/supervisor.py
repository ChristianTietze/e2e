"""Own and cancel one detached xcodebuild process group; holding the screen lock it inherited until it exits."""
import os
from pathlib import Path
import signal
import subprocess
import sys
import time

session = Path(sys.argv[1])
lock_fd = int(sys.argv[2])
group = os.getpid()
# Keep the inherited lock through publication so a disconnected start remains discoverable.
(session / "pid").write_text(str(group))
(session.parent / "active").symlink_to(session)
os.close(lock_fd)
# The test runner reads active when it starts.
abort = session / "abort"
if abort.exists():
    sys.exit(0)
proc = subprocess.Popen(sys.argv[3:])

def has_children():
    processes = subprocess.check_output(["ps", "-axo", "pid=,pgid=,stat="], text=True, start_new_session=True)
    for row in processes.splitlines():
        pid, pgid, state = row.split()
        if int(pgid) == group and int(pid) != group and not state.startswith("Z"):
            return True
    return False

while not abort.exists():
    try:
        status = proc.wait(timeout=0.2)
    except subprocess.TimeoutExpired:
        continue
    if not has_children():
        (session / "ended").write_text(str(status))
        sys.exit(status)
    time.sleep(0.2)

# Give xcodebuild time to cancel any XCTest runner it launched through system services.
proc.send_signal(signal.SIGINT)
try:
    proc.wait(timeout=3)
except subprocess.TimeoutExpired:
    pass

# This process is the group leader. Its PID cannot be recycled while it signals the group.
signal.signal(signal.SIGTERM, signal.SIG_IGN)
os.killpg(group, signal.SIGTERM)
time.sleep(1)
os.killpg(group, signal.SIGKILL)
