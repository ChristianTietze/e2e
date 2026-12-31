# Contributing

This project prioritizes correctness of orchestration behavior and deterministic testing.

## Design rules

These hold across every command. Change them only on purpose.

- `exec` runs its phases in a fixed order: preflight, sync, clear (optional), execute, pull. Config, preflight and sync failures stop the run before the project command.
- Pull runs after every project command attempt that was not interrupted, so failed runs still bring back their artifacts. For ordinary `exec` and `provision`, the project command's exit code wins. A pull failure decides the exit code only when the project command exited `0`.
- A worker login's screen takes one holder at a time: a run holds the screen lock (`WorkerLock`) on the worker from after preflight until it ends, through its own ssh connection; a hold (`LockCommand`) does the same from the host; a `ui` session's supervisor holds it on the worker until the test runner ends. A refused run, hold or `ui start` exits `75`.
- An interrupted run frees the lock only after its project command has ended: on SIGINT or SIGTERM (`Interruption`), `exec` and `provision` start no further phase, end the project command's process group on the worker over a second ssh connection (`ProjectCommandGroup`), and exit `128` plus the signal. Ending the local execute ssh is not enough: without a terminal, sshd sends the project command no SIGHUP. Phase commands run in process groups of their own, so a terminal's Ctrl-C reaches only `e2e`.
- Host out is staging that each pull overwrites; nothing else writes there. What a run or session keeps goes to its folder in the history (`RunHistory`, `client.py`), which nothing overwrites. Both belong to the host: sync leaves out whichever lies inside the host root, with the folder a symlink there leads to, and `e2e/local.env` and `e2e/history/`, never the rest of `e2e/`. Worker out belongs to the worker: sync leaves out its path in the worker root, so `--delete` keeps it. These patterns come first in the rsync command, since rsync applies the first one that matches, and again after `E2E_RSYNC_OPTS`, where a `!` rule may have cleared them. `ConfigLoader` refuses a `!` in the patterns after that.
- In ordinary mode, a failed phase exits with its command's exit code, such as `255` from ssh. With `exec --json`, ssh confirms the project status on a separate stream and the CLI writes one result to stdout. The result carries the project status, phase outcomes, and history outcome. The CLI exit code describes e2e's work. Usage errors exit `2`.
- Spawn processes from argv arrays, never from a host shell string. Two strings are split by another program: the worker's shell gets `cd <worker root> && <command>` with every part quoted by `SSHRsync.shellQuote`, and rsync splits its `-e` ssh command at spaces, so no word of it may hold one.
- A repository's files choose no command and no ssh or rsync option on the host ([ADR 0006](docs/adr/0006-repository-files-choose-no-host-options.md)): no key passes options to ssh, the worker login holds only plain characters, rsync's options come from the worker file, the environment or an env file named with `-e`, and the worker's start command from the worker file only. The path keys are not covered yet.
- Parse config values into their domain types once, in `ConfigLoader`: option strings into `ShellWords`, paths into `HostPath` or `WorkerPath`, and the connection into `WorkerConnection`. Each key's name, place, value kind and default live in `ConfigKey`.
- SSH stays non-interactive: every ssh call gets `BatchMode=yes`, and nothing asks for host GUI input.
- Treat the config files as untrusted input: validate required keys, typed values and their ranges, and normalize host paths lexically. Never normalize or resolve a worker path on the host: pass it on as configured, and compare two only as written, giving up at a `..` (`WorkerPath.relativePath`).
- Tracing must never change command behavior; trace write failures are swallowed.
- Out of scope: wrappers for `make`, `mise` or `xcodebuild`, VM creation or boot, and continuous sync. Projects bring their own commands, and the worker file may name one that starts the worker (`E2E_WORKER_START`); what it does is its own business.

## Stack and architecture

- Swift package, macOS 13+, one dependency: `swift-subprocess` (`Subprocess` module), used by `ProcessRunner`.
- Argument parsing is hand-written in `CLI` for every command; there is no argument-parser dependency.
- `e2e ui` hands off to Python: the host client talks to a worker script over the configured SSH command, and the worker drives the app through a bundled XCTest project.

Source map:

