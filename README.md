# e2e

> "Automation Running"? Not on my machine!

`e2e` runs your existing test/build commands on a worker, a second Mac (usually a VM on your host), over SSH + rsync, so UI automation stays isolated from your host desktop.

## Why use this

- Keep host mouse/keyboard free while XCUITests run on the worker.
- Reuse your existing project commands (`make`, `xcodebuild`, scripts).
- Get deterministic orchestration: sync -> execute -> pull.
- Drive an app on the worker by hand or from an agent (`e2e ui`): click, right-click, hover, scroll, type, read the accessibility tree, take screenshots.
- Capture machine-readable JSONL traces for debugging and regression tests.

## Install or update locally

From this checkout, run `./scripts/install-local`. It builds the current source in release mode and installs the executable, its XCTest driver, its changelog and the guidance of `e2e usage` together. Put `$HOME/.local/bin` first on your `PATH`. From any directory, `command -v e2e` should print `$HOME/.local/bin/e2e`, and `e2e --version` should print the newest release in CHANGELOG.md. Rerun the same installer after updating the checkout, then follow [`e2e changelog`](#e2e-changelog) in each project that `e2e` says is behind.

## Upgrading from 0.7

0.8 renames keys, flags, reply fields and messages without aliases, and refuses the old names with an error that names the new one. Upgrade in this order:

1. With 0.7 still installed, stop or abort every active `ui` session.
2. Copy anything you want to keep out of `E2E_HOST_OUT/ui`; 0.8 writes screenshots and session archives to the history instead, and the next pull deletes that folder.
3. Install 0.8 on every host that uses the worker (`./scripts/install-local`). Do this before step 4: 0.7 does not know the new keys.
4. Rename keys in every env file (`.e2e.env` and files passed with `--env-file`, for example `~/.config/e2e/*.env`), in shell profiles and in CI: `E2E_GUEST_ROOT` to `E2E_WORKER_ROOT`, `E2E_GUEST_OUT` to `E2E_WORKER_OUT`, `E2E_CLEAR_GUEST_OUT` to `E2E_CLEAR_WORKER_OUT`, `E2E_TIMEOUT_SSH` to `E2E_CONNECT_TIMEOUT`. Set `E2E_HISTORY_DIR` if `e2e-history` in the host root does not suit you. Run `e2e doctor`; it names any retired key left over.
5. Add `e2e-history/`, or your `E2E_HISTORY_DIR` if it lies inside the host root, to `.gitignore`. The first run after upgrading writes a run folder there that holds a full copy of host out.
6. Relink the agent skill as `worker-ui` wherever `guest-ui` is linked (for example `~/.agents/skills/guest-ui`).
7. Update scripts and agent instructions: flags (`--connect-timeout`, `--text`), reply fields (`request`, `answered`), stderr patterns (`Starting worker session`), trace phases (`sync`, `clear`, `execute`, `pull`), `e2e config` source labels (`(not set)`), archive entries (`receipt-N`), and the history location for screenshots and archives.
8. The first `ui start` rebuilds the XCTest driver on the worker; old builds under `/tmp/e2e-ui-<uid>/` can be deleted.

CHANGELOG.md lists every renamed string.

## Quick start

```bash
e2e config set --env-file ~/.config/e2e/worker.env E2E_SSH_HOST vm.local  # once per host
e2e config set --env-file ~/.config/e2e/worker.env E2E_SSH_USER builder   # once per host
e2e init                        # create the project's config files in e2e/
e2e config set -e e2e/project.env E2E_WORKER_ROOT /Users/builder/work/project
e2e doctor                      # verify the host, the worker and the connection
e2e config                      # inspect resolved configuration
e2e exec -- make smoke          # sync, execute, pull
```

## Commands

### `e2e init`

```
e2e init
```

Creates the project's config files in the current directory, without overwriting existing ones:

- `e2e/project.env`: the [project file](#configuration), to commit. It holds `E2E_VERSION`, set to the installed release, and an empty `E2E_WORKER_ROOT` to fill in. In a project that already has `.e2e.env` or `e2e/excludes.rsync`, `E2E_VERSION` is left out, because its scripts and agent instructions have not been checked against this release.
- `e2e/excludes.rsync`: default rsync exclude patterns (`.git/`, `.build/`, `.env`, `e2e-out/`, etc.). Add other files with secrets; delete the `.env` line if the project needs that file on the worker. They also cover `e2e/local.env`, `e2e/history/` and `.e2e.env` of projects nested in this one, which sync otherwise copies. An existing file is left as it is, so add those patterns to it yourself if the host root holds other projects.
- `e2e/.gitignore`: covers `e2e/local.env` and `e2e/history/`. An existing one keeps its lines and gets those it lacks.

The last line names the next command to run. A second `init` changes nothing. Host out, `e2e-out/`, is not covered: add it to the project's own `.gitignore`.

### `e2e doctor`

```
e2e doctor [-e|--env-file <path>] [-t|--connect-timeout <seconds>]
```

Runs a checklist that validates your setup end-to-end:

| # | Check                                    | What it does                                                                         |
|---|------------------------------------------|--------------------------------------------------------------------------------------|
| 1 | `config loaded`                          | parses config and checks required keys                                               |
| 2 | `host tool present: X`                   | looks for `ssh`, `rsync`, `xcodebuild` on PATH; `host tool missing: X` when it fails |
| 3 | `host rsync supports --mkpath`           | runs `rsync --mkpath --version` to verify support                                    |
| 4 | `ssh reaches the worker`                 | `ssh <opts> user@host "echo ok"`                                                     |
| 5 | `worker tool reachable: X`               | checks `rsync`, `xcodebuild`, `mise` over SSH                                        |
| 6 | `worker bash: PATH VERSION`              | names the `bash` that project commands get over SSH; never fails                     |
| 7 | `host xcodebuild version readable`       | runs `xcodebuild -version` locally; listed only when it fails                        |
| 8 | `host/worker xcodebuild -version parity` | compares `xcodebuild -version` output; fails on mismatch                             |
| 9 | `worker disk space`                      | reads the free space on the worker root's disk; never fails                          |
| 10 | `worker desktop ready for UI tests`     | looks for a signed-in user, a locked screen, UI automation that asks for a password, and missing automatic login; never fails |

Output marks each check `[x]` (passed), `[ ]` (failed, followed by a hint), `[-]` (skipped) or `[!]` (worth knowing, without failing `doctor`: a problem of the worker's desktop followed by a hint, or low disk space followed by the largest folders next to the worker root and Derived Data, with the date the folder itself, not a file in it, last changed). Checks 5, 6, 8 and 9 are for runs: without `E2E_WORKER_ROOT` they are skipped with `(skipped: E2E_WORKER_ROOT not set)`, and `doctor` still checks the connection. When SSH is unreachable, the worker checks are skipped rather than reported as missing tools:

```
[x] config loaded
[x] host tool present: ssh
[x] host tool present: rsync
[x] host tool present: xcodebuild
[x] host rsync supports --mkpath
[ ] ssh reaches the worker
    hint: verify E2E_SSH_HOST/E2E_SSH_USER/E2E_SSH_PORT, SSH key access, and the options for this host in ~/.ssh/config
[-] worker tool reachable: rsync (skipped: no SSH connection)
[-] worker tool reachable: xcodebuild (skipped: no SSH connection)
[-] worker tool reachable: mise (skipped: no SSH connection)
[-] worker bash (skipped: no SSH connection)
[-] host/worker xcodebuild -version parity (skipped: no SSH connection)
[-] worker disk space (skipped: no SSH connection)
[-] worker desktop (skipped: no SSH connection)
```

Exits `0` when all checks pass, `1` if any check fails.

macOS ships bash 3.2 as `/bin/bash`, and a script that starts with `#!/usr/bin/env bash` gets it unless another `bash` comes first on the `PATH` of a non-interactive SSH session. Bash 3.2 rejects, for example, `"${ARR[@]}"` of an empty array under `set -u`. Install a newer `bash` on that `PATH`, or write scripts for 3.2.

### `e2e config`

```
e2e config [-e|--env-file <path>] [<key>]
```

Prints the resolved configuration after merging the worker file, the project file, the env file, environment variables and defaults, with the source of each value. In a project with a project file, it prints the same from every subdirectory.

- With no arguments, prints all `KEY=value` pairs (one per line).
- With a key name, prints the value for that key.

Each value is followed by its source: `(from environment)`, `(from <file path>)` with the env file, the project file or the worker file, `(default)`, or `(not set)` for a key with no value. An empty value in one of the files or the environment counts as unset, also over a value from a lower source, except for `E2E_RSYNC_OPTS`, where it means no options, and `E2E_WORKER_START`, where it means no start. When it hides a value that a command needs, the error names where the empty value is set.

When a retired key is still set, `e2e config` prints what the current keys resolve to, if they do, names each retired key on stderr as `error: config: ...` and exits `1`.

Output goes to stdout so it's pipeable:

```bash
e2e config                              # all keys
e2e config E2E_SSH_HOST                 # just the value
HOST=$(e2e config E2E_SSH_HOST | sed 's/ ([^)]*)$//')  # capture the bare value
e2e config --env-file ci.env            # read ci.env instead of e2e/local.env
```

### `e2e config set`

```
e2e config set [-e|--env-file <path>] [KEY VALUE]
```

Updates a config key in the env file, or in the file named with `--env-file`, creating the file and its folder when missing. When the file is a symlink, for example into a dotfiles folder, the link stays and the file it leads to is updated. A file that exists but cannot be read as UTF-8 is an error and stays as it is. It refuses to write an ssh key into `e2e/project.env`, and `E2E_VERSION` into any file, because [`e2e changelog --done`](#e2e-changelog) sets that. The path after `--env-file` is relative to the current directory, so run `config set -e e2e/project.env` in the project directory: below it, the command exits `1` instead of creating a second project there. To make a folder a project of its own, run `e2e init` in it first.

- With `KEY VALUE`, writes the specified value non-interactively.
- With no arguments, walks through every configuration key in order, showing the current value as the default. Press Enter to keep it, or type a new value. Only keys whose values change are written back to the file.

When the env file still sets the retired key that the key replaces (for example `E2E_GUEST_ROOT` for `E2E_WORKER_ROOT`), its line is renamed in place, and the walkthrough offers its value.

Validates types: integers for port/timeout keys, within their ranges (see [Configuration](#configuration)), booleans for toggle keys.

```bash
e2e config set E2E_LOCK_WAIT 600                                     # for this clone, in e2e/local.env
e2e config set -e e2e/project.env E2E_WORKER_ROOT /Users/me/work/app  # for the project
e2e config set -e ~/.config/e2e/worker.env E2E_SSH_PORT 2222         # for this host; validated as integer
e2e config set                                # interactive walkthrough
```

### `e2e exec`

```
e2e exec [options] -- <command...>
```

The main command. Syncs your project to the worker, runs a command there, and pulls artifacts back.

**Options:**

| Flag                                       | Default    | Description                                     |
|--------------------------------------------|------------|-------------------------------------------------|
| `--no-clear-out`                           | clears     | skip clearing `E2E_WORKER_OUT` before execution |
| `--keep-tmp`                               | deletes    | keep the command's `TMPDIR` on the worker until the next run |
| `-v`, `-p`, `--verbose`, `--print-command` | off        | print each ssh/rsync command before running it  |
| `-n`, `--dry-run`                          | off        | print the commands of every phase, run nothing  |
| `--json`                                  | off        | write one JSON result to stdout. Incompatible with `--dry-run` |
| `-e`, `--env-file <path>`                  | `e2e/local.env` | env file (dotenv syntax)                   |
| `-t`, `--connect-timeout <seconds>`        | `5`        | seconds ssh may take to connect                 |

**Pipeline phases:**

1. **Preflight** — verifies ssh reaches the worker (`ssh … 'echo ok'`).
2. **Sync** — `rsync` the project from `E2E_HOST_ROOT` to `E2E_WORKER_ROOT`.
3. **Clear** — `rm -rf` + `mkdir -p` on `E2E_WORKER_OUT` (unless `--no-clear-out`).
4. **Execute** — runs your command via `ssh … "cd '<worker_root>' && '<arg>' '<arg>' …"`.
5. **Pull** — `rsync` artifacts from `E2E_WORKER_OUT` to `E2E_HOST_OUT`.

Each argument after `--` is quoted on its own, so shell syntax such as `&&`, pipes or globs reaches the worker as literal text. Wrap it in a shell when you need it: `e2e exec -- sh -c 'make build && make smoke'`.

Pull runs even if the project command fails, so you still get test artifacts. An interrupted run skips any remaining phases. By default, a failed pull supplies the exit code when the project command succeeded. When the project command failed, `exec` forwards its exit code regardless of the pull outcome.

The worker's screen takes one holder at a time, whatever the worker root: every `exec` and `provision` run, every `e2e ui` session and every [`e2e lock hold`](#e2e-lock) takes the screen lock, `/tmp/e2e-lock-<uid>/screen.lock` on the worker, so they take turns. A run takes it after preflight, held by one extra ssh connection until the run ends, so runs from any host take turns. A second run fails before sync with `error: worker busy: screen held by <holder>; retry when it ends` and exits `75`, where `<holder>` says who holds it, for example `run on /Users/runner/work/app since 2026-12-13T10:00:00.000Z from host mymac`, `ui session <id> since …` or `hold for <reason> since …`. Ordinary `exec` also forwards a project exit of `75`, so retry only when stderr holds a line starting with `error: worker busy:`. The lock ends with its connection, also when the host process dies. While the run lasts, the host sends a heartbeat over that connection every 10 seconds. A holder that hears none for 30 seconds, because its host went to sleep or lost its network, frees the lock, so a vanished host blocks the screen for at most about 30 seconds.

Runs that do not touch the screen, such as builds, take turns too: one worker login has one screen. To run jobs side by side, for example in CI, give each its own worker login or worker. Only processes of one worker login share the lock.

`e2e lock status` shows who holds the screen. On the worker, `pgrep -lf '^/usr/bin/lockf -k -s -t 0 /tmp/e2e-lock-'` lists the holder of a run or hold. To free one by hand, for example one held by a host that went silent with its connection still open, end it with `pkill -f '^/usr/bin/lockf -k -s -t 0 /tmp/e2e-lock-<uid>/screen.lock'`; a run that still holds it goes on without the lock. A `ui` session holds the screen until its test runner ends; end it with `e2e ui --session ID stop` or `abort`.

To wait for a held screen instead of failing, set `E2E_LOCK_WAIT` to the seconds a run or hold may wait. One that finds the screen held then prints `[e2e] worker busy: screen held by <holder>; waiting up to <seconds> seconds` on stderr and waits up to that long, and prints `[e2e] lock taken after waiting <n>s` once it has the lock. A run that gets the lock at once prints `[e2e] lock taken`. If the lock's connection does not close within 5 seconds at the end, a run or hold prints `[e2e] the lock connection did not close within 5s; terminating it`. `e2e ui start` does not wait: it fails as busy at once. When the wait runs out, it fails as busy, as above. Which waiting run goes next is up to the worker, not the order they came in. Ctrl-C or SIGTERM ends the wait with `error: interrupted by SIGINT` (or `SIGTERM`). An agent that runs `e2e` under a command timeout should keep the wait below that timeout, or run `e2e` in the background.

An interrupted run, one that gets SIGINT (Ctrl-C) or SIGTERM, starts no further phase and skips pull. During execute it first ends the project command on the worker and frees the lock only then: execute records its run ID and process group in the worker's `/tmp/e2e-lock-<uid>/` directory, and a second ssh connection sends that process group SIGTERM, then SIGKILL if it still runs 10 seconds later. The run prints `[e2e] SIGINT received, ending the project command on the worker...` and `[e2e] project command ended`, then `error: interrupted by SIGINT`, and exits `130` (`143` for SIGTERM). Further signals meanwhile are ignored. When the project command has not ended 5 seconds after SIGKILL, for example because the worker became unreachable, the run prints `[e2e] project command did not end and may still run on the worker` and frees the lock anyway. A host process that cannot react, because it was killed with SIGKILL or the host went down, leaves a project command already running on the worker; it may still write worker out while the next run starts, and the next run neither waits for it nor ends it.

The project command gets an empty scratch folder on the worker as `TMPDIR`, inside `/tmp/e2e-lock-<uid>/tmp` and readable only by the worker login. It is deleted when the command ends, also when the command fails or is interrupted. What a lost connection or a crash leaves behind, the next run on this worker login deletes, unless processes of that earlier command are still alive, or its process group's number has been taken by another. A volume still mounted in the folder keeps its files, and what cannot be deleted is named on stderr. `--keep-tmp` keeps the folder until the next run and prints its path. When the folder cannot be created, the run says so and goes on with the login's own `TMPDIR`. Python and most Unix tools put temporary files in `TMPDIR`; on macOS a plain `mktemp -d` and Foundation's `temporaryDirectory` do not, so write `mktemp -d "$TMPDIR/name.XXXXXX"`.

When less than 50 GB and less than a fifth of the worker's disk is free after the command, the run says so in one line on stderr. Apart from sync's `--delete` in the worker root, `e2e` deletes nothing outside the scratch folder and worker out, because it cannot know who owns it; `e2e doctor` lists the largest folders.

Host out is staging. Each pull makes it a copy of worker out, deleting what worker out no longer has. After the pull, every run that got that far copies host out, or the folder it leads to when it is a symlink, into its own run folder in the history, `E2E_HISTORY_DIR/runs/<UTC start>-<id>/`, and prints its path. Nothing else writes to host out, and nothing overwrites the history. You can prune it yourself. When the run folder cannot be saved, the run says so and identifies where to find files from a successful pull. Ordinary `exec` exits `1` if the project command and pull succeeded, and keeps their exit code otherwise. When host out or the history lies inside the host root, sync leaves it out, with the folder it leads to when it is a symlink, so it never reaches the worker and the previous pull is not uploaded again. When worker out lies inside the worker root, sync leaves it alone too: rsync's `--delete` does not remove it, so `--no-clear-out` and `provision` keep what it held, and what the host root has at that path is not copied. This also holds when either side has a symlink at that path. It does not hold when a parent folder of worker out inside the worker root is a symlink on either side: sync then replaces the link on the worker with what the host root has there, or fails, so worker out may no longer lead to what it held. To keep worker out on another disk, set `E2E_WORKER_OUT` to its path there, outside the worker root. This compares the two paths as written, so write worker out with the worker root's own spelling and without `..` after it. Sync also always leaves out `e2e/local.env`, `e2e/history/` and, in a project with a project file, an older `e2e-history/`, whatever the exclude file includes. A lone `!`, which makes rsync forget every pattern before it, is therefore a config error in the exclude file and in `E2E_RSYNC_EXCLUDES`. The only way to copy these files is a `!` in `E2E_RSYNC_OPTS` followed by an include there. The rest of `e2e/` is copied, so the project can keep scripts for the worker there. The history and host out must not lie inside each other, since every pull would overwrite the history. That includes one that lies inside the other through a symlink. Such a config exits `1`.

Status lines go to stderr:

```
[e2e] preflight...
[e2e] preflight completed in 0.20s
[e2e] lock taken
[e2e] sync...
[e2e] sync completed in 0.19s
[e2e] clear...
[e2e] clear completed in 0.02s
[e2e] execute...
[e2e] execute completed in 0.02s
[e2e] pull...
[e2e] pull completed in 0.02s
[e2e] run folder: /Users/me/project/e2e/history/runs/20261127T162500.123Z-487edce1
[e2e] total runtime 0.47s
```

The execute line reads `completed` whatever the command's exit code. A failed preflight, sync, clear or pull prints `failed after` and stops with `error: preflight failed (exit 255)`.

`--dry-run` prints one line per command, ready to paste into a shell. Pasted, the `[lock]` line takes the screen lock and holds it until its stdin closes (Ctrl-D) or stays silent for 30 seconds (press Return to keep it), so later runs fail as busy meanwhile. The `[execute]` line is shortened here at each `…`, where it sets up and deletes the scratch folder:

```
[e2e] dry run: nothing executed. These commands would run, in order:
[preflight] ssh -p 22 -o ConnectTimeout=5 -o BatchMode=yes -o StrictHostKeyChecking=accept-new runner@vm.local 'echo ok'
[lock] ssh -p 22 -o ConnectTimeout=5 -o BatchMode=yes -o StrictHostKeyChecking=accept-new runner@vm.local 'umask 077; d=/tmp/e2e-lock-$(id -u); mkdir -p "$d" || exit 1; f="$d/screen"; /usr/bin/lockf -k -s -t 0 "$f.lock" /bin/bash -c '\''printf "%s\n" "$1" > "$0.holder"; echo locked; while IFS= read -r -t 30 _; do :; done'\'' "$f" '\''run on /Users/runner/work/project since 2026-11-27T16:25:00.123Z from host mymac'\''; s=$?; if [ $s -eq 75 ]; then cat "$f.holder" 2>/dev/null; fi; exit $s'
[sync] rsync --exclude /e2e/local.env --exclude /e2e/history --exclude /e2e-out --exclude /e2e-history -az --delete --mkpath --exclude /e2e/local.env --exclude /e2e/history --exclude /e2e-out --exclude /e2e-history -e 'ssh -p 22 -o ConnectTimeout=5 -o BatchMode=yes -o StrictHostKeyChecking=accept-new' /Users/me/project/ runner@vm.local:/Users/runner/work/project/
[clear] ssh -p 22 -o ConnectTimeout=5 -o BatchMode=yes -o StrictHostKeyChecking=accept-new runner@vm.local "rm -rf '/Users/runner/work/project/e2e-out' && mkdir -p '/Users/runner/work/project/e2e-out'"
[execute] ssh -p 22 -o ConnectTimeout=5 -o BatchMode=yes -o StrictHostKeyChecking=accept-new runner@vm.local 'cd '\''/Users/runner/work/project'\'' && { echo '\''487edce1'\'' $$ > "/tmp/e2e-lock-$(id -u)/2ab71d1e1f381b99.execute" || :; } 2>/dev/null && { …; (trap '\'':'\'' TERM; '\''make'\'' '\''smoke'\'') …; exit $e2e_status; }'
[pull] rsync -az --delete --mkpath -e 'ssh -p 22 -o ConnectTimeout=5 -o BatchMode=yes -o StrictHostKeyChecking=accept-new' runner@vm.local:/Users/runner/work/project/e2e-out/ /Users/me/project/e2e-out/
```

**Examples:**

```bash
e2e exec -- make smoke
e2e exec --no-clear-out --verbose -- make xctest
e2e exec --json -- make smoke
e2e exec -n -- make smoke
e2e exec --env-file ci.env --connect-timeout 10 -- make smoke
```

#### JSON results

Put `--json` before `--` to get one newline-terminated JSON object on stdout after the run. Parsed invocations produce the object even if config loading fails. SSH and rsync output, both project streams, progress, and verbose diagnostics go to stderr. When `E2E_TRACE_FILE` and stdout share a destination, `exec` skips tracing to preserve the JSON result. Help and argument errors keep their usual streams.

| Field | Value |
|---|---|
| `resultVersion` | `1` |
| `projectExitCode` | The shell status confirmed by the worker, or `null` if unknown. A later failure or host interruption preserves any status already confirmed. |
| `runFolder` | The saved run folder's path, or `null`. If pull failed, a saved folder is a snapshot of possibly incomplete or stale host out. |
| `phases` | Attempted phases in order, each with a `phase` and a `status` of `succeeded`, `failed`, or `interrupted`. An entry includes `exitCode` or `message` when available. Execute succeeds when SSH delivers a confirmed project status and exits successfully, even when the project command exits nonzero. |
| `history` | An independent outcome with a `status` of `notAttempted`, `saved`, or `failed`. Failure includes a `message` that names host out if pull succeeded. |
| `error` | `null` on success. An error includes a stable `code`, a `message`, and the relevant `phase`, subprocess `exitCode`, or numeric `signal` when available. A host interruption takes precedence over other errors. Otherwise, the first e2e failure is primary. Later phase and history failures remain visible in their own outcomes. |

A `workerBusy` error includes `kind: "temporary"`, `held` as `"screen"`, and `holder` when known. Retry after the holder finishes. After `transportLost` with an unknown project status, the project command could still be running or could already have finished. Verify its state before repeating the command. Do the same after `executeUnconfirmed`, which means SSH exited successfully without supplying a valid completion record.

### `e2e provision`

```
e2e provision -s|--script <path> [-e|--env-file <path>] [-t|--connect-timeout <seconds>]
```

Runs a provisioning script on the worker. The script must be inside `E2E_HOST_ROOT` so it gets synced over before execution.

Under the hood this is `e2e exec` with:

- the command set to `bash <relative-script-path>`
- clearing worker out disabled

```bash
e2e provision --script setup/bootstrap.sh
```

### `e2e ui`

```
e2e ui check
e2e ui start [--request-id KEY] (--bundle-id ID | --app WORKER_PATH) [--idle SECONDS] [-- ARGS...]
e2e ui [--session ID] status
e2e ui --session ID observe [--tree-only]
e2e ui --session ID click [--secondary] (--id IDENTIFIER | --text TEXT | --point X Y) [--screenshot]
e2e ui --session ID hover (--id IDENTIFIER | --text TEXT | --point X Y | --from X Y --to X Y [--steps N]) [--screenshot]
e2e ui --session ID scroll (--id IDENTIFIER | --text TEXT | --point X Y) --by DX DY [--screenshot]
e2e ui --session ID drag --from X Y --to X Y [--screenshot]
e2e ui --session ID read (--id IDENTIFIER | --text TEXT)
e2e ui --session ID type TEXT [--screenshot]
e2e ui --session ID key CHORD [--screenshot]  (cmd+, shift+, ctrl+, opt+ with a character, return, tab, escape, delete, up, down, left, right, home, end, pageup or pagedown)
e2e ui --session ID relaunch
e2e ui --session ID stop [--quit]
e2e ui --session ID abort [--quit]
```

Drives a native app on the worker's desktop through a resumable XCTest session. Every action except `check`, `start` and bare `status` needs the session ID that `start` returns. Put `-e`/`--env-file` and `-t`/`--connect-timeout` before the action. Replies are JSON on stdout. `request` numbers every request the driver received; its receipt is what the driver wrote back for it, and an error receipt means no input reached the app. Scoped `status` and `abort` return the last `request`, its `receipt` and an `outcome`: `answered` when that request has a receipt, `unknown` when it has none, absent before the first request. When a failure in XCTest ended the test runner, `status` adds it as `failure`.

A driver error receipt exits 1 and includes an `error` key on stdout. No input reached the app, so the request is safe to retry. Worker refusals also exit 1 and by default print plain text on stderr with empty stdout. Two refusals guard against sending more input to a session in doubt:

- `Test runner ended; run e2e ui --session ID stop to collect evidence; add --quit to quit the app, which may still be running`. A failure in XCTest that ended it stands after a colon, as in `Test runner ended: Element Button, …, identifier: 'off', title: 'off' is not hittable; run …`.
- `Request N has no receipt and its input may have reached the app; run e2e ui --session ID status before retry, and if the outcome stays unknown, verify the app's state, then run e2e ui --session ID abort`

XCTest ends the test runner when it cannot reach an element that a pointer action selects, and calls that element "not hittable". It scrolls a row into view and opens the menu of a menu item by itself, but it cannot reach an element outside the screen, nor scroll at one that another view covers. Then run `stop`, start a new session, and move the window or use `--point X Y`.

Put `--json-refusals` before the action, as in `e2e ui --json-refusals --session ID observe --tree-only`. A supported refusal exits 1 and prints one JSON object on stdout. Its `refusal.code` is `runner_ended` when the test runner has ended or `missing_receipt` when a request has no receipt and the test runner is still alive. The reply identifies the `session` and `request` in doubt, or the last request when the test runner has ended. Before the first request, `request` is 0 and `outcome` is absent. Otherwise `outcome` is `answered` or `unknown`. The invocation that published a request can time out with `submitted: true`. A later refusal for the same request has `submitted: false`.

Each entry in the ordered `actions` array has a `purpose`, a `destructive` flag, and a `when` condition. Run command entries as `argv` arrays from `cwd` with the original config environment. The `inspect_app` entry has no `argv` and calls for manual inspection. Check fresh scoped `status` for the same session and request before acting on cleanup guidance. Discard that guidance if status fails or the session or request has changed. Scoped status describes the last request only. A late successful receipt settles the request. A late error receipt confirms no input reached the app and restores the retry guarantee.

While the request stays unresolved, use `inspect_app` to check the worker desktop or the app's saved state before cleanup. Use destructive `abort` only after inspection and an explicit caller choice while fresh status shows the same request is unknown and the test runner is alive. Use `stop` when fresh status shows the same request and an ended test runner, after inspection if the request remains unresolved. In that case `stop` collects the session archive and releases the session. Replaying a request always requires a separate caller decision.

`stop` leaves the app running on the worker. `stop --quit` force-quits it first, whether `start` got `--app` or `--bundle-id`: its unsaved changes are lost, and it cannot clean up after itself. It also works after the test runner has ended, for example at the idle timeout: the session records the process it launched, and only that process is quit. `abort` leaves the app running too, and `abort --quit` force-quits it once the test runner is gone. The session ends and the archive comes back in any case. When the app may still be running, for example because its process is unknown, the reply still exits 0 but has `quitError`.

`e2e ui check` and `start` refuse a worker whose screen is locked or whose SSH user is not signed in at the console. The reply of `check` has a `warnings` array when UI automation asks for a password or the worker does not sign in the user automatically; a session may still start.

From a configured project run `e2e ui check`, then `e2e ui start --bundle-id com.apple.TextEdit`. Save the session ID returned by start. With that ID in `SID`, run `e2e ui --session "$SID" key cmd+n`, `e2e ui --session "$SID" type "e2e smoke text"`, then `e2e ui --session "$SID" observe` to retrieve the tree and screenshot. Run `e2e ui --session "$SID" stop --quit` to quit TextEdit and collect the session archive. Use `observe --tree-only` to return the accessibility tree without capturing or transferring a PNG. `click`, `hover`, `scroll` and `read` select one element: `--id IDENTIFIER` by its accessibility identifier, `--text TEXT` by a title or label equal to the text, ignoring surrounding whitespace (observe prints both as `title:` and `label:`). A selector that matches several elements sends no input and lists up to five matches, each by identifier, title and label. When any match lies in a window, it lists only matches in windows, each with its window title, and counts the rest, such as menu bar items, in a last `(N more not shown)` line; matches outside windows are listed only when none lies in a window. `read` returns the first non-empty of the element's value, title and label. `click --secondary` sends a secondary click (right-click) to the element or point; choose an item of the context menu it opens with `click --text`. An item the menu bar also has, such as Cut or Copy, matches twice; pick the context menu's one by the identifier the error lists for it in a window, with `click --id`. Run `e2e ui click --help` for selector syntax or `e2e ui --help` for all actions. Set a session timeout with `start --idle SECONDS` (default 1800). Use `e2e ui --env-file PATH ACTION` when the project config lives elsewhere.

The worker, an Apple Silicon Mac with a signed-in user, needs Xcode with working UI testing and Python 3. The first start builds the bundled XCTest project on the worker. A later start reuses it. For local development invoke `swift run --package-path /path/to/e2e e2e ui --help`. Install the optional agent skill by linking `skills/worker-ui` into your agent skills directory; it only tells the agent to run [`e2e usage`](#e2e-usage).

`start --app PATH -- ARG...` targets the app bundle at the given path on the worker, including when multiple builds share a bundle identifier. One active session per worker login is supported. Update every host that uses the worker login. Older clients send their own worker script and can issue commands without a session ID. Another test runner started outside e2e can still race the one `start` verifies is absent.

For a retryable start, choose one fresh, nonempty, case-sensitive `--request-id KEY` per intended session. If the SSH reply is lost, repeat `start` with that key on the same worker login. Match the launch flag (`--bundle-id` or `--app`), its literal value, the effective idle timeout, and the app arguments after `--` in order. You can reorder the launch flags or spell out the default `--idle 1800`.

A matching retry waits for startup readiness if needed and returns the original session ID even if the test runner has since ended or abort is in progress. Use `session` from the JSON reply on stdout. The ID printed to stderr before connecting is a candidate. If startup fails to reach readiness after the worker has published a session, stderr names its ID and gives scoped `status` and `abort` commands.

While the session is active, changing the launch operands with the same key exits 1 with a mismatch diagnostic. A different key or an unkeyed start gets the occupied-worker refusal. The worker remembers the key until `stop` or `abort` saves the session archive on the host and releases the session on the worker. A failed archive fetch preserves keyed recovery. After release, starting with the same key can create a new session.

Bare `e2e ui status` reports the active session ID or null. If an unkeyed start disconnects before returning, compare that ID with the one start printed to stderr before connecting. For your session, run `e2e ui --session "$SID" status` after an interruption and verify any uncertain input before retrying. Screenshots and the session archive go to the session folder in the history, `E2E_HISTORY_DIR/sessions/<session-id>/`. Replies name the paths (`screenshot` from `observe` or opted-in input, `evidence` from `stop` and `abort`).

`drag` sends a primary mouse drag. Both endpoints are in points from the top-left of the first window, not in screenshot backing pixels.

`hover` moves the pointer without pressing a button: to an element, to a `--point X Y`, or along a line with `--from X Y --to X Y`, counted like the endpoints of `drag`. The pointer never jumps: it glides in a straight line from where it is, passing several points on the way. `--steps N`, from 1 to 100 and 10 by default, divides the line from the first point to the second into that many moves of about 0.15 seconds each, so more steps move more slowly.

`scroll` moves the pointer to an element or a `--point X Y` and scrolls there by `--by DX DY`, in whole points from -10000 to 10000. A negative `DY` shows content further down and a negative `DX` content further to the right. For more than 10000 points, repeat the request: macOS carries out the whole amount of a request even when its session ends, so a larger amount could not be stopped.

Append `--screenshot` after the complete operands of `click` (including `click --secondary`), `hover`, `scroll`, `drag`, `type`, or `key` to capture the app's first window after delivering the input. In `type --screenshot`, `click --text --screenshot` and `hover --text --screenshot`, `--screenshot` is the literal operand. Append another `--screenshot` to such an invocation to request a PNG. If an older driver refuses the option, follow its `stop` or `abort` guidance and start a fresh session.

A successful input reply includes `ok`, `session`, and `request`. After a successful capture and transfer, `screenshot` is the absolute path to `E2E_HISTORY_DIR/sessions/<session-id>/window-<request>.png`. A capture or transfer failure after delivery adds `screenshotError` and still exits `0`. Use `observe` to see the current window after a screenshot failure. If capture is still in progress, retry `observe` once it finishes or use `abort` if it stays stuck. If SSH disconnects before the input reply, check scoped `status` and follow its delivery outcome before issuing more input.

For a repeatable TextEdit smoke run, execute `scripts/ui-smoke` from a configured project (optionally pass `--env-file PATH`). It opens a disposable document, retrieves a PNG from `type --screenshot`, checks both forms of `observe`, and verifies that the session archive contains the type receipt and its PNG.

Abort asks the session's test runner to stop, then ends its process group if needed. It collects the session archive, including logs, numbered requests (`request-N`) and the receipts (`receipt-N`) available when the test runner exits. After the caller chooses abort under the conditions above, a test runner outside the session's process group or one started by an earlier driver may remain alive. Identify and end that session's test runner on the worker, then retry abort to collect evidence.

### `e2e lock`

```
e2e lock status [options]
e2e lock hold [options] [--reason TEXT] [-- CMD...]
```

`status` prints `screen: free`, or `screen: held by <holder>`, for the worker's [screen lock](#e2e-exec), and exits `0`.

`hold` takes the screen lock from this host, so runs and `ui` sessions wait or fail as busy meanwhile, for work that drives the worker's screen outside e2e: recording it, using it by hand, or running a script over plain ssh. With `CMD`, it runs `CMD` on this host and holds the screen until `CMD` exits, then exits with `CMD`'s code; SIGINT and SIGTERM reach `CMD`. Without one, it holds the screen until Ctrl-C or SIGTERM and exits `0`. `--reason` names the hold for `status` and busy messages, for example `hold for demo video since … from host mymac`. A held screen exits `75`, or waits up to `E2E_LOCK_WAIT` seconds. When the worker drops the lock while held, because the connection broke for more than 30 seconds, `hold` prints `error: lost the screen lock; others may use the screen now` and exits `1`, or `CMD`'s code when that is not `0`.

```
e2e lock hold --reason "demo video" -- screencapture -v -V 90 take.mov
```

### `e2e changelog`

```
e2e changelog [--since <X.Y.Z>]
e2e changelog --done
```

Prints the releases of `e2e` after the project's `E2E_VERSION`, oldest first, each with its whole changelog section. Without an `E2E_VERSION`, or outside a project, it prints every release. In a project, a last line on stderr names `e2e changelog --done` as the step after updating the usages. When there is no later release, stdout stays empty and a line on stderr says so.

- `--since X.Y.Z` prints the releases after that one instead, whatever the project says.
- `--done` sets `E2E_VERSION` in `e2e/project.env` to the installed release and leaves the rest of the file as it is. Run it once the project's scripts and agent instructions match that release. Without an `e2e/project.env` it exits `1`.

In a project whose `E2E_VERSION` is older than the installed `e2e`, or missing, every command that loads the config (`config`, `doctor`, `exec`, `provision`, `lock`, `ui`) prints one line on stderr and then runs as usual. `ui --session ID` calls leave it out, so a script that starts a session does not get it again with every call:

```
[e2e] project usages are at 0.10.0, e2e is 0.13.0; run `e2e changelog`
```

If `E2E_VERSION` is newer than the installed `e2e`, the line says to update `e2e`. Stdout and exit codes stay the same. Only `e2e changelog --done` changes `E2E_VERSION`, so the line stays until someone has checked the project.

### `e2e usage`

```
e2e usage
```

Prints how to use the installed `e2e`, for agents and people: running tests, driving the UI, where results are kept, sharing the screen and upgrading. It includes the recommended recipe for building tests on the host and running them on the worker, which exits nonzero when a test fails, when the app crashes and when no test passed. Copy it from there into the project instead of from another project.

The first two lines name the installed release and, in a project, its `e2e/project.env`. It does not load the config or connect to the worker, so it works without a project and exits `0`.

### `e2e version`

```
e2e version
e2e --version
```

Prints the version of `e2e`, for example `0.8.0`, on stdout and exits `0`.

## Exit codes

| Code     | Meaning                                                                                          |
|----------|--------------------------------------------------------------------------------------------------|
| `0`      | success                                                                                          |
| `1`      | config error (missing key, invalid value) or internal error                                      |
| `2`      | usage / argument error, or `E2E_HOST_ROOT` does not exist                                        |
| `75`     | `exec`, `provision`, `ui start` and `lock hold`: the screen is held, when stderr has `worker busy:` |
| `128+N`  | interrupted by signal `N` (`130` SIGINT, `143` SIGTERM), when stderr has `error: interrupted by` |
| any else | from `exec` and `provision`: see below                                                           |

`doctor` reports a config error as its failed `config loaded` check. The other commands print a line on stderr that starts with `error: config:` and says what to change. Two errors have their own `error:` line without `config:`: an `E2E_HOST_ROOT` that does not exist, and a value `config set` refuses.

Ordinary `exec` and `provision` forward the project command's exit code. Retry on `75` only when stderr has an `error: worker busy:` line, because a project command can exit `75` itself. A held screen frees itself when its holder ends, or about 30 seconds after a run's or hold's host vanished. See [`e2e exec`](#e2e-exec) to see or end the holder. When an earlier phase fails, these commands exit with that phase command's own code, for example `255` when ssh cannot connect during preflight. Other failures taking the screen lock print `error: could not lock the screen (exit N)` and exit with the lock ssh's own code `N`. A failed pull decides the exit code only when the project command exited `0`. An interrupted run exits `128+N` whatever its phases returned. The `error: interrupted by` line identifies an interrupted run because a project command can also exit `130` or `143`.

`e2e exec --json` uses its process exit code for the run and reports the confirmed project status in `projectExitCode`.

| Code | JSON `error.code` and meaning |
|---|---|
| `0` | `error` is `null`. The project status was confirmed and the rest of the run succeeded, even if the project status is nonzero. |
| `1` | `configFailed`, `lockFailed`, `phaseFailed`, `transportLost`, `executeUnconfirmed`, or `historyFailed`. A missing host root in a parsed JSON run is `configFailed`. |
| `2` | Argument error. Stdout has no JSON result. |
| `75` | `workerBusy`. Another run, session or hold holds the screen. |
| `128+N` | `interrupted`. The host received signal `N`, so the exit is `130` for SIGINT or `143` for SIGTERM. |

`doctor` exits `1` when any check fails. For `config set`, exit code `2` indicates an unknown key and exit code `1` indicates an invalid value, a key or project file it refuses to write, or a file it cannot read or write. `e2e ui` exits `1` when the worker reports an error, `75` when `start` finds the screen held, and forwards ssh's code (for example `255`) when the worker is unreachable. It passes SIGINT and SIGTERM on to its client and that client's ssh, and exits `128+N` when the client ends from signal `N`.

## Configuration

**Load order (highest priority first):**

1. Flags (`-t`/`--connect-timeout`, `--no-clear-out`, `-v`)
2. Process environment
3. The env file: `e2e/local.env`, or the path given with `-e`/`--env-file` instead
4. The project file: `e2e/project.env`
5. The worker file: `~/.config/e2e/worker.env`
6. The key's default

Each file has one owner. None has to exist, except one named with `--env-file`, and one that exists but cannot be read as UTF-8 is a config error:

| File | Owner | Holds |
|---|---|---|
| `~/.config/e2e/worker.env` | the host | the ssh keys |
| `e2e/project.env` | the project, committed | `E2E_VERSION`, `E2E_WORKER_ROOT`, exceptions from the defaults |
| `e2e/local.env` | one clone, ignored by Git | overrides |

All use dotenv syntax: `KEY=value` lines, optional `export`, single or double quotes, `#` comments. `${VAR}` is not expanded, and the keys configure e2e only: they never reach the project command's environment.

The project directory is the nearest directory, from the current one upward, that has an `e2e/project.env`. The search ends at the root of the Git checkout, the first directory with a `.git` folder or file, so a worktree or repository inside another checkout never uses that checkout's project. The project directory's `e2e/local.env` is read, and relative paths in config values resolve against it, wherever `e2e` runs in the project and whichever file or variable sets them. A path given as an argument, such as `-e` or `--script`, is relative to the current directory. So is a path inside `E2E_RSYNC_OPTS`, which rsync reads itself; write it as an absolute path. Without a project file, the current directory takes the project directory's place.

The project file is committed, so an ssh key in it is a config error that names the worker file as its place. `E2E_VERSION` is the release that the project's scripts and agent instructions were last checked against. It is read from the project file only, and a value that is not a release, such as `0.13`, is a config error. When it differs from the installed release, [`e2e` says so](#e2e-changelog).

`.e2e.env` is what `e2e/local.env` replaces. It is still read where there is no `e2e/local.env`, and one line on stderr then names the new files, except from `ui --session ID` calls. A `.e2e.env` in a subdirectory of a project is not read; from there, `e2e` says so and names `e2e init` as the way to keep that subdirectory a project of its own. To move a project, run `e2e init`, move its keys to their files and delete `.e2e.env`. With a project file, new runs and sessions go to `e2e/history/`; an existing `e2e-history/` stays where it is.

Every project on the host reads the worker file, so the ssh keys (`E2E_SSH_HOST`, `E2E_SSH_USER`, `E2E_SSH_PORT`) need to be set only there. It is found through `HOME`. Write it with `config set`:

```bash
e2e config set --env-file ~/.config/e2e/worker.env E2E_SSH_HOST vm.local
e2e config set --env-file ~/.config/e2e/worker.env E2E_SSH_USER builder
```

Leave the ssh keys out of `e2e/local.env` and `.e2e.env` then, because a value there wins.

`E2E_WORKER_START` names a command on the host that starts the worker, for one that is off between runs:

```bash
e2e config set --env-file ~/.config/e2e/worker.env E2E_WORKER_START /Users/me/.config/e2e/start-worker
```

When ssh fails to connect (exit `255`), `exec`, `provision` and `ui start` run the command once and connect once more. Every other command fails as without it; `doctor`, `ui check` and bare `ui status` then say which commands start the worker. With a start command set, `ui start` makes one more connection each time, to see whether the worker is up.

The command exits `0` when the worker is ready, at once when it already was, since ssh also exits `255` for a refused key. When it cannot start the worker, it says why on stderr and exits with another code. The error then names that code, and `e2e` exits as for any worker it cannot reach: `255`, or `1` with `exec --json`. The command needs its own time limit, since `e2e` sets none, and must be safe to run twice, since two runs may call it at once. Its stdout goes to stderr. An interrupt while it runs ends it with everything in its process group; what it leaves running when it exits, such as a virtual machine, is its own.

The value is split into words like `E2E_RSYNC_OPTS` and runs without a shell. The first word must be an absolute path, so that no file of the current project can take its place; `~` and `$HOME` are not expanded. Because the command runs on the host, only the worker file can name it: in the project file, the env file or the environment it is a config error. An empty value in the environment turns the start off, as in `E2E_WORKER_START= e2e exec -- make`. The command starts the worker file's worker only, so that file must set `E2E_SSH_HOST`, and the command does not run when another source sets a different `E2E_SSH_HOST` or `E2E_SSH_PORT`.

**Required keys:**

| Key            | Description                  |
|----------------|------------------------------|
| `E2E_SSH_HOST` | hostname or IP of the worker |
| `E2E_SSH_USER` | SSH username                 |

`exec` and `provision` also need `E2E_WORKER_ROOT`: without it they exit `1` before they connect. `ui`, `lock` and `config` work without it, and `doctor` skips the worker checks for runs.

**Optional keys:**

| Key                      | Default                                                | Description                                                                         |
|--------------------------|--------------------------------------------------------|-------------------------------------------------------------------------------------|
| `E2E_HOST_ROOT`          | `.`                                                    | host root: directory to sync, relative to the project directory                     |
| `E2E_HOST_OUT`           | `./e2e-out`                                            | host out: staging copy of worker out, relative to the project directory             |
| `E2E_WORKER_ROOT`        | —                                                      | worker root, which `exec` and `provision` need                                      |
| `E2E_WORKER_OUT`         | `e2e-out` in the worker root                           | worker out                                                                          |
| `E2E_SSH_PORT`           | `22`                                                   | SSH port                                                                            |
| `E2E_WORKER_START`       | —                                                      | command on the host that starts the worker; read from the worker file only          |
| `E2E_RSYNC_OPTS`         | `-az --delete --mkpath`                                | rsync options; setting it replaces the default, including `--delete` and `--mkpath` |
| `E2E_RSYNC_EXCLUDES`     | —                                                      | comma-separated exclude patterns                                                    |
| `E2E_RSYNC_EXCLUDE_FILE` | `e2e/excludes.rsync` if present                        | path for `--exclude-from`                                                           |
| `E2E_CLEAR_WORKER_OUT`   | `1`                                                    | clear worker out before exec (`0`/`1`)                                              |
| `E2E_CONNECT_TIMEOUT`    | `5`                                                    | seconds ssh may take to connect                                                     |
| `E2E_LOCK_WAIT`          | `0`                                                    | seconds a run waits for a held lock before it fails as busy                         |
| `E2E_PRINT_COMMAND`      | `0`                                                    | print SSH commands being executed (`0`/`1`)                                         |
| `E2E_HISTORY_DIR`        | `e2e/history` in the project directory; without a project file, `e2e-history` in the host root | history: run folders and session folders, kept across runs                          |
| `E2E_TRACE_FILE`         | —                                                      | path to JSONL trace file                                                            |
| `E2E_VERSION`            | —                                                      | release the project's usages were last checked against; `e2e/project.env` only      |

`E2E_RSYNC_OPTS` is split into words the way a shell splits them, without expanding anything, so quote a value that contains spaces. Rsync options can write any file on the host, so the project file and the `e2e/local.env` or `.e2e.env` that `e2e` finds by itself must not set them, because a repository may bring those files. Set them in the worker file, the environment or an env file you name with `-e`. To skip files, use `E2E_RSYNC_EXCLUDES`, which any file may set.

Every ssh call gets `-o BatchMode=yes -o StrictHostKeyChecking=accept-new`. `~/.ssh/config` cannot change these two: a new worker's host key is accepted once, a changed one refused. Further options, such as a key, a jump host or a `HostKeyAlias`, go in `~/.ssh/config` under the worker's hostname.

Exclude patterns (`E2E_RSYNC_EXCLUDES` and `E2E_RSYNC_EXCLUDE_FILE`) apply to sync only. Excluded paths are not copied to the worker, and copies already on the worker are not deleted. Pull copies worker out to host out whole.

`E2E_SSH_PORT` takes `1` to `65535`, and `E2E_CONNECT_TIMEOUT` at least `1`: the seconds ssh may take to connect (`-o ConnectTimeout`). A value outside its range is a config error (exit `1`) that names the key, the value and the range; a `-t`/`--connect-timeout` below `1` is a usage error (exit `2`).

## JSONL tracing

Set `E2E_TRACE_FILE` to capture structured events:

```bash
E2E_TRACE_FILE=.e2e-trace.jsonl e2e exec -- make smoke
```

Each line is one JSON object. Fields without a value are left out, and key order is unspecified.

- `kind`: `phase_start | phase_end | command_start | command_exit | command_error | process_exit`
- `traceVersion`: `2`, on `phase_start` only, so a consumer can tell a 0.8 trace from an older one (which has no `traceVersion`)
- `phase`: phase name (`preflight`, `sync`, `clear`, `execute`, `pull`); absent on `process_exit`
- `argv`: command argv array, on command events
- `exitCode`: integer
- `durationMs`: integer duration in milliseconds, on `phase_end` and `process_exit`
- `timestamp`: ISO-8601 string in UTC with milliseconds, for example `2026-11-26T06:13:07.250Z`
- `note`: `failed`, `error`, `ignored_due_to_project_command_failure`, or the error text of a `command_error`; on `process_exit`, `worker_busy` when another holder has the screen and `lock_failed` when taking the screen lock failed

A run whose preflight cannot reach the worker:

```json
{"traceVersion":2,"kind":"phase_start","phase":"preflight","timestamp":"2026-11-26T06:12:27.842Z"}
{"kind":"command_start","phase":"preflight","argv":["ssh","-p","22","-o","ConnectTimeout=5","-o","BatchMode=yes","-o","StrictHostKeyChecking=accept-new","runner@vm.local","echo ok"],"timestamp":"2026-11-26T06:12:27.843Z"}
{"kind":"command_exit","phase":"preflight","argv":["ssh","-p","22","-o","ConnectTimeout=5","-o","BatchMode=yes","-o","StrictHostKeyChecking=accept-new","runner@vm.local","echo ok"],"exitCode":255,"timestamp":"2026-11-26T06:12:27.867Z"}
{"kind":"phase_end","phase":"preflight","exitCode":255,"durationMs":25,"timestamp":"2026-11-26T06:12:27.867Z","note":"failed"}
{"kind":"process_exit","exitCode":255,"durationMs":25,"timestamp":"2026-11-26T06:12:27.867Z"}
```
