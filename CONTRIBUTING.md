# Contributing

This project prioritizes correctness of orchestration behavior and deterministic testing.

## Stack and architecture

- Language: Swift
- Runtime process execution: `swift-subprocess` (`Subprocess` module) via `ProcessRunner`
- CLI parsing: in-project parser in `CLI` for `exec`
  - `exec` options include `--verbose`, `--env-file`, `--timeout-ssh`, and `--no-clear-out`
- Config: `ConfigLoader` merges dotenv + env + option overrides
- Orchestration: `ExecCommand` coordinates the phase pipeline
- Command rendering: `SSHRsync` builds ssh/rsync argv deterministically
- Tracing: `TraceEvent` + `TraceSink` with JSONL file sink

Core source files:

- `Sources/e2e/CLI.swift`
- `Sources/e2e/Config.swift`
- `Sources/e2e/ConfigLoader.swift`
- `Sources/e2e/SSHRsync.swift`
- `Sources/e2e/ExecCommand.swift`
- `Sources/e2e/ProcessRunner.swift`
- `Sources/e2e/Trace.swift`

## Development workflow

Keep commits small and atomic.

Typical loop:

1. Write or update tests first (red)
2. Implement the smallest fix/feature (green)
3. Run `swift test --package-path .`
4. Commit only the verified files

## Testing strategy

The test stack is intentionally layered:

1. Unit tests
- Config parsing/defaults/precedence
- Command rendering and quoting
- Pipeline ordering and exit semantics
- Trace emission semantics

2. Compiled-binary end-to-end tests (fake commands)
- Build/run real `e2e` binary
- Replace `ssh` and `rsync` via `PATH` with fixture scripts
- Verify exit behavior + call order without requiring a real VM

3. Golden trace tests
- Assert stable JSONL event sequences for key flows (success/failure)
- Ignore volatile fields where needed (for example exact timestamps)

Important test files:

- `Tests/E2ETests/CommandRenderTests.swift`
- `Tests/E2EIntegrationTests/EndToEndHarness.swift`
- `Tests/E2EIntegrationTests/EndToEndTests.swift`
- `Tests/E2ETests/TraceTests.swift`
- `Tests/E2EIntegrationTests/TraceGoldenTests.swift`

## JSONL trace contract

A trace file is one JSON event per line.

Schema:

- `kind` (string)
  - `phase_start`
  - `phase_end`
  - `command_start`
  - `command_exit`
  - `command_error`
  - `process_exit`
- `phase` (nullable string)
  - `preflight`
  - `sync_host_to_guest`
  - `clear_guest_out`
  - `guest_exec`
  - `pull_guest_to_host`
- `argv` (nullable `[string]`)
- `exitCode` (nullable int)
- `timestamp` (ISO-8601 string)
- `note` (nullable string)

Behavioral expectations:

- `phase_start` precedes phase command events
- phase command emits `command_start`, then one of:
  - `command_exit` (normal)
  - `command_error` (runner throw)
- every started phase emits `phase_end`
- each run emits exactly one `process_exit`

## Fixture scripts (E2E tests)

`Tests/E2EIntegrationTests/Fixtures/fake-bin/ssh` and `rsync`:

- log invocations to `FAKE_CALLS_FILE` JSONL
- infer phase from argv shape
- can be forced to fail via:
  - `FAKE_FAIL_PHASE`
  - `FAKE_FAIL_CODE`

These scripts allow deterministic E2E coverage in CI without VM dependencies.

## Style notes

- Use Swift Testing suites with descriptive names and backticked test functions.
- Keep command rendering deterministic (array-based argv assertions).
- Do not let tracing failures affect command behavior.
