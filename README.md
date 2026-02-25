# e2e

`e2e` runs your existing test/build commands inside a macOS VM over SSH + rsync, so UI automation stays isolated from your host desktop.

## Why use this

- Keep host mouse/keyboard free while XCUITests run in the guest.
- Reuse your existing project commands (`make`, `xcodebuild`, scripts).
- Get deterministic orchestration: sync -> run -> pull artifacts.
- Capture machine-readable JSONL traces for debugging and regression tests.

## Current scope

Implemented command:

- `e2e exec [options] -- <command...>`
- `e2e init`
- `e2e provision --script <path> [--env-file <path>] [--timeout-ssh <seconds>]`
- `e2e doctor [--env-file <path>] [--timeout-ssh <seconds>]`

Examples:

```bash
e2e exec -- make smoke
e2e exec --no-clear-out --verbose -- make xctest
e2e exec --env-file .e2e.local --timeout-ssh 10 -- make smoke
```

## How it works

`e2e exec` runs this pipeline:

1. SSH preflight
2. rsync host -> guest
3. optional guest output clear
4. guest command execution
5. rsync guest -> host artifact pull

Exit code behavior:

- Success: `0`
- Usage errors: `2`
- Phase failures return the phase exit code (for example pull failure code)
- Guest command failures return guest command exit code

`e2e doctor` validates:

1. config loads and required keys parse
2. host tools exist (`ssh`, `rsync`, `xcodebuild`)
3. host `rsync` supports `--mkpath`
4. SSH connectivity to the configured guest
5. guest tools reachable over SSH (`rsync`, `xcodebuild`, `mise`)
6. host and guest `xcodebuild -version` outputs match exactly

## Configuration

Load order:

1. CLI flags
2. Process environment
3. `.e2e.env`

Required keys:

- `E2E_SSH_HOST`
- `E2E_SSH_USER`
- `E2E_HOST_ROOT`
- `E2E_GUEST_ROOT`
- `E2E_GUEST_OUT`
- `E2E_HOST_OUT`

Useful optional keys:

- `E2E_SSH_PORT` (default `22`)
- `E2E_SSH_OPTS` (default `-o BatchMode=yes -o StrictHostKeyChecking=accept-new`)
- `E2E_RSYNC_OPTS` (default `-az --delete --mkpath`)
- `E2E_RSYNC_EXCLUDES` (comma-separated inline excludes)
- `E2E_RSYNC_EXCLUDE_FILE` (path for `--exclude-from`; defaults to `e2e/excludes.rsync` if present)
- `E2E_CLEAR_GUEST_OUT` (default `1`)
- `E2E_TIMEOUT_SSH` (default `5`)
- `E2E_TRACE_FILE` (path to JSONL trace file)

## JSONL tracing

Set `E2E_TRACE_FILE` to capture structured events:

```bash
E2E_TRACE_FILE=.e2e-trace.jsonl e2e exec -- make smoke
```

Each line is a JSON object with this shape:

- `kind`: `phase_start | phase_end | command_start | command_exit | command_error | process_exit`
- `phase`: optional phase name (`preflight`, `sync_host_to_guest`, `clear_guest_out`, `guest_exec`, `pull_guest_to_host`)
- `argv`: optional command argv array
- `exitCode`: optional integer
- `durationMs`: optional integer duration in milliseconds (present for `phase_end` and `process_exit`)
- `timestamp`: ISO-8601 timestamp
- `note`: optional string

Example lines:

```json
{"kind":"phase_start","phase":"preflight","argv":null,"exitCode":null,"timestamp":"2026-02-24T23:24:00Z","note":null}
{"kind":"command_start","phase":"preflight","argv":["ssh","-p","22","runner@vm.local","echo ok"],"exitCode":null,"timestamp":"2026-02-24T23:24:00Z","note":null}
{"kind":"command_exit","phase":"preflight","argv":["ssh","-p","22","runner@vm.local","echo ok"],"exitCode":0,"timestamp":"2026-02-24T23:24:00Z","note":null}
{"kind":"process_exit","phase":null,"argv":null,"exitCode":0,"timestamp":"2026-02-24T23:24:01Z","note":null}
```

## Build and test

```bash
swift build
swift test --package-path .
```

## Releases

- See [`CHANGELOG.md`](CHANGELOG.md) for release notes.
- Current tags: `0.1.0`, `0.2.0`, `0.3.0`

## Status

This repo includes the core `exec` orchestration flow plus `init`, `provision`, and `doctor`, with layered test coverage (unit + fake-command E2E + golden trace tests).
