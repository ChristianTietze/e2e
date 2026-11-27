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

## Directories

**Host root**:
The project directory on the host that `e2e` syncs to the worker.
_Avoid_: Project dir, source dir

**Worker root**:
The worker's mirror of the host root; files that exist only on the worker are removed on sync, except paths matching an exclude pattern.
_Avoid_: Guest root, remote dir, checkout

**Worker out**:
The directory on the worker where a run's project command leaves what it wants brought back; emptied by the clear phase.
_Avoid_: Guest out, output dir

**Host out**:
The host's copy of worker out after the latest pull, overwritten by every pull; a staging area, not a place to keep things.
_Avoid_: Results, artifacts dir, output dir

**History**:
The host directory that keeps one run folder per run and one session folder per session; unlike host out, nothing in it is overwritten by a pull.
_Avoid_: Results, collection, archive, cache

**Run folder**:
The folder in the history that keeps what one run brought back, assembled from host out after the pull.

**Session folder**:
The folder in the history that keeps one session's screenshots and session archive.

## What comes back

**Artifact**:
A file a run's project command leaves in worker out, brought back to the host by the pull; files written anywhere else on the worker are not artifacts.
_Avoid_: Output, results

**Evidence**:
What a session records about itself: its log, its requests and their receipts, and the test runner's output, wherever that record currently sits.
_Avoid_: Session data, logs, results

**Session archive**:
The packed copy of one session's evidence, brought to the host when the session ends.
_Avoid_: Tarball, evidence bundle
