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
A file of config keys in dotenv syntax with one clone's overrides; the project directory's `e2e/local.env` unless named otherwise. Its keys never reach the project command.
_Avoid_: Dotenv file, config file, .env

**Worker file**:
The file of config keys `~/.config/e2e/worker.env`, which says how the host reaches the worker and applies to every project on the host, below each project's own files.
_Avoid_: Global config, user config

**Project file**:
The committed file of config keys `e2e/project.env`, which says how the project uses `e2e` and at which release its usages were last checked. It holds no ssh keys.
_Avoid_: Shared config, team config

**Usages**:
A project's scripts and agent instructions that call `e2e`.
_Avoid_: Integration, call sites

**Behind**:
Said of a project whose usages were last checked against an older release than the installed `e2e`, or against none on record. With a newer release on record, the project is ahead.
_Avoid_: Outdated, out of date

**Config key**:
One `E2E_*` name and its value.
_Avoid_: Setting, variable, option

**Config**:
The values a command works with, each taken from a command-line flag, the environment, the env file, the project file, the worker file or the default, in that order of precedence.
_Avoid_: Settings, options

**Check**:
One condition the setup must meet, verified without changing anything; `doctor` reports the checks for runs, `ui check` those for starting a session.
_Avoid_: Preflight check, connectivity check, test

**Exclude pattern**:
A path that sync skips: it is not copied to the worker, and a copy already on the worker is not deleted. Pull ignores exclude patterns.
_Avoid_: Ignore, filter, inline exclude

**Exclude file**:
A file of exclude patterns, one per line; `e2e/excludes.rsync` unless the config names another.
_Avoid_: Ignore file, rsync filter

## Directories

**Project directory**:
The directory on the host that holds the project file, and that relative paths in the config resolve against; without a project file in the current directory or above it in the same Git checkout, the current directory.
_Avoid_: Project dir, project root

**Host root**:
The directory on the host that `e2e` syncs to the worker; the project directory unless the config names another.
_Avoid_: Source dir

**Worker root**:
The worker's mirror of the host root; files that exist only on the worker are removed on sync, except worker out and paths matching an exclude pattern.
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

## Runs

**Run**:
One `exec` or `provision` invocation, from preflight to pull; it holds the screen lock from after preflight until it ends.
_Avoid_: Job, build, execution

**Project command**:
The project's own command that a run executes in the worker root, given after `--`; for `provision`, the provision script.
_Avoid_: Guest command, remote command, worker command

**Phase**:
One stage of a run, always in this order: preflight, sync, clear, execute, pull. `provision` and `--no-clear-out` skip clear.
_Avoid_: Step, stage

**Preflight**:
The phase that confirms the host can reach the worker before anything on either side changes.
_Avoid_: Check, ping, connectivity test

**Sync**:
The phase that makes the worker root a mirror of the host root.
_Avoid_: Push, upload, sync host to guest

**Clear**:
The phase that empties worker out before the project command runs.
_Avoid_: Clean, clear guest out

**Execute**:
The phase that runs the project command on the worker.
_Avoid_: Guest exec, run

**Pull**:
The phase that copies worker out into host out; it runs even when the project command fails.
_Avoid_: Fetch, download, pull artifacts

**Interrupted run**:
A run that gets SIGINT or SIGTERM: it starts no further phase, skips pull, ends its project command on the worker, and only then frees the screen lock.
_Avoid_: Cancelled run, aborted run

## Sessions

**Screen lock**:
The one lock per worker login that runs, sessions and holds take, so whatever e2e drives on the worker's screen takes turns. Its holder line says who has it.
_Avoid_: Worker lock, lock name, named lock

**Hold**:
An `e2e lock hold` that keeps the screen lock from the host for work outside e2e, such as a screen recording, until its command exits or Ctrl-C.
_Avoid_: Reservation, lease

**Session**:
One `ui` session on a worker login, from `start` to `stop` or `abort`, spanning many invocations.
_Avoid_: Run, UI run

**Request**:
One action a session hands to the worker's driver, numbered without gaps from the session's start.
_Avoid_: Step, command, call

**Receipt**:
What the driver writes back for one request; an error receipt means no input reached the app.
_Avoid_: Result, answer, response

**Reply**:
The JSON that one `e2e ui` invocation prints on stdout; for a request it carries the receipt together with `session` and `request`.
_Avoid_: Response, result, output

**Selector**:
How a request picks exactly one element in the app: by identifier, by text (its title or label), or by a point in the window.
_Avoid_: Locator, query, matcher

**Outcome**:
Whether the last request has a receipt: answered if it has, unknown if it has not, in which case verify the app's state before repeating the request. A session without requests has no outcome.
_Avoid_: State

**Test runner**:
The XCTest process on the worker that carries out a session's requests in the app.
_Avoid_: Runner, driver process

**Stop**:
The request that ends a session normally: the test runner finishes, and the session archive comes to the host.

**Abort**:
Ending a session without a request: the test runner is ended from outside, and the session archive comes to the host. Used when stop cannot finish.
_Avoid_: Kill, cancel
