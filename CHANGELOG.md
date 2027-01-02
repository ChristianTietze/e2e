# Changelog

All notable changes to this project will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

## [0.20.0] - 2027-01-02

### Added

- `E2E_WORKER_START` in the worker file names a command on the host that starts the worker. When ssh cannot reach the worker, `exec`, `provision` and `ui start` run it once and connect once more. Exit 0 means that the worker is ready; after any other exit `e2e` exits as before for a worker it cannot reach, and the error names the start command's exit code. `E2E_WORKER_START= e2e exec …` turns it off for one call. It is a config error in any other file and in the environment, and it does not run when `E2E_SSH_HOST` or `E2E_SSH_PORT` differs from the worker file's. `doctor`, `ui check` and bare `ui status` start nothing and say which commands do.

### Removed

- **Breaking:** `E2E_SSH_OPTS`, which let a repository's env file run commands on the host. Setting it is a config error. Every ssh call keeps `-o BatchMode=yes -o StrictHostKeyChecking=accept-new`; move other options to `~/.ssh/config`, under the worker's hostname. These two cannot be changed there.

### Changed

- **Breaking:** `E2E_RSYNC_OPTS` is a config error in `e2e/project.env`, `e2e/local.env` and `.e2e.env`, since rsync's options can write any file on the host. Move it to the worker file. The environment and an env file named with `-e` may still set it.
- `e2e ui start` refuses unknown options, and one without `--bundle-id` or `--app`, before it connects, with exit 2. The worker refused them before, with exit 1. Abbreviated options such as `--bundle` are refused too.
- `E2E_SSH_USER` and `E2E_SSH_HOST` take only letters, digits and `._-`, the user also `+@`, the hostname also `:%[]`. A value that starts with `-` could reach ssh as an option.

### Fixed

- `config set` stores a value that starts with a quote or contains ` #` so that it reads back the same. It lost what followed the closing quote.

## [0.19.0] - 2026-12-29

### Added

- When a failure in XCTest ended a `ui` session's test runner, such as a click at an element outside the screen, the error, the JSON refusal's `message` and `status` (as `failure`) name it.

### Changed

- `e2e ui --session ID` calls no longer print the notices that the project's usages are at another release or that `.e2e.env` has moved. `ui check`, `ui start` and bare `ui status` still do.

## [0.18.0] - 2026-12-29

### Added