| File                                                                     | Role                                                                                                                 |
|--------------------------------------------------------------------------|----------------------------------------------------------------------------------------------------------------------|
| `Sources/e2e/main.swift`                                                 | entry point                                                                                                          |
| `Sources/e2e/CLI.swift`                                                  | parsing, usage texts, dispatch, `provision`, dry run                                                                 |
| `Sources/e2e/Config.swift`                                               | `E2EConfig` value, and `RunConfig`, one with a worker root, which a run takes                                        |
| `Sources/e2e/ConfigKey.swift`                                            | the `E2E_*` keys in `e2e config` order, each with its value kind and default                                         |
| `Sources/e2e/ProjectDirectory.swift`                                     | the directory with `e2e/project.env`, the names of the project's config files, and the `.e2e.env` fallback           |
| `Sources/e2e/InitCommand.swift`                                          | `e2e init`                                                                                                           |
| `Sources/e2e/ConfigSources.swift`                                        | the config files and the environment: dotenv parsing, precedence, where each value came from                          |
| `Sources/e2e/ConfigFileAccess.swift`                                     | reading and writing config files, through symlinks                                                                    |
| `Sources/e2e/ConfigLoader.swift`                                         | `E2EConfig` from the sources: defaults, retired keys, validation                                                      |
| `Sources/e2e/ConfigCommand.swift`                                        | `e2e config` (values and their sources)                                                                              |
| `Sources/e2e/ConfigSetCommand.swift`                                     | `e2e config set` (key/value and interactive)                                                                         |
| `Sources/e2e/DoctorCommand.swift`                                        | `e2e doctor` checklist                                                                                               |
| `Sources/e2e/ExecCommand.swift`                                          | phase pipeline, exit semantics, status lines; `Phase` with its trace and display names                               |
| `Sources/e2e/RetiredName.swift`                                          | renamed keys and flags, refused with their replacement                                                               |
| `Sources/e2e/Version.swift`                                              | `Version`, a release's `X.Y.Z`, and `Version.current`, that of this build                                            |
| `Sources/e2e/Changelog.swift`                                            | the releases in the bundled CHANGELOG.md                                                                             |
| `Sources/e2e/ChangelogCommand.swift`                                     | `e2e changelog`, and the notice when a project's usages are at another release                                       |
| `Sources/e2e/UsageCommand.swift`, `Usage.md`                             | `e2e usage`, and the guidance it prints                                                                              |
| `Sources/e2e/RunHistory.swift`                                           | run folders in the history                                                                                           |
| `Sources/e2e/WorkerLock.swift`                                           | the screen lock on the worker that runs and holds take                                                               |
| `Sources/e2e/WorkerStart.swift`                                          | the command that starts the worker, and which worker it starts                                                       |
| `Sources/e2e/LockCommand.swift`                                          | `e2e lock status` and `e2e lock hold`                                                                                |
| `Sources/e2e/Interruption.swift`                                         | SIGINT and SIGTERM taken over for a run or `ui`; `Interrupted` with its exit code                                    |
| `Sources/e2e/ProjectCommandGroup.swift`                                  | the project command's process group on the worker: recorded by execute, ended for an interrupted run                 |
| `Sources/e2e/ScratchFolder.swift`                                        | the project command's `TMPDIR` on the worker: set up and deleted by execute's shell line                             |
| `Sources/e2e/UI/desktop.py`                                              | what about the worker's desktop gets in the way of UI tests, for `doctor` and `ui check`                             |
| `Sources/e2e/WorkerDisk.swift`                                           | free space on the worker, for a run's warning and `doctor`                                                           |
| `Sources/e2e/SSHRsync.swift`                                             | deterministic ssh/rsync argv rendering                                                                               |
| `Sources/e2e/ProcessRunner.swift`                                        | subprocess execution                                                                                                 |
| `Sources/e2e/Trace.swift`                                                | `TraceEvent` and its `Note`, `TraceSink`, JSONL file sink                                                            |
| `Sources/e2e/UICommand.swift`                                            | `e2e ui` action parsing and validation                                                                               |
| `Sources/e2e/UI/client.py`                                               | host transport: sends one request over ssh, stores screenshots and session archives under `E2E_HISTORY_DIR/sessions` |
| `Sources/e2e/UI/worker.py`                                               | one serialized worker operation per request; session state under `/tmp/e2e-ui-<uid>`                                 |
| `Sources/e2e/UI/supervisor.py`                                           | owns and cancels the detached `xcodebuild` process group                                                             |
| `Sources/e2e/UI/WorkerDriverProof.xcodeproj`, `ProofApp/`, `ProofTests/` | XCTest driver that executes the numbered requests                                                                    |

