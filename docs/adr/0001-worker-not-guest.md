---
status: accepted
---

# Call the second Mac the worker, not the guest

The Mac that `e2e` syncs to, runs commands on and drives was called the guest, which fits a VM on the host but not a Mac mini on the desk or a remote Mac, and `e2e` treats all three alike. We call it the worker everywhere, including config keys, trace phase names and file names, and rename them in 0.8 with migration paths instead of keeping "guest" in identifiers and "worker" in prose.

## Considered Options

- **Keep "guest" everywhere**: matches the existing keys and trace names, but describes only the VM setup and misleads anyone running against a physical or remote Mac.
- **"Worker" in prose, "guest" in identifiers**: avoids breaking changes, but readers would translate between two names for one machine on every page that shows a config key or trace line.
- **Other names** ("remote host", "runner", "station", "target"): "remote host" overloads host, "runner" collides with the process runner and Xcode's XCUITest runner, "station" reads as the developer's workstation, and "target" collides with Xcode targets.

## Consequences

`E2E_GUEST_*` keys, the `*_guest_*` trace phases, status lines, doctor checks, the worker-side `ui` driver files and the `guest-ui` skill all change name. Old names get no aliases: 0.8 switches to the new names in one step, and a retired config key or flag is an error that names its replacement, so a stale name cannot be ignored silently.