- `doctor` names the worker's `bash` and its version. (#43)
- `doctor` marks with `[!]` what gets in the way of UI tests on the worker: no signed-in user, a locked screen, UI automation that asks for a password, or no automatic login. None of them changes the exit code. (#34, #37)
- The reply of `e2e ui check` has a `warnings` array when UI automation asks for a password or automatic login is missing. (#37)
- `e2e ui key` presses `up`, `down`, `left`, `right`, `home`, `end`, `pageup` and `pagedown`, also with modifiers, as in `cmd+opt+down`. A session started by an older e2e refuses these keys; stop it, then start a new one.
- `e2e ui hover` moves the pointer without a click: to an element (`--id`, `--text`), to a point (`--point X Y`), or along a line (`--from X Y --to X Y [--steps N]`). It takes `--screenshot`. A session started by an older e2e refuses it; stop it, then start a new one.
- `e2e ui scroll` scrolls at an element or a point by `--by DX DY`, up to 10000 points each way per request. It takes `--screenshot`. A session started by an older e2e refuses it; stop it, then start a new one.

### Changed

- When a selector of `e2e ui read` matches several elements, the error no longer suggests `--point`, which `read` does not take.
- `e2e ui check` and `start` refuse a worker whose screen is locked. (#34)

## [0.17.0] - 2026-12-27

### Added

- `e2e ui --session ID abort --quit` force-quits the app that the session launched. Scripts and agent instructions that abort sessions of test apps should add `--quit`. (#53)

### Changed

- `stop --quit` also quits the app when the session's test runner has already ended, for example at the idle timeout, instead of only adding `quitError`. In a session started by an older `e2e`, whose app process is not recorded, it still adds `quitError`. (#53)
- The refusal after a test runner ended, and the `purpose` of its `stop` action, name `--quit`. (#53)

## [0.16.0] - 2026-12-27

### Added

- `e2e ui --session ID stop --quit` force-quits the app that the session launched; its unsaved changes are lost. The reply has `quitError` when the app may still be running. Plain `stop` leaves the app running on the worker, as before. Scripts and agent instructions that stop sessions of test apps should add `--quit`. A running session started by an older `e2e` refuses it. (#52)

### Changed

- When a session's test runner has ended, the refusal and the `purpose` of its `stop` action say that the app may still be running. (#52)

## [0.15.0] - 2026-12-27

### Added

- `exec` and `provision` give the project command an empty scratch folder on the worker as `TMPDIR` and delete it when the command ends. Projects need no change, unless a command leaves files in `TMPDIR` for a later run: keep those in the worker root. Scripts that create folders next to the worker root should create them in `$TMPDIR`; `e2e usage` says how. `exec --keep-tmp` keeps the folder until the next run. (#51)
- A run says on stderr when the worker's disk is nearly full, and `doctor` shows the free space and then lists the largest folders next to the worker root and Derived Data. Neither changes an exit code. (#51)

### Changed

- The test recipe in `e2e usage` keeps Derived Data in `TMPDIR`, so repeated runs no longer fill the worker with a Derived Data folder each. Projects that copied the recipe should add `-derivedDataPath "$TMPDIR/DerivedData"` to its `test-without-building` line. (#51)
- A project command that a signal ends makes `exec` exit with 128 plus the signal, such as `137`, instead of ssh's `255`. (#51)
- The shell line of the execute phase, as `exec --dry-run` and `--verbose` print it, sets up and deletes the scratch folder. Scripts that match it need updating. (#51)

## [0.14.1] - 2026-12-26

### Changed

- The `e2e/excludes.rsync` that `e2e init` writes leaves out `.env`, which often holds secrets. A project with an exclude file should add `.env` and other files with secrets itself. Sync does not delete excluded files on the worker, so delete copies there by hand.

### Fixed

- `e2e ui click --point` in an app without a window, such as one with only a menu bar item, replies with an error receipt that names `--id` and `--text`. It ended the test runner and left the outcome unknown.

## [0.14.0] - 2026-12-26

Upgrading from 0.13: projects keep working with `.e2e.env`, with a line on stderr that names the new files. To move one, put the ssh keys into `~/.config/e2e/worker.env` once per host, run `e2e init` in the project, move `E2E_WORKER_ROOT` and what else differs from the defaults into `e2e/project.env`, and one clone's overrides into `e2e/local.env`. Update scripts, agent instructions and `.gitignore` that name `.e2e.env` or `e2e-history`, delete `.e2e.env`, run `e2e doctor`, then `e2e changelog --done`. `e2e usage` prints how to use this release.

### Added

- `~/.config/e2e/worker.env`, if it exists, is read below the env file, so the ssh keys can be set once per host. `e2e config` names it as the source of the values it supplies. Projects need no change; to use it, set the ssh keys there and remove them from the env files, where they still win. A retired key in it is refused like one in an env file. (#45)
- `e2e/project.env`, committed, holds the project's config between the worker file and the env file. The nearest directory upward in the same Git checkout that has one is the project directory: relative paths in the config resolve against it, so `e2e` works from any subdirectory. Paths inside `E2E_SSH_OPTS` and `E2E_RSYNC_OPTS` are left to ssh and rsync, so make them absolute. An ssh key in it is a config error. Projects need no change; without the file, paths resolve against the current directory as before. (#46)
- `E2E_VERSION` in `e2e/project.env` records the release that the project's scripts and agent instructions were last checked against. `e2e config` shows it, and a value that is not a release is a config error. (#46, #47)
- `e2e changelog` prints the releases after the project's `E2E_VERSION`, oldest first, or after the one given with `--since X.Y.Z`. `e2e changelog --done` sets `E2E_VERSION` to the installed release, once the project's scripts and agent instructions match it; a line on stderr says so after the releases. The changelog is installed with the executable, so neither needs the checkout. (#47)
- `e2e usage` prints how to use the installed release: running tests, driving the UI, where results are kept, sharing the screen and upgrading, with a recipe that builds tests on the host, runs them on the worker and passes on `xcodebuild`'s exit code. `e2e --help` lists it and gives the upgrade steps. The `worker-ui` skill now only says to run it, so its link keeps working and nothing is described that the installed binary does not do. A project with its own recipe for building and testing should replace it with this one. (#48)
- In a project with `e2e/project.env`, commands that load the config print one line on stderr when `E2E_VERSION` is missing or older than the installed `e2e`, for example ``[e2e] project usages are at 0.10.0, e2e is 0.13.0; run `e2e changelog` ``, and when it is newer. Stdout and exit codes do not change. Scripts that expect an empty stderr need updating, or the project's `E2E_VERSION` does. (#47)

### Changed

- `E2E_HOST_ROOT` defaults to `.` and `E2E_HOST_OUT` to `./e2e-out`, so an env file can leave both out. Projects that set them need no change. (#44)
- `E2E_WORKER_OUT` defaults to `e2e-out` in the worker root. Only `exec` and `provision` need `E2E_WORKER_ROOT`: `ui`, `lock` and `config` work without it, and `config` shows it as `(not set)`. Without it, `doctor` checks the connection and skips the worker tool and Xcode parity checks. Projects that set both need no change. (#44)
- The error for a missing `E2E_SSH_HOST` or `E2E_SSH_USER` names the worker file: `set E2E_SSH_HOST in <home>/.config/e2e/worker.env, the environment or --env-file`. Scripts that match `set E2E_SSH_HOST in env or --env-file` need updating. When an empty value hides one set in a lower source, the error for it or for `E2E_WORKER_ROOT` names the source of the empty value instead. (#45)
- `config set` creates the missing folder of the file it writes. (#45) It does not create an `e2e/project.env` below the project directory, where `e2e init` starts a project of its own. (#46)
- `e2e/local.env` replaces `.e2e.env`, and `config set` writes to it. `.e2e.env` is still read where there is no `e2e/local.env`, with a line on stderr that names the new files. A folder with its own `.e2e.env` below a project with `e2e/project.env` now belongs to that project, and a line on stderr says so; run `e2e init` in the folder to keep it a project of its own. To move a project, run `e2e init`, put `E2E_WORKER_ROOT` and other project config into `e2e/project.env`, one clone's overrides into `e2e/local.env` and the ssh keys into `~/.config/e2e/worker.env`, then delete `.e2e.env`. (#46)
- In a project with `e2e/project.env`, the history defaults to `e2e/history/`. An existing `e2e-history/` stays where it is and is still not synced; delete it, or move its contents, when you like. (#46)
- Sync never copies `e2e/local.env`, `e2e/history/`, the history or host out, whatever the exclude file includes: their patterns now come first in the rsync command, and again after `E2E_RSYNC_OPTS`. An include in `E2E_RSYNC_OPTS` copies them only after a `!` there. Scripts that match the `[sync]` line of `exec --dry-run` need updating. (#46)
- A lone `!` in the exclude file or in `E2E_RSYNC_EXCLUDES` is a config error, because it would clear those patterns. Delete it. If it was there to clear patterns from `E2E_RSYNC_OPTS`, remove them from that key. (#46)
- `e2e init` writes `e2e/project.env` and an `e2e/.gitignore` for `local.env` and `history/`, instead of a `.e2e.env` with ssh values that look real, and names the next command to run. Its `e2e/excludes.rsync` also leaves out `e2e/local.env` and `e2e/history/` of projects nested in the host root. A project with nested projects and an exclude file of its own should add both patterns, without a leading `/`. (#46, #4)

### Fixed

- An env file, worker file or project file that exists but cannot be read as UTF-8 is a config error that names it, and so is a file named with `--env-file` that does not exist. Both were ignored, so a run could go to another worker root than the file sets. A script that passes `--env-file` for a file that may be missing has to leave the option out then. `--env-file` also reads a pipe, such as `<(...)`. (#45)
- `config set` accepts ssh and rsync options as a value although they start with a dash, for example `e2e config set E2E_SSH_OPTS "-o BatchMode=yes"`. It took such a value for an unknown option. (#45)
- `config set` exits `1` and names the file when it exists but cannot be read as UTF-8, instead of replacing its content. (#45)
- `config set` updates the file that a symlinked env file or worker file leads to, instead of replacing the link with a file of its own. (#45)
- Sync no longer deletes worker out when it lies inside the worker root, so `--no-clear-out` and `provision` keep what it held, also when worker out is a symlink on the worker or the host root has a symlink at that path, but not when a parent folder of worker out inside the worker root is a symlink. What the host root has at that path is no longer copied to the worker. Scripts that match the `[sync]` line of `exec --dry-run` need updating. (#44)
- `provision` finds that its script lies in the host root also when the script's path and the host root are spelled differently, one of them through a symlink, or when the current directory is below `/private`. It refused such a script with `provision script must be inside E2E_HOST_ROOT`. (#44)
- Sync leaves out the history and host out also when either is a symlink, with the folder it leads to in the host root, or when their path in the host root contains `*`, `?` or `[`, or is spelled in the config with other upper and lower case or another Unicode form than on disk. (#46)
- A run folder holds the run's own files also when host out is a symlink. It was a symlink to the same folder, so each pull overwrote the results of all earlier runs. A history and host out of which one lies inside the other through a symlink are now a config error, like ones that do so as written; move one of them. (#44)

## [0.13.0] - 2026-12-26

### Added

- A run prints `[e2e] lock taken` when it gets the screen lock without waiting. When the lock's ssh connection does not close within 5 seconds at the end of a run or hold, `e2e` says that it terminates the connection. (#23)
- The trace's `process_exit` has the note `worker_busy` when another holder has the screen, and `lock_failed` when taking the screen lock failed. (#23)

### Changed

- Outside `doctor`, a config error is a line that starts with `error: config:`, for example `error: config: set E2E_SSH_HOST in env or --env-file`, instead of doctor's `[ ] config loaded` checklist. In `exec --json`, a `configFailed` error's `message` holds the same text without the prefix. Scripts that match `[ ] config loaded` from other commands need updating. (#25)
- `e2e config` prints the resolved config also when a retired key is set, as far as the current keys resolve, names the key on stderr and still exits `1`. (#25)

### Fixed

- Lines printed by `exec --dry-run` and `--verbose` quote a word that starts with `=`, so pasting them into zsh runs the command e2e runs instead of expanding `=ls` to `/bin/ls`. (#14)

## [0.12.0] - 2026-12-13

Upgrading from 0.11: install this version on every host that drives a shared worker (`./scripts/install-local`). An older `e2e` takes no screen lock, so its runs and sessions do not take turns with newer ones.

### Added

- `e2e lock hold [--reason TEXT] [-- CMD...]` holds the worker's screen from the host until `CMD` exits, or until Ctrl-C without one, so screen recordings and work by hand or over plain ssh keep runs and `ui` sessions off the screen. It waits up to `E2E_LOCK_WAIT` seconds for a held screen, exits `75` when the screen stays held, and exits `1` with `error: lost the screen lock` when the worker dropped the lock during the hold.
- `e2e lock status` prints `screen: free` or `screen: held by <holder>`, for example `ui session <id> since … from host …`.

### Changed

- Every run, `ui` session and hold takes one screen lock per worker login, `/tmp/e2e-lock-<uid>/screen.lock`, whatever its worker root. Runs on different worker roots now take turns without configuration, also runs that only build. A busy worker reports `error: worker busy: screen held by <holder>; retry when it ends`, where the holder says what holds it (`run on <worker root> since …`, `ui session <id> since …`, `hold for <reason> since …`). Scripts that matched `another run holds` need updating; the `error: worker busy:` prefix and exit code `75` are unchanged. In `exec --json`, a `workerBusy` error's `held` is `"screen"`.
- `e2e ui start` fails with exit code `75` and `worker busy: screen held by <holder>` while a run or hold has the screen, and its session holds the screen until the test runner ends.
- A failure to take the lock reads `could not lock the screen (exit N)` instead of `could not lock the worker root (exit N)`.

### Removed

- `E2E_LOCK_NAME` and the per-worker-root lock: the screen lock covers both. An env file that still sets `E2E_LOCK_NAME` has it ignored.

## [0.11.0] - 2026-12-10

### Added

- `e2e exec --json` writes one result to stdout and streams logs to stderr. The result reports the confirmed project exit code separately from worker contention, interruption, transport loss, and artifact collection. (#32)
- `e2e ui --json-refusals` returns structured recovery actions when the test runner has ended or a receipt is missing. The reply identifies the request in doubt and marks abort as destructive. (#33)
- `e2e ui start --request-id KEY` can recover the same session after a dropped SSH reply. Repeat the key and launch options on the same worker login. The key is kept until the session archive is collected and the worker releases the session. (#41)
- `e2e ui drag --from X Y --to X Y` drags between points relative to the app's first window.
- Append `--screenshot` to `e2e ui click`, `type`, `key`, or `drag` to save a PNG after input. A capture or transfer failure adds `screenshotError` to the successful input reply. If an older driver refuses the flag, collect the session archive and start a fresh session. (#39)

### Changed

- CLI help explains JSON result exit codes, structured refusals, keyed start recovery, and how to find help for individual UI actions.

## [0.10.0] - 2026-11-30

Upgrading from 0.9: install 0.10 on every host (`./scripts/install-local`) and check it with `e2e --version`. A run from a 0.9 host neither takes nor waits for a lock name's lock, so it takes turns only with runs on its own worker root. Workers need `/bin/bash` for the lock holder.

### Added

- `E2E_LOCK_NAME` lets runs on different worker roots take turns on one worker: a run with a lock name takes `/tmp/e2e-lock-<uid>/name-<name>.lock` before its worker root's lock, and a second run with the same name fails with `error: worker busy: another run holds lock <name> (...)` and exit code `75`. The name is one or more ASCII letters, digits, `.`, `_` or `-`. A run without one locks only its worker root, as before.
- `E2E_LOCK_WAIT` makes a run wait up to that many seconds for each held lock instead of failing at once. While it waits, it prints `[e2e] worker busy: another run holds <worker root or lock name> (since …); waiting up to <seconds> seconds`, then `[e2e] lock taken after waiting <n>s`. A wait that runs out fails as busy, with exit code `75`; Ctrl-C or SIGTERM ends it. The default `0` fails at once, as before.

### Fixed

- A worker lock whose host disappears (sleep, Wi-Fi drop, power loss) is freed within about 30 seconds instead of about 2 hours 10 minutes: while a run holds the lock, the host sends a heartbeat every 10 seconds, and the worker drops the lock after 30 seconds without one. A host that stalls longer than that, for example a laptop asleep during a long execute, loses its lock without being told. The lock holder on the worker runs under `/bin/bash`, since `/bin/sh` can lack `read -t`; a worker without `/bin/bash` fails with `could not lock the worker root`. README says how to see and end a holder on the worker, and suggests one worker root per concurrent job. Closes #18.
- `e2e ui click --help` says, as README does, that a context menu item the menu bar also has matches twice and is clicked with `--id`.

## [0.9.0] - 2026-11-28

Upgrading from 0.8: install 0.9 on every host (`./scripts/install-local`) and check it with `e2e --version`. Sessions started by 0.8 keep working but refuse `click --secondary`; start a new session for it. Scripts that match the old `ui` refusal text or the exact execute line of `--dry-run`, `-v` or the trace need updating, as described below.

### Added

- `e2e --version` and `e2e version` print the installed version, such as `0.8.0`, on stdout and exit `0`, so every host can confirm it runs the release an upgrade requires. Extra arguments are a usage error (exit `2`). README's install check uses it instead of `observe --help`, which also passed on 0.7. Closes #24.
- `e2e ui click --secondary` sends a secondary click (right-click) to the element or point chosen with `--id`, `--text` or `--point`; choose an item of the context menu it opens with `click --text`. An item the menu bar also has, such as Cut or Copy, matches twice; pick the context menu's one by the identifier the error lists for it in a window, with `click --id`. The flag goes right after `click`; `read --secondary` is a usage error (exit `2`). A session started by 0.8.0 refuses it with `Session <ID> was started by e2e 0.8, whose driver has no secondary click; stop it, then start a new session.` Closes #31.

### Changed

- `e2e ui` splits the refusal `Test runner ended or the last request has no receipt; inspect status for this session before retry` into two, each naming the next command: `Test runner ended; run e2e ui --session <ID> stop to collect evidence`, and `Request <N> has no receipt and its input may have reached the app; run e2e ui --session <ID> status before retry, and if the outcome stays unknown, verify the app's state, then run e2e ui --session <ID> abort`. README describes the two shapes of a failed action: an error receipt on stdout, safe to retry, and a refusal on stderr with empty stdout. How to migrate: scripts that match the old text match `Test runner ended` or `has no receipt` instead. Closes #28.

### Fixed

- An interrupted `exec` or `provision` (Ctrl-C or SIGTERM) ends its project command on the worker before it frees the worker lock: SIGTERM to the command's process group, SIGKILL after 10 seconds. It then skips pull and the run folder, prints `error: interrupted by SIGINT` (or `SIGTERM`) and exits 128 plus the signal (`130`, `143`). Earlier versions freed the lock while the project command kept running, so the next run could sync and clear worker out under it. `e2e ui` passes SIGINT and SIGTERM on to its client and the client's ssh. A run killed with SIGKILL, or whose host dies, still leaves its project command running. The execute command in `--dry-run`, `-v` and the trace now records the run ID and process group in the worker's lock directory before the project command; scripts that match that line exactly need updating. Closes #19.
- Sync leaves out host out when it lies inside the host root, as it already left out the history: with `E2E_HOST_OUT=./e2e-out`, the sync command gains `--exclude /e2e-out/`. Earlier versions uploaded the previous pull back to the worker on every sync unless an exclude pattern named host out, as the `init` template does. How to migrate: nothing to change; a copy of host out that an earlier sync left in the worker root stays there, since sync no longer touches it, and can be deleted. Closes #26.
- README says exit `75` means a busy worker only when stderr has a line starting with `error: worker busy:`, since `exec` also forwards a project command's own `75`. Retry only when that line is present. Closes #29.
- README and `e2e ui click --help`/`read --help` describe which matches a selector with several matches lists: at most five, by identifier, title and label; only those in windows when any lies in a window; the rest counted as `(N more not shown)`. They said it lists each match.

## [0.8.0] - 2026-11-28

Upgrading from 0.7: 0.8 renames keys, flags, reply fields and messages without aliases. Upgrade in this order:

1. With 0.7 still installed, stop or abort every active `ui` session.
2. Copy anything you want to keep out of `E2E_HOST_OUT/ui`; 0.8 writes screenshots and session archives to the history instead, and the next pull deletes that folder.
3. Install 0.8 on every host that uses the worker (`./scripts/install-local`). Do this before step 4: 0.7 does not know the new keys.
4. Rename keys in every env file (`.e2e.env` and files passed with `--env-file`, for example `~/.config/e2e/*.env`), in shell profiles and in CI: `E2E_GUEST_ROOT` to `E2E_WORKER_ROOT`, `E2E_GUEST_OUT` to `E2E_WORKER_OUT`, `E2E_CLEAR_GUEST_OUT` to `E2E_CLEAR_WORKER_OUT`, `E2E_TIMEOUT_SSH` to `E2E_CONNECT_TIMEOUT`. Set `E2E_HISTORY_DIR` if `e2e-history` in the host root does not suit you. Run `e2e doctor`; it names any retired key left over.
5. Add `e2e-history/`, or your `E2E_HISTORY_DIR` if it lies inside the host root, to `.gitignore`. The first run after upgrading writes a run folder there that holds a full copy of host out.
6. Relink the agent skill as `worker-ui` wherever `guest-ui` is linked (for example `~/.agents/skills/guest-ui`).
7. Update scripts and agent instructions: flags (`--connect-timeout`, `--text`), reply fields (`request`, `answered`), stderr patterns (`Starting worker session`), trace phases (`sync`, `clear`, `execute`, `pull`), `e2e config` source labels (`(not set)`), archive entries (`receipt-N`), and the history location for screenshots and archives.
8. The first `ui start` rebuilds the XCTest driver on the worker; old builds under `/tmp/e2e-ui-<uid>/` can be deleted.

### Added

- A worker root takes one run at a time. `exec` and `provision` take a lock on the worker after preflight and hold it through one extra ssh connection until the run ends; a second run fails before sync with `error: worker busy: another run holds <worker root> (since <start> from host <host>); retry when it ends` and exit code `75`. Earlier versions let two runs overwrite each other's sync, clear and pull. A host process that dies releases the lock; a project command it started keeps running on the worker. Worker roots that differ only in repeated or trailing slashes share one lock. Dry runs list the lock command as `[lock]`. How to migrate: run jobs against one worker root one after another, or give each its own worker root.
- `E2E_HISTORY_DIR` (default `e2e-history` in the host root) keeps one run folder per run and one session folder per `ui` session, which no pull overwrites. After the pull, every `exec` and `provision` run copies host out into `runs/<UTC start>-<id>/`, also when the project command failed, and prints `[e2e] run folder: <path>`. A run folder that cannot be saved is reported once, as `run folder <path> not saved (E2E_HISTORY_DIR=<dir>): <reason>. Host out still holds the pulled files at <host out>.`, and fails a run that otherwise succeeded (exit `1`). When the history lies inside the host root, sync leaves it out. A history that is host out, lies inside it or holds it is a config error (exit `1`) that names both keys and their paths, since every pull would overwrite it. `e2e init` mentions adding it to `.gitignore`.
- A config key renamed in 0.8 stops every command that loads config with a config error (exit `1`) that names its replacement and where it is set, for example `hint: E2E_GUEST_ROOT was renamed to E2E_WORKER_ROOT in 0.8; rename it in ~/.config/e2e/worker.env`. Each retired key is listed, from the env file and from the environment, also when the new key is set too. One in the environment counts even when empty, and its hint ends `unset it, and rename it where it is exported (shell profile, CI)`. `e2e config KEY` and `e2e config set KEY VALUE` refuse a retired key as a usage error (exit `2`): `error: E2E_GUEST_OUT was renamed to E2E_WORKER_OUT in 0.8` and `error: E2E_GUEST_ROOT was renamed to E2E_WORKER_ROOT in 0.8 (target: .e2e.env)`. Setting the new key with `e2e config set` renames the retired key's line in place, keeping its position and `export`, and prints `renamed E2E_GUEST_ROOT to E2E_WORKER_ROOT in .e2e.env`; the interactive walkthrough offers the retired key's value as the current one. Earlier versions ignored unknown `E2E_*` keys, so a renamed optional key would have fallen back to its default without a word. How to migrate: rename the keys `e2e doctor` lists.

### Changed

- **Breaking:** `e2e config` labels each value with the source that won, as the loader resolves it: `(from environment)`, `(from <env file path>)`, `(default)`, or the new `(not set)` for a key with no value (`E2E_RSYNC_EXCLUDES` unset, no `e2e/excludes.rsync`). Earlier versions printed `(from .e2e.env)` for a key set to an empty value there, though its default applied, and `(default)` for a key that has none. How to migrate: parsers that strip `(from …)` and `(default)` must also strip `(not set)`, or they pass it on as a value; an unset `E2E_TRACE_FILE` would be read as the path `(not set)`.
- **Breaking:** `e2e ui` writes screenshots and session archives to the session folder `E2E_HISTORY_DIR/sessions/<session-id>/` instead of `E2E_HOST_OUT/ui/<session-id>/`, where the next pull deleted them. Replies name the new paths. How to migrate: copy anything you want to keep out of `E2E_HOST_OUT/ui` before upgrading; scripts that glob `E2E_HOST_OUT/ui/*/session.tar.gz` read the path from the `stop` or `abort` reply instead. If you pointed `E2E_HOST_OUT` at a cache directory to keep archives out of the project, set `E2E_HISTORY_DIR` to a kept location outside host out instead, and add it to `.gitignore` if it lies inside the project.
- **Breaking:** exclude patterns (`E2E_RSYNC_EXCLUDES`, `E2E_RSYNC_EXCLUDE_FILE`) apply to sync only. Pull used them too, so a file in worker out matching a pattern such as `*.log` never reached host out, and excluded files already in host out survived every pull. How to migrate: if you relied on excludes to keep large files out of host out, stop writing them to worker out in your project command. With the default `E2E_RSYNC_OPTS` (`-az --delete --mkpath`) the first pull after upgrading removes stale excluded files from host out.
- **Breaking:** `e2e ui click` and `read` select by `--text TEXT` instead of `--label LABEL`. `--text` matches an element whose title or accessibility label equals the text, ignoring surrounding whitespace; most AppKit controls carry their visible text as a title, which `--label` never matched. `read` returns the first non-empty of value, title and label. A selector with no match explains what `--text` compares; one with several matches sends no input, lists each match's identifier, title and label, and names `--id` and `--point` as the ways to pick one. `e2e ui click --help` and `read --help` explain what each selector compares, and that `--point X Y` counts points from the top-left corner of the app's first window. `--label` is a usage error (exit `2`) that names `--text`. How to migrate: replace `--label` with `--text` in scripts and agent instructions. Every element `--label X` found, `--text X` also finds; when it also finds an element titled X you get a "Found 2 matches" error, never a wrong click, and `--id` disambiguates. Closes #5.
- **Breaking:** `e2e ui` replies name the request number `request` everywhere: action replies said `step`, and `status` and `abort` said `last`. `outcome` is `answered` when the last request has a receipt (it said `observed`, even after a click), stays `unknown` when it has none, and is left out before the first request. Receipts are stored as `receipt-N` in the session directory and archive, not `result-N`; `request-N` and `window-N.png` are unchanged. How to migrate: read `reply["request"]` instead of `reply["step"]` and `reply["last"]`, compare `outcome` with `"answered"` instead of `"observed"` and treat a missing `outcome` as no request yet, and read `receipt-N` in archives 0.8 writes; archives 0.7 wrote keep `result-N`. Closes #7.
- **Breaking:** the worker-side `ui` files and the agent skill are named for the worker: `guest.py` is `worker.py`, `GuestDriverProof` is `WorkerDriverProof`, `GuestDriver.swift` is `WorkerDriver.swift`, and `skills/guest-ui` is `skills/worker-ui`. The XCTest target keeps its name `ProofTests`, so 0.8 can abort a session 0.7 started. Each session records its driver version; a session started by 0.7 takes only `status` and `abort`, which read its `result-N` receipts, and every other action fails with `Session <id> was started by e2e 0.7; abort it, then start a new session.` How to migrate: with 0.7 still installed, stop or abort every active `ui` session, then rerun `./scripts/install-local` on each host. Where you linked `guest-ui` (for example `~/.agents/skills/guest-ui`), remove the link and link `skills/worker-ui`; the old link dangles after the update. The first `ui start` rebuilds the driver on the worker; old builds under `/tmp/e2e-ui-<uid>/` can be deleted.
- **Breaking:** messages, help and doctor checks say worker where they said guest, VM or runner, and test runner for the XCTest process. Strings scripts may match:

  | 0.7 | 0.8 |
  |---|---|
  | `Starting guest session <id>` | `Starting worker session <id>` |
  | `Guest unreachable. Check VirtualBuddy and the configured SSH address.` | `Worker unreachable. Verify the worker is running and reachable at E2E_SSH_HOST.` |
  | `ssh connectivity to guest` | `ssh reaches the worker` |
  | `guest tool reachable: X` | `worker tool reachable: X` |
  | `host/guest xcodebuild -version parity` | `host/worker xcodebuild -version parity` |
  | `Guest runner active: X` | `Test runner active on the worker: X` |
  | `Runner ended or action unresolved; ...` | `Test runner ended or the last request has no receipt; ...` |
  | `missing guest command after '--'` | `missing project command after '--'` |
  | `missing '--' separator before guest command` | `missing '--' separator before the project command` |
  | `invalid SSH timeout '<value>'` (`ui`) | `invalid --connect-timeout '<value>'` |
  | `SSH user must be signed in at the guest console` | `SSH user must be signed in at the worker console` |
  | `Building guest XCTest driver` | `Building the XCTest driver on the worker` |
  | `Runner is shutting down; retry stop` | `Test runner is shutting down; retry stop` |
  | `Runner is still shutting down; retry stop` | `Test runner is still shutting down; retry stop` |
  | `Legacy runner has no abort supervisor. End its process group in the guest, then retry abort. ...` | `Test runner from an older e2e has no abort supervisor. End its process group on the worker, then retry abort. ...` |
  | `Session runner is still active. Inspect the guest process and retry abort. ...` | `The session's test runner is still active. Inspect it on the worker and retry abort. ...` |
  | `E2E_OUTPUT <dir>` (session log, also in the session archive) | `E2E_TEST_OUTPUT <dir>` |

  Exit codes are unchanged. How to migrate: session recovery that parses stderr for `Starting guest session ([0-9a-f]{32})` must match `Starting worker session ([0-9a-f]{32})`, or a failed `start` skips its cleanup and leaves the session running on the worker; scripts that grep `e2e doctor` output use the new check names.
- **Breaking:** each phase has one name, in the trace, in status lines, in error messages and in dry runs: `preflight`, `sync`, `clear`, `execute`, `pull`. `phase_start` events carry `"traceVersion":2`, absent in earlier traces. How to migrate: in tools that read `E2E_TRACE_FILE` or match stderr, replace

  | 0.7 | 0.8 |
  |---|---|
  | `"phase":"sync_host_to_guest"` | `"phase":"sync"` |
  | `"phase":"clear_guest_out"` | `"phase":"clear"` |
  | `"phase":"guest_exec"` | `"phase":"execute"` |
  | `"phase":"pull_guest_to_host"` | `"phase":"pull"` |
  | `"note":"ignored_due_to_guest_failure"` | `"note":"ignored_due_to_project_command_failure"` |
  | `[e2e] sync host->guest`, `[sync host->guest]` | `[e2e] sync`, `[sync]` |
  | `[e2e] clear guest out`, `[clear guest out]` | `[e2e] clear`, `[clear]` |
  | `[e2e] guest exec`, `[guest exec]` | `[e2e] execute`, `[execute]` |
  | `[e2e] pull artifacts`, `[pull artifacts]` | `[e2e] pull`, `[pull]` |

  Event kinds, ordering, `argv`, `exitCode`, `durationMs` and `timestamp` are unchanged.
- **Breaking:** the ssh connect timeout is named for what it bounds: `E2E_TIMEOUT_SSH` is `E2E_CONNECT_TIMEOUT` and `--timeout-ssh` is `--connect-timeout` (`-t` is unchanged), for `exec`, `provision`, `doctor` and `ui`. It sets only how long ssh may take to connect; a project command still runs as long as it takes. `--timeout-ssh` is a usage error (exit `2`) that names `--connect-timeout`. How to migrate: rename `E2E_TIMEOUT_SSH` in env files and the environment, and replace `--timeout-ssh` with `--connect-timeout` in scripts and agent instructions.
- **Breaking:** the config keys that named the guest name the worker: `E2E_GUEST_ROOT` is `E2E_WORKER_ROOT`, `E2E_GUEST_OUT` is `E2E_WORKER_OUT`, `E2E_CLEAR_GUEST_OUT` is `E2E_CLEAR_WORKER_OUT`. Values are unchanged and the old names are not read. How to migrate: install 0.8 first, then rename the keys in every env file (`.e2e.env` and files passed with `--env-file`), shell profile and CI config, for example `sed -i '' -e 's/E2E_GUEST_ROOT/E2E_WORKER_ROOT/' -e 's/E2E_CLEAR_GUEST_OUT/E2E_CLEAR_WORKER_OUT/' -e 's/E2E_GUEST_OUT/E2E_WORKER_OUT/' -e 's/E2E_TIMEOUT_SSH/E2E_CONNECT_TIMEOUT/' .e2e.env`.
- Help and README call `.e2e.env` the env file and say that it uses dotenv syntax, that `${VAR}` is not expanded and that its keys never reach the project command; list the load order down to each key's default; say that `E2E_SSH_OPTS` and `E2E_RSYNC_OPTS` replace their defaults; and tell stop from abort. `scripts/check-wording` flags the words GLOSSARY.md says to avoid.

### Fixed

- A failed pull after a successful project command reports once: earlier versions also printed `[e2e] pull errored after` and wrote a second `phase_end` and a `command_error` for the pull to the trace.
- `e2e ui abort` no longer fails with `[Errno 1] Operation not permitted` when it runs just as the session's test runner exits. macOS reports a process group whose members have all exited but not yet been reaped as not permitted rather than gone.

## [0.7.1] - 2026-11-27

### Changed

- `E2E_SSH_PORT` outside `1` to `65535` and `E2E_TIMEOUT_SSH` below `1` stop every command with a config error (exit `1`) that names the key, the value and the range, for example `hint: set E2E_SSH_PORT to an integer from 1 to 65535 (current: '70000')`. `e2e config set` refuses to write them. Earlier versions passed such values to ssh.
- `e2e config` prints `E2E_RSYNC_EXCLUDES` as the patterns rsync receives, joined by commas: `.git, .build,` prints as `.git,.build`.
- rsync gets `--exclude-from` as an absolute path, resolved in the current directory, and `e2e config` and dry runs show it that way. This applies to a relative `E2E_RSYNC_EXCLUDE_FILE` and to the `e2e/excludes.rsync` found by default, which earlier versions passed as written. rsync reads the same file as before.
- `e2e config` prints a relative `E2E_TRACE_FILE` as the absolute path it resolves to in the current directory, for example `/work/project/.e2e-trace.jsonl` for `.e2e-trace.jsonl`. The trace goes to the same file as before.

### Fixed

- A quoted `E2E_SSH_OPTS` value now reaches ssh as one argument in the sync and pull phases too. rsync split `-o 'ProxyCommand=ssh -W %h:%p jump'` into four ssh arguments, and refused to start ssh for a value containing an apostrophe.
- `e2e ui stop` and `abort` exit with ssh's code and explain how to retry when fetching the session archive or releasing the guest session fails, instead of exiting 1 with a Python traceback.

## [0.7.0] - 2026-11-26

### Changed

- **Breaking:** `E2E_TRACE_FILE` events write `timestamp` as an ISO-8601 string in UTC with milliseconds (`"2026-11-26T06:13:07.250Z"`). Earlier versions wrote a number of seconds since 2001-01-01, which tools reading Unix time misdate by 31 years. Trace consumers that parse `timestamp` as a number must parse the string instead; event order, the other fields and `durationMs` are unchanged.
- README documents `exec`'s short flags, dry run, real status lines, per-argument quoting (wrap shell syntax in `sh -c`), exit codes as implemented, `doctor`'s skipped checks, and `e2e ui` alongside the other commands.
- CONTRIBUTING describes the current architecture, every test entry point, the trace contract and the design rules the commands share.

### Removed

- Removed `SPEC.md`, the pre-implementation plan. Its rules that still hold now live in CONTRIBUTING; its open ideas are GitHub issues #9–#13.

## [0.6.0] - 2026-11-25

### Added

- Added `e2e ui` to drive a guest macOS app through a resumable XCTest session: `check`, `start` (`--bundle-id` or `--app`, `--idle`), `status`, `observe` (`--tree-only` skips the screenshot), `click` and `read` (`--id`, `--label`, `--point`), `type`, `key`, `relaunch`, `stop` and `abort`.
- Added session archives with numbered requests, results, logs and screenshots under `E2E_HOST_OUT/ui`, published atomically on `stop` and `abort`.
- Added `e2e ui --session ID status` to inspect the last receipt after a disconnect, and `abort` to stop a stalled session and collect its evidence.
- Added `scripts/install-local` to install the CLI and its guest driver together, and the `install-e2e` and `guest-ui` agent skills.
- Added `e2e init --help`; every subcommand and `ui` action now answers `--help`/`-h` with exit 0.
- Added a dry-run banner stating that nothing was executed.

### Changed

- Dry-run and verbose output quote each argument, so a printed command can be pasted back into a shell (for example the rsync `-e 'ssh ...'` argument).
- A failed phase now reports `error: preflight failed (exit 255)` instead of a raw `PhaseFailure` value. The exit code is unchanged.
- `e2e doctor` reports guest tool and Xcode parity checks as skipped when SSH is unreachable, instead of hinting at missing guest tools.
- Selector errors list up to five matches, one line each with their window title, instead of dumping each match's full tree and query chain.
- A `--label` selector with no match explains that it compares the accessibility label, not the `title:` shown by `observe`.
- VM commands report the configuration key that failed to load.

### Fixed

- Host paths are normalized lexically, so `E2E_HOST_ROOT` and `E2E_HOST_OUT` no longer differ in a `/private` prefix depending on whether the directory exists.
- `--point` rejects non-finite coordinates before dispatch.
- `start` launches the app at the requested bundle path.

## [0.5.0] - 2026-02-27

### Added

- Added `--dry-run` / `-n` for `e2e exec` to print each phase command without executing it.
- Added per-subcommand `--help`.
- Added short flag aliases.
- Added phase-start status messages.
- `e2e config` shows where each value came from.

### Fixed

- Fixed `--verbose` having no effect.

## [0.4.1] - 2026-02-25

### Fixed

- Fixed interactive `config set` prompts showing raw quotes for quoted dotenv values.
- Improved `config set` error messages to include the target env file path.
- Documented missing `E2E_PRINT_COMMAND` in README configuration table.

### Changed

- Split `ConfigSubcommand` into `setInteractive` and `setKeyValue` variants for clearer state encoding.
- Clarified interactive walkthrough behavior and `config set` exit codes in README.

## [0.4.0] - 2026-02-25

### Added

- Added `e2e config set [KEY VALUE] [--env-file <path>]` to update dotenv configuration values.
- Added `e2e config [--env-file <path>] [<key>]` to print resolved configuration values.
- Added `e2e help`, `e2e --help`, and `e2e -h` with a descriptive usage banner (exits 0 instead of failing).

## [0.3.0] - 2026-02-25

### Added

- Added `e2e doctor` with config/tooling/SSH/Xcode compatibility checks and dedicated test coverage.
- Added `e2e provision --script <path>` for running guest setup scripts.
- Added `e2e init` to generate local `.e2e.env` and `e2e/excludes.rsync` templates.
- Added per-phase and total runtime timing output for `e2e exec` phases.

### Changed

- Normalized relative host paths and added explicit host-root existence validation.
- Hardened dotenv parsing for quoted values and inline comments.

### Fixed

- Fixed exec streaming behavior and `doctor` exit semantics.

### Removed

- Removed unused save-log config contract.

## [0.2.0] - 2026-02-25

### Added

- Added a `--verbose` option to print rendered orchestration commands.
- Added swift-subprocess-backed integration harness support and typed subprocess environment setup.

### Changed

- Enforced SSH connect-timeout handling across rendered SSH and rsync commands.
- Updated integration test execution to use swift-subprocess paths.

## [0.1.0] - 2026-02-25

### Added

- Added the initial `e2e exec` command pipeline with SSH preflight, host->guest sync, optional guest output clearing, guest command execution, and artifact pullback.
- Added dotenv+environment config loading with defaults and validation for required keys.
- Added CLI option parsing for `exec` with strict `--` separation and usage-exit semantics.
- Added deterministic SSH/rsync argv rendering, including exclude-file and inline exclude support.
- Added JSONL tracing with phase and command lifecycle events.
- Added fake-command end-to-end and golden-trace test suites.
- Added user and contributor docs (`README.md`, `CONTRIBUTING.md`) and implementation spec (`SPEC.md`).
- Added MIT license.

### Changed

- Refined rsync exclude mapping behavior and preserved exec override handling for exclude-file configuration.
- Returned phase-specific non-zero exit codes instead of collapsing to generic failures.