Domain types:

| File                                 | Type                                                                                                                          |
|--------------------------------------|-------------------------------------------------------------------------------------------------------------------------------|
| `Sources/e2e/HostPath.swift`         | `HostPath`: an absolute host path, normalized lexically                                                                       |
| `Sources/e2e/WorkerPath.swift`       | `WorkerPath`: a worker path, passed on as configured                                                                          |
| `Sources/e2e/WorkerConnection.swift` | `WorkerConnection`: the worker login (`user@hostname`), the port (1 to 65535) and ssh's connect timeout (at least 1 second)   |
| `Sources/e2e/RsyncDirectory.swift`   | `RsyncDirectory`: a host or worker directory as an rsync argument, with the trailing slash that makes rsync copy its contents |
| `Sources/e2e/ShellWords.swift`       | `ShellWords`: splitting option strings and rendering argv as a POSIX shell line                                               |

The `UI` directory ships as a package resource. `scripts/install-local` installs the executable together with its resource bundle; a bare copy of the binary cannot run `e2e ui`, `e2e changelog` or `e2e usage`.

`Usage.md` is what agents learn `e2e` from; `skills/worker-ui` only says to run `e2e usage`, so change guidance there. `UsageEndToEndTests` runs every `e2e` command in it and its recipe against stand-in tools. After a change to the recipe, also run it with real `xcodebuild` against a failing test, a crash and a run with no tests.

CHANGELOG.md ships in the same bundle. `Sources/e2e/CHANGELOG.md` is a symlink to it, since a package resource must lie in its target's folder, and the build copies the file it points to. SwiftPM's deprecated `--build-system native` copies the symlink itself, which `ChangelogEndToEndTests` and `scripts/install-local` catch.

## Development workflow

Keep commits small and atomic.

1. Write or update tests first (red).
2. Implement the smallest fix or feature (green).
3. Run the test commands below that cover the change.
4. Commit only the verified files.

To release X.Y.Z, add its `## [X.Y.Z] - date` heading to CHANGELOG.md, set `Version.current` in `Sources/e2e/Version.swift` to match (`VersionTests` fails until you do), and tag `X.Y.Z`.

## Testing

| Command                                    | Covers                                                                                | Needs                                                   |
|--------------------------------------------|---------------------------------------------------------------------------------------|---------------------------------------------------------|
| `swift test --package-path .`              | unit tests (`Tests/E2ETests`) and compiled-binary tests (`Tests/E2EIntegrationTests`) | nothing                                                 |
| `python3 -m unittest discover -s Tests/UI` | UI client and worker session logic, archives                                          | nothing                                                 |
| `python3 -m unittest discover -s Tests/scripts` | what `scripts/check-wording` flags                                               | nothing                                                 |
| `scripts/check-wording`                    | words GLOSSARY.md says to avoid and names 0.8 retired, in docs, skills, help texts, scripts, the UI's Python, and Swift strings and comments | a debug build                                           |
| `scripts/test-ui-abort`                    | worker abort against real subprocesses                                                | nothing (no SSH or Xcode)                               |
| `scripts/ui-smoke [--env-file PATH]`       | TextEdit round trip: type, observe, stop, archive                                     | a configured project and a worker with a signed-in user |

Swift test layers:

