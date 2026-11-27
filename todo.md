# TODO: 0.8 rename plan (WIP)

Work through the tasks below, one small commit each, and tick them off here. Remove this file when the last task is done. Vocabulary follows `GLOSSARY.md`; decisions follow `docs/adr/0001-worker-not-guest.md` and `docs/adr/0002-one-run-per-worker-host-out-as-staging.md`. Reviewed for coverage, for a downstream upgrade of pandoras-box, and for technical correctness against the code.

## Policy shared by every public rename

- No aliases: 0.8 switches to the new names in one step. A retired name is refused, not ignored. Today the config loader silently ignores unknown `E2E_*` keys (`ConfigLoader.swift:64-89` reads only `ConfigKey` cases), so an optional renamed key (`E2E_TIMEOUT_SSH`, `E2E_CLEAR_GUEST_OUT`) would fall back to its default without a word. 0.8 recognises every retired key, in the env file and in the environment, and stops with a config error (exit `1`) that names the replacement.
- A retired flag is a usage error (exit `2`) that names the replacement.
- Wire formats (trace JSONL, `ui` reply JSON, stderr lines scripts parse) carry no aliases; they change in one release, marked **Breaking** in CHANGELOG with the old and new text.
- Every task that changes something a user or script can observe lists each changed string with its old and new text, and adds a CHANGELOG entry under `## [Unreleased]` with a "How to migrate" line.
- A running `ui` session does not survive the upgrade: stop or abort it with 0.7 first. 0.8's worker script detects a session started by 0.7 and refuses every action except `status` and `abort` with an error that says so.

## Upgrade order (goes into CHANGELOG "How to migrate" and README)

1. With 0.7 still installed, stop or abort every active `ui` session.
2. Copy anything you want to keep out of `E2E_HOST_OUT/ui`.
3. Install 0.8 on every host that uses the worker (`./scripts/install-local`). Do this before step 4: 0.7 does not know the new keys.
4. Rename keys in every env file (`.e2e.env` and files passed with `--env-file`, for example `~/.config/e2e/*.env`), in shell profiles and in CI. Run `e2e doctor`; it names any retired key left over.
5. Relink the skill as `worker-ui` wherever `guest-ui` is linked (for example `~/.agents/skills/guest-ui`).
6. Update scripts and agent instructions: flags (`--connect-timeout`, `--text`), reply fields (`request`, `answered`), stderr patterns (`Starting worker session`), `e2e config` source labels, archive entries (`receipt-N`), and the history location for screenshots and archives.
7. The first `ui start` rebuilds the XCTest driver on the worker; old builds under `/tmp/e2e-ui-<uid>/` can be deleted.

## Decisions

- No aliases for any renamed key, flag, field or string (ADR 0001).
- `E2E_SSH_HOST`, `E2E_SSH_USER`, `E2E_SSH_PORT`, `E2E_SSH_OPTS` keep their names: they are settings of the ssh connection, and "SSH host" is avoided only in prose.
- Example values (`E2E_SSH_USER=runner`, `/Users/runner/...`) stay; `runner` there is an example account name, not the retired term.

- History (task 10): key `E2E_HISTORY_DIR`, default `e2e-history` in the host root, with `runs/<start-time>-<run-id>/` and `sessions/<session-id>/`.
- Worker busy (task 11): exit code `75` (sysexits `EX_TEMPFAIL`). An orphaned project command is not tracked: the next run proceeds, and README states that a project command may outlive a host that died during execute.
- Trace (task 04): `phase_start` carries `"traceVersion":2` from 0.8 on.
- Whether retired-name errors stay through 0.9, and task 15, become GitHub issues when this file is removed.

## Tasks and order

