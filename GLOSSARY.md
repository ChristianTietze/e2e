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

## Setup

**Env file**:
A file of config keys in dotenv syntax that configures `e2e`; `.e2e.env` in the current directory unless named otherwise. Its settings never reach the project command.
_Avoid_: Dotenv file, config file, .env

**Config key**:
One `E2E_*` name and its value.
_Avoid_: Setting, variable, option

**Config**:
The values a command works with, each taken from a command-line flag, the environment, the env file or the default, in that order of precedence.
_Avoid_: Settings, options

**Check**:
One condition the setup must meet, verified without changing anything; `doctor` reports the checks for runs, `ui check` those for starting a session.
_Avoid_: Preflight check, connectivity check, test

**Exclude pattern**:
A path that sync skips: it is not copied to the worker, and a copy already on the worker is not deleted. Pull ignores exclude patterns.
_Avoid_: Ignore, filter, inline exclude

**Exclude file**:
`e2e/excludes.rsync`, which holds exclude patterns one per line.
_Avoid_: Ignore file, rsync filter
