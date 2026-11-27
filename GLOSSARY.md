# e2e

`e2e` runs a project's commands on a worker and drives the worker's apps, so the host's desktop stays free.

## Machines

**Host**:
The Mac that runs `e2e`, typically the developer's own machine.
_Avoid_: Local machine, client

**Worker**:
The Mac that holds the host's project mirror, runs commands on it, and lends its desktop for UI automation; a VM on the host, a Mac on the desk, or a remote Mac alike.
_Avoid_: Guest, VM, remote host, runner, target, station

**Worker's hostname**:
The hostname or IP address under which the host reaches the worker.
_Avoid_: Host, SSH host

**Worker login**:
A user on a worker, written `user@hostname`; hosts that share a worker login share its one session.
_Avoid_: Endpoint, destination, SSH target