1. Unit tests: config parsing, defaults and precedence; command rendering and quoting; pipeline order and exit semantics; trace emission; CLI parsing; doctor checks.
2. Compiled-binary tests: run the real `e2e` binary with `ssh`, `rsync` and `xcodebuild` replaced on `PATH` by the fixture scripts, asserting exit codes, call order and the argv each call received without a worker (`EndToEndTests`, `SSHOptionsEndToEndTests`, `ConfigEndToEndTests`, `DoctorIntegrationTests`, `UIEndToEndTests`, `HistoryEndToEndTests`, `RetiredNameEndToEndTests`, `WorkerLockEndToEndTests`, `WorkerCleanupEndToEndTests`, `VersionEndToEndTests`, `InterruptEndToEndTests`, `DefaultDirectoriesEndToEndTests`, `WorkerFileEndToEndTests`, `WorkerStartEndToEndTests`, `ProjectFileEndToEndTests`, `OldEnvFileEndToEndTests`, `InitEndToEndTests`, `ChangelogEndToEndTests`, `UsagesNoticeEndToEndTests`, `UsageEndToEndTests`). The harness gives the binary a `HOME` inside its sandbox, so no test reads the developer's worker file. `EndToEndHarness.start` returns a running binary that a test can signal. In a debug build, `E2E_TEST_LOCK_TIMEOUT` sets the screen lock's heartbeat timeout in whole seconds, instead of 30, and the heartbeat interval to a third of it.
3. Golden trace tests: stable JSONL event sequences for success and failure flows, ignoring timestamps (`TraceGoldenTests`).

### Fixture scripts

`Tests/E2EIntegrationTests/Fixtures/fake-bin/ssh`, `rsync` and `xcodebuild`, and `df`, which reports `FAKE_FREE_GB` (default 400) of `FAKE_TOTAL_GB` (default 500) free on the worker's disk `FAKE_DISK`:

- log each invocation to `FAKE_CALLS_FILE` as JSONL with the fake's pid, including the request `e2e ui` sends to the worker,
- infer the phase from the argv shape (see each script's docstring),
- fail on demand with `FAKE_FAIL_PHASE` and `FAKE_FAIL_CODE`,
- fail every ssh call with `255`, as for an unreachable worker, until the file `FAKE_WORKER_UP_FILE` names exists,
- run the screen lock's script locally with the real `/usr/bin/lockf`, under `FAKE_LOCK_BASE` (the harness sandbox) instead of `/tmp`, and so the script that ends an interrupted run's project command,
- hold execute until the file `FAKE_EXEC_WAIT_FILE` names exists, and a `ui` request until `FAKE_UI_WAIT_FILE` does (at most 10 seconds each),
- with `FAKE_EXEC_ON_HOST=1`, run the shell command execute sends to the worker on the host instead, in a session of its own, as sshd does, so it outlives a killed fake ssh; the worker root must then be a host directory,
- with `FAKE_SYNC_ON_HOST=1`, let macOS's rsync carry out sync with the options and exclude patterns given; the worker root must then be a host directory,
- report versions from `FAKE_WORKER_XCODE_VERSION`, `FAKE_HOST_XCODE_VERSION`, `FAKE_WORKER_RSYNC_VERSION`, `FAKE_WORKER_MISE_VERSION`,
- answer the `e2e ui` worker script with `FAKE_UI_REPLY` (default `{}`).

## JSONL trace contract

One JSON object per line. Absent values are omitted, not written as `null`, and key order is unspecified.

- `kind`: `phase_start`, `phase_end`, `command_start`, `command_exit`, `command_error`, `process_exit`
- `traceVersion`: int, on `phase_start` only; `2` since 0.8 (`TraceEvent.formatVersion`), absent before. Bump it with any breaking change to this contract.
- `phase`: `preflight`, `sync`, `clear`, `execute`, `pull`
- `argv`: `[string]`, on command events
- `exitCode`: int
- `durationMs`: int, on `phase_end` and `process_exit`
- `timestamp`: ISO-8601 string in UTC with milliseconds (`TraceEvent.timestampFormat`)
- `note`: `failed` (non-zero exit), `error` (the command could not be started, or `exec --json` could not confirm the project command's exit code), `ignored_due_to_project_command_failure` (pull failed after the project command failed), or the error text on `command_error`. On `process_exit`: `worker_busy` (another holder has the screen) or `lock_failed` (taking the screen lock failed), absent otherwise

Ordering:

- `phase_start` precedes the phase's command events.
- A phase command emits `command_start`, then `command_exit` or `command_error`. Preflight runs up to three: the connection, the worker's start command and the connection again.
- Every started phase emits `phase_end`.
- Each run emits exactly one `process_exit`.

## Style notes

- Use Swift Testing suites with descriptive names and backticked test functions.
- Assert rendered commands as argv arrays.