1. `01` Refuse retired config keys and flags, naming their replacement (lands first)
2. `02` Rename guest config keys to worker keys
3. `03` Rename the SSH timeout to connect timeout
4. `04` Rename trace phases and status lines to sync, clear, execute, pull
5. `05` Rename guest to worker in doctor checks, help, messages and docs
6. `06` Rename the worker-side ui driver files and the guest-ui skill
7. `07` Rename ui reply fields and receipts: request, answered, receipt-N
8. `08` Replace `--label` with `--text` matching title or label
9. `09` Stop applying exclude patterns to pull (lands with or after 10)
10. `10` Keep run and session folders in a history directory
11. `11` Allow one run per worker root at a time
12. `12` Rename internal types to the glossary (no user migration; lands last)
13. `13` Align README and help wording with the glossary (no user migration; lands last)
14. `14` Fix `e2e config` source labels (bug; **Breaking** for parsers)
15. `15` Scope selectors when several windows match (follow-up to #5, not 0.8-bound)

02 to 08 can land in any order after 01; 06, 07 and 08 share the "0.7 session detected" check and should land in one release.

## [x] 01 Refuse retired config keys and flags, naming their replacement

#### Problem

0.8 renames several `E2E_*` keys and two flags (ADR 0001, glossary). The config loader reads only `ConfigKey` cases and ignores every other `E2E_*` name, in the env file and in the environment (`ConfigLoader.swift:64-89`). After a rename, a required key such as `E2E_GUEST_ROOT` fails as "missing `E2E_WORKER_ROOT`", which does not say why; an optional key such as `E2E_TIMEOUT_SSH` or `E2E_CLEAR_GUEST_OUT` is dropped silently and its default applies.

#### Change

- One table of retired names, each with its replacement and the release that retired it. Keys: `E2E_GUEST_ROOT`, `E2E_GUEST_OUT`, `E2E_CLEAR_GUEST_OUT`, `E2E_TIMEOUT_SSH`. Flags: `--timeout-ssh`, `--label`.
- The check runs in `ConfigLoader.load(from:dotenv:)` before the merge at `ConfigLoader.swift:64-67`, where each value's source is still known, and before `missingRequiredKey`. The env file path is threaded down to it so the message can name the file.
- A new `ConfigLoaderError` case carries every retired key found (not only the first) with its source; `configHint` (`DoctorCommand.swift:156`) renders it: `E2E_GUEST_ROOT was renamed to E2E_WORKER_ROOT in 0.8; rename it in ~/.config/e2e/virtualbuddy.env` (or "in the environment").
- `e2e config set` with a retired key exits `2` with the same message instead of "unknown key".
- Retired flags are refused in all four parsers: `CLI.swift:349`, `:379`, `:405` and `UICommand.swift:35`, each a usage error (exit `2`) naming the replacement.
- `e2e doctor` reports retired keys under `config loaded` with the same hint.

#### Migration

Nothing for users; this task makes the renames in 02, 03 and 08 loud.

#### Acceptance

- Tests: retired key in the env file, in the environment, both; a retired and a new key set together (still an error, so a stale line cannot linger); `config set` with a retired key; each retired flag in each parser, including `e2e ui --timeout-ssh 5 status`.
- The error names the file the key came from.

## [x] 02 Rename guest config keys to worker keys

#### Problem

ADR 0001 renames the guest to the worker. Three keys still say guest.

#### Change

| 0.7 | 0.8 |
|---|---|
| `E2E_GUEST_ROOT` | `E2E_WORKER_ROOT` |
| `E2E_GUEST_OUT` | `E2E_WORKER_OUT` |
| `E2E_CLEAR_GUEST_OUT` | `E2E_CLEAR_WORKER_OUT` |

- `ConfigKey`, the `e2e init` template (`CLI.swift:562-608`), `e2e config` output, README's configuration table and examples, CONTRIBUTING and test fixtures use the new names.
- README table descriptions: "local project directory" -> "host root: project directory to sync", "guest-side project directory" -> "worker root", "local directory to pull artifacts into" -> "host out: staging copy of worker out".
- `E2E_SSH_*` keys are unchanged (see Decisions).
- The old names are retired through 01.

#### Migration

Install 0.8 first (Upgrade order, step 3). Then, in every env file and in every shell profile, CI config or script that exports these variables, rename the keys; values are unchanged. For each env file:

```sh
sed -i '' -e 's/E2E_GUEST_ROOT/E2E_WORKER_ROOT/' -e 's/E2E_CLEAR_GUEST_OUT/E2E_CLEAR_WORKER_OUT/' -e 's/E2E_GUEST_OUT/E2E_WORKER_OUT/' PATH/TO/FILE.env
```

`PATH/TO/FILE.env` is `.e2e.env` in the project and any file you pass with `--env-file`, for example `~/.config/e2e/virtualbuddy.env`. Then run `e2e doctor` (with the same `--env-file`); it names any retired key left over.

#### Acceptance

- `git grep -i guest` finds no config key outside CHANGELOG history and the retired-names table.
- `e2e init` writes the new names.

## [x] 03 Rename the SSH timeout to connect timeout

#### Problem

`E2E_TIMEOUT_SSH`, `--timeout-ssh` and README's "SSH timeout" read like a bound on the remote command. They only set ssh's `-o ConnectTimeout`; a project command that hangs after connecting runs forever.

#### Change

| 0.7 | 0.8 |
|---|---|
| `E2E_TIMEOUT_SSH` | `E2E_CONNECT_TIMEOUT` |
| `-t`, `--timeout-ssh <seconds>` | `-t`, `--connect-timeout <seconds>` |

- Help text, README options and configuration tables say "seconds ssh may take to connect".
- The range check (at least `1`) and its messages name the new key and flag.
- Applies to `exec`, `provision`, `doctor` and `ui` (where the flag goes before the action).
- CHANGELOG Unreleased: remove the bullet at line 12 that repeats the 0.7.0 `E2E_TIMEOUT_SSH` entry word for word.
- No limit on how long the project command may run is added.

#### Migration

- Env files and environment: rename `E2E_TIMEOUT_SSH` to `E2E_CONNECT_TIMEOUT`; the value is unchanged.
- Scripts and agent instructions: replace `--timeout-ssh` with `--connect-timeout`. `-t` keeps working unchanged.

#### Acceptance

- Retired key and flag fail through 01.
- `e2e ui -t 10 status` and `e2e ui --connect-timeout 10 status` both work.

## [x] 04 Rename trace phases and status lines to sync, clear, execute, pull

#### Problem

Each phase has up to three names (code, trace, status line), and all four non-preflight phases say guest or host->guest somewhere. The glossary names the phases preflight, sync, clear, execute, pull.

#### Change

| Code 0.7 | Trace 0.7 | Status 0.7 | 0.8 (all three) |
|---|---|---|---|
| `preflight` | `preflight` | `preflight` | `preflight` |
| `syncHostToGuest` | `sync_host_to_guest` | `sync host->guest` | `sync` |
| `clearGuestOut` | `clear_guest_out` | `clear guest out` | `clear` |
| `guestExec` | `guest_exec` | `guest exec` | `execute` |
| `pullGuestToHost` | `pull_guest_to_host` | `pull artifacts` | `pull` |

Every user-visible string that carries a phase name changes, including the hard-coded ones outside `displayName`:

- Status lines: `[e2e] sync...`, `[e2e] sync completed in 0.19s`, `execute completed`, `pull failed`, `pull completed`, `pull errored`, `pull error ignored after` (today `ExecCommand.swift:98,105,129,141,147,157`).
- `PhaseFailure` error text (`ExecCommand.swift:31`).
- Dry-run prefixes and header: `[sync]`, `[clear]`, `[execute]`, `[pull]` (`CLI.swift:542-549`).
- Help: `exec` "sync, run, pull artifacts" (`CLI.swift:81`) -> "sync, execute, pull"; README lines 11 and 26 likewise.
- Trace `note`: `ignored_due_to_guest_failure` -> `ignored_due_to_project_command_failure` (`Trace.swift:30`).
- Fake ssh fixture label `exec` -> `execute` (`Tests/E2EIntegrationTests/Fixtures/fake-bin/ssh:13-17`); the other fixture labels (`preflight`, `clear`, `sync`, `pull`, `doctor`, `ui`, `host_rsync`) already match. `FAKE_FAIL_PHASE=exec` in tests becomes `execute`.
- CONTRIBUTING's trace contract, README's phase list and trace examples.

#### Migration

**Breaking** for anything that reads `E2E_TRACE_FILE` or matches status lines. Replace:

| 0.7 | 0.8 |
|---|---|
| `"phase":"sync_host_to_guest"` | `"phase":"sync"` |
| `"phase":"clear_guest_out"` | `"phase":"clear"` |
| `"phase":"guest_exec"` | `"phase":"execute"` |
| `"phase":"pull_guest_to_host"` | `"phase":"pull"` |
| `"note":"ignored_due_to_guest_failure"` | `"note":"ignored_due_to_project_command_failure"` |
| `[e2e] sync host->guest` | `[e2e] sync` |
| `[e2e] guest exec` | `[e2e] execute` |
| `[e2e] pull artifacts` | `[e2e] pull` |

Event kinds, ordering, `argv`, `exitCode`, `durationMs` and `timestamp` are unchanged.

#### Acceptance

- Trace golden tests updated; one test asserts the full set of phase strings.
- CHANGELOG entry marked **Breaking** with the table above.

- `phase_start` gains `"traceVersion":2` (Decisions), so consumers can tell 0.8 traces from 0.7 ones.

## [ ] 05 Rename guest to worker in doctor checks, help, messages and docs

#### Problem

User-facing text says guest, VM and runner where the glossary says worker and test runner; one message names a product (VirtualBuddy). Some of these strings are parsed by downstream scripts.

#### Change

Every changed string, old -> new:

| Where | 0.7 | 0.8 |
|---|---|---|
| `client.py:28` (stderr, **parsed downstream**) | `Starting guest session <id>` | `Starting worker session <id>` |
| `client.py:43` | `Guest unreachable. Check VirtualBuddy and the configured SSH address.` | `Worker unreachable. Verify the worker is running and reachable at E2E_SSH_HOST.` |
| `client.py:72` | `the guest keeps the evidence` | `the worker keeps the evidence` |
| doctor (`DoctorCommand.swift:46,49`) | `ssh connectivity to guest` | `ssh reaches the worker` |
| doctor (`:63,74,77`) | `guest tool reachable: X` | `worker tool reachable: X` |
| doctor (`:82`) | `host/guest xcodebuild -version parity` | `host/worker xcodebuild -version parity` |
| `guest.py:30` | `SSH user must be signed in at the guest console` | `SSH user must be signed in at the worker console` |
| `guest.py` | `Guest runner active: X` | `Test runner active on the worker: X` |
| `guest.py:74` | `Legacy runner has no abort supervisor. End its process group in the guest, ...` | `Test runner from an older e2e has no abort supervisor. End its process group on the worker, ...` |
| `guest.py:80` | `Session runner is still active. Inspect the guest process ...` | `The session's test runner is still active. Inspect it on the worker ...` |
| `guest.py:187` | `Runner is shutting down; retry stop` | `Test runner is shutting down; retry stop` |
| `guest.py:189` | `Runner ended or action unresolved; ...` | `Test runner ended or the last request has no receipt; ...` |
| `guest.py:228` | (runner wording) | test runner wording |
| help `CLI.swift:82` | `run a guest setup script` | `run a setup script on the worker` |
| help `CLI.swift:94,99` | `Sync local tree to guest`, `guest output directory` | `Sync the host root to the worker`, `worker out` |
| help `UICommand.swift:8` | `GUEST_PATH` | `WORKER_PATH` |
| help `CLI.swift:76` and other `ui` help | guest | worker |

- README: "macOS VM" in the pitch -> "a second Mac, usually a VM on your host"; "fill in SSH host" (line 23) -> "fill in the worker's hostname"; every guest -> worker; "XCTest job" -> "test runner".
- `scripts/test-ui-abort:2`, `scripts/ui-smoke:2` ("test guest"), `.agents/skills/install-e2e/SKILL.md:6` ("guest driver"), CHANGELOG Unreleased line 20 ("guest session").

#### Migration

**Breaking** for scripts that match these strings:

- Session recovery that parses stderr for `Starting guest session ([0-9a-f]{32})` (for example pandoras-box `tools/prefab-workbench/script/probes/guest_app_session.py:79`) must match `Starting worker session ([0-9a-f]{32})`. If it does not, a failed `start` skips its cleanup and leaves the session running on the worker.
- Scripts that grep doctor output use the new check names above.
- Exit codes are unchanged.

#### Acceptance

- `git grep -in 'guest\|virtualbuddy'` over the whole repo (Sources, Tests, scripts, skills, .agents, README, CONTRIBUTING, CHANGELOG Unreleased) finds only the retired-names table (01) and CHANGELOG history.

## [x] 06 Rename the worker-side ui driver files and the guest-ui skill

#### Problem

`Sources/e2e/UI/guest.py`, `GuestDriverProof.xcodeproj`, `ProofTests/GuestDriver.swift` and the skill `skills/guest-ui` carry the old name.

#### Change

- `guest.py` -> `worker.py`; `GuestDriverProof` project and scheme -> `WorkerDriverProof`; `GuestDriver.swift` -> `WorkerDriver.swift`.
- Keep the XCTest target name `ProofTests`. Abort finds a session's test runner by the `ProofTests-Runner` executable (`guest.py:63-66`), so keeping the target lets 0.8 abort a session started by 0.7.
- `client.py` loads `worker.py` and ships every file under `ProofTests` (`client.py:31`); `scripts/test-ui-abort:30` reads the worker script by its new name.
- `skills/guest-ui` -> `skills/worker-ui`, with its text in glossary terms (worker, session, request, receipt, outcome, `--text`, verify rather than check).
- Worker script detects a session started by 0.7 (no driver version recorded in the session directory) and refuses every action except `status` and `abort`: `Session <id> was started by e2e 0.7; abort it, then start a new session.` (shared with 07 and 08).

#### Migration

- Stop or abort active sessions with 0.7 before upgrading (Upgrade order, step 1). If you forget, 0.8 refuses actions on that session and `e2e ui --session ID abort` ends it.
- Rerun `./scripts/install-local` on each host. Each install goes into a fresh release folder, so no old file lingers; old `releases/release.*` folders can be deleted by hand.
- The skill is not installed by install-local. Where you linked `guest-ui` (for example `~/.agents/skills/guest-ui` -> `~/Coding/e2e/skills/guest-ui`), remove the link and link `skills/worker-ui` instead. After pulling 0.8 the old link dangles and agents silently lose the skill. Update docs that name `guest-ui`.
- The first `ui start` rebuilds the driver on the worker, because the build cache is keyed by a digest of the driver files (`/tmp/e2e-ui-<uid>/<digest>/Derived`). Old digest directories stay until reboot or manual deletion.

#### Acceptance

- Test: 0.8 `abort` ends a session whose runner was built from 0.7 files.
- Test: the bundle built by `swift build` contains no `GuestDriver.swift` after the rename (`.build/.../e2e_e2e.bundle`).

## [x] 07 Rename ui reply fields and receipts: request, answered, receipt-N

Closes #7.

#### Problem

- The request number is called `step` in action replies and `last` in `status`/`abort`; agents never read either (transcripts: 0 uses).
- `outcome: "observed"` means "the last request has a receipt", even after a click; it reads as if `observe` ran.
- Receipts are stored as `result-N`, which the glossary avoids.
- With zero requests, `outcome` reports the non-unknown value although nothing was asked (`guest.py:179,181`).

#### Change

| 0.7 | 0.8 |
|---|---|
| `step` (action replies) | `request` |
| `last` (`status`, `abort`) | `request` |
| `outcome: "observed"` | `outcome: "answered"` |
| `outcome: "unknown"` | unchanged |
| no requests yet: `"observed"` | `outcome` omitted |
| `result-N` in the session directory and archive | `receipt-N` |
| `window-N.png` | unchanged (N is the request number) |

- Producers and consumers: `guest.py:179,181,216` and the `receipt(i)` reader, `GuestDriver.swift:83` (writes the receipt file) and its `var step`, `client.py:55` (PNG name from the reply's request number).
- The internal `results` field (driver output directory, popped by `client.py:67` before printing) is renamed in 12; users never see it.
- Help and README say what the number is: "request numbers every request the driver received; an error receipt means no input reached the app."
- A session started by 0.7 is refused (see 06), so a 0.8 worker script never waits for `receipt-N` from a 0.7 driver that writes `result-N`.

#### Migration

**Breaking** for scripts that parse `ui` replies or session archives:

- `reply["step"]` and `reply["last"]` -> `reply["request"]`.
- `outcome == "observed"` -> `outcome == "answered"`; a missing `outcome` means no request yet.
- In archives, read `receipt-N` instead of `result-N`; `request-N` is unchanged. Archives written by 0.7 keep `result-N`; tools that read old archives accept both.

#### Acceptance

- `Tests/UI/test_session.py:88-89`, `scripts/test-ui-abort:104` and `scripts/ui-smoke` assert the new fields.
- Test: zero requests gives no `outcome`.

## [x] 08 Replace --label with --text matching title or label

Closes #5.

#### Problem

`--label` matches the accessibility label only. Most AppKit controls carry their visible text as `title:` (observe trees: 683 elements with a title and no label, 228 the reverse). In every recorded `--label` attempt (4 of 4) agents copied a `title:` and got "Found 0 matches", then fell back to generated ids like `_NS:30`. No string in 1,327 observed elements is one element's title and another's label.

#### Change

- `click --text VALUE` and `read --text VALUE` match an element whose title or label equals VALUE, ignoring surrounding whitespace (two real titles end in a space). Value and placeholder are not matched.
- NSPredicate cannot trim; build the predicate in `GuestDriver.swift:67-68` as `label MATCHES %@ OR title MATCHES %@` with `\s*` around `NSRegularExpression.escapedPattern(for:)`, and verify it on a real worker (TextEdit Settings: "Wrap to page").
- `--label` is removed, without an alias; 01 makes it a usage error that names `--text`.
- Both sides change: the host parser (`UICommand.swift:98`) and the worker script (`guest.py:200`). A 0.7 driver would treat any non-`--id` selector as a label, so sessions started by 0.7 are refused (see 06).
- `read` returns the first non-empty of value, title, label. `title` and `label` are non-optional and often empty, so test for emptiness, not nil (today `value ?? label`, `GuestDriver.swift:79`).
- The 0-match hint says what `--text` compares; the multi-match error lists each match with identifier, title and label.
- Help placeholder for `--id` becomes `IDENTIFIER`, distinct from session and bundle IDs.

#### Migration

- Replace `--label` with `--text` in scripts and agent instructions (for example pandoras-box `tools/prefab-workbench/script/probes/correction_save.py:66`).
- Every element `--label X` found, `--text X` also finds. It may also find an element whose title is X; that shows up as a "Found 2 matches" error with no input sent, never as a wrong click. Disambiguate with `--id`.

#### Acceptance

- Driver tests: title-only, label-only, both equal, both different, surrounding whitespace, two matches, `read` on a checkbox (value `0`/`1`) and on a title-only element.

## [x] 09 Stop applying exclude patterns to pull

Lands with or after 10.

#### Problem

Pull passes the same `--exclude`/`--exclude-from` arguments as sync (`Sources/e2e/SSHRsync.swift:45`). A file in worker out that matches an exclude pattern (for example `*.log` or `.build`) is never brought back, and excluded files in host out survive every pull, so host out is not the copy of worker out the glossary defines. README never says which phases excludes affect.

#### Change

- Pull runs without exclude arguments; sync keeps them.
- README states: "Exclude patterns apply to sync only. Excluded paths are not copied to the worker, and copies already on the worker are not deleted."

#### Migration

- If you relied on excludes to keep large files out of host out, stop writing them to worker out in your project command.
- If you relied on an exclude pattern to protect `E2E_HOST_OUT/ui` from pull, that protection ends; 10 moves `ui` output out of host out, so land both together.
- With the default `E2E_RSYNC_OPTS` (`-az --delete --mkpath`), the first pull after upgrading removes stale excluded files from host out. If you override `E2E_RSYNC_OPTS` without `--delete`, nothing is removed.

#### Acceptance

- Argv tests: pull has no `--exclude`; sync unchanged.
- Integration test: an excluded name in worker out arrives in host out.

## [x] 10 Keep run and session folders in a history directory

Implements ADR 0002.

#### Problem

`e2e ui` writes screenshots and session archives to `E2E_HOST_OUT/ui` (paths built in `client.py:54,63` from `argv[1]`, which is `config.hostOut`, `CLI.swift:152`). The next pull mirrors worker out with `--delete` and removes them. README only warns about it.

#### Change

- A new config key names the history directory. `E2E_HISTORY_DIR`, default `e2e-history` in the host root, with `runs/<start-time>-<run-id>/` and `sessions/<session-id>/`. The default must not be a cache location, since history is meant to be kept.
- After pull, every run (`exec` and `provision`, with or without clear) copies host out into its run folder, also when the project command failed.
- `ui` writes screenshots and the session archive into the session folder, never into host out. `client.py` receives the history path instead of host out.
- Replies that name a path (`observe` screenshot, `stop`/`abort` archive) point into the session folder.
- Host out stays the staging copy of worker out; nothing else writes there.
- `e2e init` adds the history directory to the project's ignore guidance if it defaults inside the host root.
- No retention in 0.8; README says pruning is the user's job.

#### Migration

- Screenshots and archives move from `E2E_HOST_OUT/ui/<session>/` to the session folder. Scripts that glob `E2E_HOST_OUT/ui/*/session.tar.gz` read the path from the `stop`/`abort` reply instead, or glob the new location.
- Archives already under `E2E_HOST_OUT/ui` are deleted by the next pull, as before; copy them out first (Upgrade order, step 2).
- If you point `E2E_HOST_OUT` at a cache directory to keep archives out of the project (as pandoras-box does in `~/.config/e2e/virtualbuddy.env`), set the history key to a kept location instead, and add it to `.gitignore` if it lies inside the project.
- Docs that say stop "retrieves a session archive to the configured host output directory" (for example pandoras-box `docs/agents/virtualbuddy-computer-use.md:39`) now say "to the session folder in the history".

#### Acceptance

- Integration test: `ui stop` archive survives a following `exec` pull.
- Each run gets exactly one run folder.

## [ ] 11 Allow one run per worker root at a time

Implements ADR 0002.

#### Problem

Two concurrent runs against one worker root overwrite each other: the second sync replaces the project under the first, clear empties the first run's worker out, and the last pull wins in host out. Nothing prevents it.

#### Change

- A run holds an exclusive lock per worker root, on the worker, from before sync until pull ends, so runs from different hosts are covered. Every phase is a separate ssh or rsync connection, so the lock needs its own long-lived holder: one extra ssh connection for the whole run.
- macOS has no `flock(1)`; use `/usr/bin/lockf` with a holder that blocks on stdin, for example `lockf -t 0 <lockfile> cat`. When the host process dies, the connection closes, `cat` reads EOF and the lock is released. This holds without a tty (no SIGHUP) and with ControlMaster in `E2E_SSH_OPTS`.
- A second run fails before sync with a "worker busy" error and exit code `75`, naming the worker root and, if known, the holder (host, start time).
- This is not the `ui` mechanism: the `ui` flock is held for one call only (`guest.py:235`), and session exclusivity is the `active` symlink.

#### Migration

- Scripts that start two runs against one worker root in parallel get "worker busy" for one of them. Run them one after another, or give each its own worker root.
- README's exit-code table documents the new code.

#### Acceptance

- Integration test with two overlapping runs: one succeeds, one fails before sync with the busy error.
- Killing the host process mid-run releases the lock.
- State the orphan guarantee: if the host dies during execute, the project command may keep running and writing worker out after the lock is released. The next run neither waits for it nor kills it.


## [ ] 12 Rename internal types to the glossary

No user migration. Lands after 02 to 08.

#### Change

| Now | After |
|---|---|
| `SSHEndpoint` | `WorkerConnection` (a worker login plus port and connect timeout) |
| `SSHEndpoint.host` | `hostname` |
| `SSHEndpoint.destination` | `login` (`user@hostname`) |
| `RsyncEndpoint` (`.host`, `.guest`) | `RsyncDirectory` (`.host`, `.worker`) |
| `GuestPath` | `WorkerPath` |
| `E2EConfig.guestRoot`, `guestOut` | `workerRoot`, `workerOut` |
| `ExecCommand.Phase` cases | `sync`, `clear`, `execute`, `pull` (with 04) |
| `guestCommand`, `guestExecArgs`, `clearGuestOutArgs`, `rsyncHostToGuestArgs`, `rsyncGuestToHostArgs` | `projectCommand`, `executeArgs`, `clearArgs`, `syncArgs`, `pullArgs` |
| `ConfigSources.dotenv`, `dotenvPath`, `parseDotenvValue` | `envFile`, `envFilePath`, `parseEnvFileValue` |
| `results` field between worker script and client (`guest.py:181,185,224`, `client.py:67`) | `testOutput` |
| `E2E_OUTPUT` log marker (`GuestDriver.swift:28`, `guest.py:40`, `scripts/test-ui-abort:61`, `Tests/UI/test_session.py:100`) | `E2E_TEST_OUTPUT` |
| `var step` in the Swift driver | `request` |
| Python identifiers with `guest` in `client.py`, the worker script, tests | `worker` |
| Test names and fixtures (`FAKE_GUEST_*` variables) | `worker` |

- Doc comments use glossary terms (`ExecCommand.swift:7` "A step of exec" -> "A phase of a run").
- CONTRIBUTING's source map and "Domain types" group follow.

#### Acceptance

- `git grep -i guest` in `Sources/` and `Tests/` is empty apart from the retired-names table and CHANGELOG.

## [ ] 13 Align README and help wording with the glossary

No user migration. Lands last.

#### Change

- "dotenv file" -> "env file (dotenv syntax, default: .e2e.env)" in every help text (`CLI.swift:80,85,100,110,119,122,139`), README (`:86,106,135`), CONTRIBUTING and `ConfigKey.swift:1`; state that its keys never reach the project command and that `${VAR}` is not expanded.
- "options" for words passed to ssh and rsync, "flags" for e2e's own arguments; drop "extra" from `E2E_SSH_OPTS`/`E2E_RSYNC_OPTS` descriptions and say that setting them replaces the default (including `--delete` and `--mkpath` for rsync).
- "check" only for the glossary term and `ui check`; "verify" for the verb (README "Guest smoke check", skill, `client.py`). "preflight check" (README:227) and "connectivity check" (README:140, `CLI.swift:78`) go.
- "guest command" -> "project command"; "remote environment" (`CLI.swift:107`) -> "the worker".
- `ui status`: document both forms, bare (active session ID or null) and scoped (request, receipt, outcome).
- Stop vs abort in help: stop is a request that ends the session; abort ends the test runner without a request.
- README configuration section lists flags as the highest source, then environment, env file, default.

#### Acceptance

- A wording check script greps the `_Avoid_` terms from GLOSSARY.md over README, CONTRIBUTING, help texts and skills, with an allowlist for real names (`E2E_SSH_HOST`, the `runner` example account, rsync's "destination"). It passes, and is kept in `scripts/` for later changes.

## [ ] 14 Fix e2e config source labels

Bug, found during the glossary review.

#### Problem

- A key set to an empty value in the env file (`E2E_HOST_OUT=`) loads the default but prints `(from .e2e.env)` (`ConfigCommand.swift:57`; the loader treats empty as unset).
- A key with no default (`absent`), or a default exclude file that does not exist, prints an empty value labelled `(default)`, though there is no default.

#### Change

- The label names the source whose value won: `(from flag)`, `(from environment)`, `(from <env file path>)`, `(default)`.
- A key with no value prints `(not set)`.

#### Migration

**Breaking** for parsers of `e2e config` output. The label set becomes `(from flag)`, `(from environment)`, `(from <path>)`, `(default)`, `(not set)`. A parser that strips only `(from …)` and `(default)` (for example pandoras-box `tools/prefab-workbench/script/probes/guest_app_session.py:14`) must also strip `(not set)`, or it passes `(not set)` on as a value; an unset `E2E_SSH_OPTS` would reach ssh as the words `(not` and `set)`. Prefer `e2e config KEY`, which prints the bare value.

#### Acceptance

- Tests for empty env-file value, absent key, missing default exclude file, environment overriding the env file, flag overriding both.

## [ ] 15 Scope selectors when several windows match

Follow-up to #5; not bound to 0.8.

#### Problem

`read --id 'First Text View'` returned "Found 6 matches" with six TextEdit windows open (transcript, 2026-11-25). The selector searches every descendant of the app, so any element repeated per window is ambiguous, whatever the selector field.

#### Options

- Search the frontmost window first, then the app.
- Add a window scope (`--window N` or by title).
- Keep it and improve the multi-match error (list each match's window).

#### Migration

Depends on the option. Searching the frontmost window first changes what an existing selector matches when a dialog or sheet is open over the main window (for example pandoras-box `correction_save.py:130` clicks `--id` inside a dialog), so that option is **Breaking** and needs a note; the other two are additive.

#### Acceptance

To decide; collect more cases first.
