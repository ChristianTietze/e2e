"""What about this worker's desktop gets in the way of UI tests. Runs before worker.py and, on its own, for `e2e doctor`."""
import json
import os
import plistlib
import subprocess
from xml.parsers.expat import ExpatError


def desktop_problems():
    """Dicts with a problem, a hint, and whether it stops every session. A state that cannot be read is no problem."""
    def output(*command):
        try:
            return subprocess.run(command, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL).stdout
        except OSError:
            return b""

    def text(*command):
        return output(*command).decode(errors="replace").strip()

    problems = []

    def add(problem, hint, stops_sessions=False):
        problems.append({"problem": problem, "hint": hint, "stopsSessions": stops_sessions})

    user = text("id", "-un")
    if text("stat", "-f", "%Su", "/dev/console") != user:
        add("SSH user must be signed in at the worker console", "sign in as %s on the worker's desktop" % user, stops_sessions=True)
    else:
        try:
            console = plistlib.loads(output("ioreg", "-n", "Root", "-d1", "-a"))["IOConsoleUsers"]
            locked = any(login.get("kCGSSessionOnConsoleKey") and login.get("CGSSessionScreenIsLocked") for login in console)
        except (plistlib.InvalidFileException, ExpatError, ValueError, KeyError, TypeError, AttributeError):
            locked = False
        if locked:
            add("The worker's screen is locked",
                "unlock it, and turn off the password after sleep or screen saver in System Settings > Lock Screen",
                stops_sessions=True)
    if "requires user authentication" in text("automationmodetool"):
        add("UI automation on the worker asks for a password",
            "run `automationmodetool enable-automationmode-without-authentication` on the worker as an administrator")
    if text("defaults", "read", "/Library/Preferences/com.apple.loginwindow", "autoLoginUser") != user:
        add("The worker does not sign in %s automatically, so UI tests fail after a restart until someone signs in" % user,
            "choose %s for automatic login in System Settings > Users & Groups; FileVault must be off for it" % user)
    return problems
