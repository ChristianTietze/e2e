# e2e CLI Implementation Specification

## 1. Purpose

Implement a project-agnostic CLI named `e2e` that executes arbitrary commands inside a VirtualBuddy macOS VM via SSH, with rsync-based source sync and artifact pullback.

Primary required primitive:

- `e2e exec -- <command...>`

Initial UX goal:

- Safe, repeatable XCUITest execution in guest macOS without host input capture.

## 2. Language and Runtime Decision

### 2.1 Default implementation choice

Use **Swift** for v1.

Rationale:

- Team preference and maintainability.
- Native support for Apple platforms.
- Good fit for command orchestration and structured errors.
- Ability to use modern subprocess primitives and Apple environment/config tooling.

### 2.2 Process execution approach

- Use the `Subprocess` package (`swiftlang/swift-subprocess`) for spawning processes, async output streaming, and termination handling.
- Use `swift-configuration` (`apple/swift-configuration`) for loading and merging env-style configuration (`.e2e.env` + process environment + overrides).
- Shell out to `ssh` and `rsync` binaries (no reimplementation of transport protocol).

### 2.3 Go fallback

Go is an acceptable fallback only if Swift toolchain constraints block delivery. This spec assumes Swift unless explicitly changed.

## 3. Scope

### 3.1 In scope (v1)

- `e2e exec [options] -- <command...>`
- Config resolution from `.e2e.env` and environment variables (via `swift-configuration`).
- SSH preflight check.
- Host→guest rsync.
- Optional guest output dir clear (enabled by default).
- Guest command execution in guest repo root.
- Guest→host artifact pull.
- Exit with guest command exit code.
- Minimal structured logging to stderr.

### 3.2 Recommended v1.1 commands

- `e2e init`
- `e2e doctor`

### 3.3 Out of scope

- `make`, `mise`, `xcodebuild` wrappers.
- VM creation/boot automation.
- Mutagen continuous sync.
- Multi-profile orchestration.

## 4. CLI Contract

## 4.1 Command synopsis

```bash
e2e exec [e2e-options] -- <command> [args...]
```

Rules:

- `--` is required to separate `e2e` options from guest command.
- Everything after `--` is opaque/pass-through.
- If no guest command is provided, return usage error (exit code 2).

### 4.2 Initial options for `exec`

- `--no-clear-out` overrides `E2E_CLEAR_GUEST_OUT=1`.
- `--verbose` enables debug command echo.
- `--env-file <path>` override dotenv path (default `.e2e.env`).
- `--timeout-ssh <seconds>` override preflight timeout.

(Additional options can be added later; keep v1 minimal.)

## 5. Configuration

### 5.1 Precedence (high → low)

1. CLI flags
2. Process environment
3. Project dotenv (`./.e2e.env`)
4. Global dotenv (`~/.config/e2e/defaults.env`) - optional, not required in first cut

### 5.2 Config implementation notes

- Primary parser/merger: `swift-configuration`.
- `.e2e.env` is treated as key/value input source; process env then overrides file values.
- CLI flags are applied as a final override layer.
- Unknown keys are ignored by default; malformed required keys produce a validation error.

### 5.3 Required keys

- `E2E_SSH_HOST`
- `E2E_SSH_USER`
- `E2E_HOST_ROOT`
- `E2E_GUEST_ROOT`
- `E2E_GUEST_OUT`
- `E2E_HOST_OUT`

### 5.4 Optional keys and defaults

- `E2E_SSH_PORT=22`
- `E2E_SSH_OPTS="-o BatchMode=yes -o StrictHostKeyChecking=accept-new"`
- `E2E_RSYNC_OPTS="-az --delete --mkpath"`
- `E2E_RSYNC_EXCLUDES=""` (comma-separated)
- `E2E_RSYNC_EXCLUDE_FILE="e2e/excludes.rsync"` if file exists, else empty
- `E2E_CLEAR_GUEST_OUT=1`
- `E2E_TIMEOUT_SSH=5`
- `E2E_LOG_DIR="./.e2e-logs"`
- `E2E_SAVE_LOG=0`
- `E2E_PRINT_COMMAND=0`

### 5.5 Path normalization

- Resolve relative host paths against current working directory at invocation time.
- Preserve guest paths as literal POSIX paths.

## 6. Runtime Behavior (`e2e exec`)

Execution pipeline (hard requirement order):

1. Load and validate config.
2. Preflight SSH connectivity.
3. Sync host repo to guest root.
4. Clear guest out directory (if enabled).
5. Execute guest command in guest root.
6. Pull artifacts guest out → host out.
7. Return guest exit code.

Notes:

- Step 6 runs even when step 5 fails, to maximize debug artifact collection.
- If step 5 exits non-zero and step 6 succeeds, final exit is guest command exit.
- If step 5 exits zero but step 6 fails, final exit is pull failure code.

### 6.1 Preflight check

Command pattern:

```bash
ssh -p "$E2E_SSH_PORT" -o "ConnectTimeout=$E2E_TIMEOUT_SSH" $E2E_SSH_OPTS "$E2E_SSH_USER@$E2E_SSH_HOST" "echo ok"
```

- Enforce timeout from `E2E_TIMEOUT_SSH`.
- Surface a one-line fix hint on failure.

### 6.2 Host→guest sync

Command pattern:

```bash
rsync $E2E_RSYNC_OPTS \
  [--exclude-from "$E2E_RSYNC_EXCLUDE_FILE"] \
  [--exclude "..."]... \
  -e "ssh -p $E2E_SSH_PORT -o ConnectTimeout=$E2E_TIMEOUT_SSH $E2E_SSH_OPTS" \
  "$E2E_HOST_ROOT/" "$E2E_SSH_USER@$E2E_SSH_HOST:$E2E_GUEST_ROOT/"
```

Requirements:

- Create guest root if absent (via rsync `--mkpath` or fallback ssh mkdir).
- Respect exclude file and comma excludes.

### 6.3 Clear guest output dir

When enabled:

```bash
ssh ... "rm -rf '$E2E_GUEST_OUT' && mkdir -p '$E2E_GUEST_OUT'"
```

### 6.4 Guest command execution

Command pattern:

```bash
ssh ... "cd '$E2E_GUEST_ROOT' && <opaque command...>"
```

Requirements:

- Stream stdout/stderr live to local stdout/stderr.
- Preserve exact exit code from remote command.
- Do not request host GUI interaction.

### 6.5 Artifact pull

Command pattern:

```bash
mkdir -p "$E2E_HOST_OUT"
rsync $E2E_RSYNC_OPTS \
  -e "ssh -p $E2E_SSH_PORT -o ConnectTimeout=$E2E_TIMEOUT_SSH $E2E_SSH_OPTS" \
  "$E2E_SSH_USER@$E2E_SSH_HOST:$E2E_GUEST_OUT/" "$E2E_HOST_OUT/"
```

## 7. Logging and Output

### 7.1 Console output format

Print concise phase markers to stderr:

- `[e2e] preflight`
- `[e2e] sync host->guest`
- `[e2e] clear guest out`
- `[e2e] exec guest command`
- `[e2e] pull artifacts`

### 7.2 Debug command echo

When enabled via env or flag:

- Print fully rendered `ssh`/`rsync` command arrays with redaction for sensitive tokens if any are introduced later.

### 7.3 Optional saved logs

If `E2E_SAVE_LOG=1`:

- Create `E2E_LOG_DIR`.
- Tee guest stdout/stderr to timestamped log file while preserving live stream.

## 8. Error Model

### 8.1 Exit codes

- `0` success.
- `2` CLI usage/config validation error.
- `3` preflight failure.
- `4` sync failure.
- `5` guest clear-out failure.
- `6` guest command failed (return guest code when possible; map only if unavailable).
- `7` artifact pull failure.
- `1` internal/unclassified error.

### 8.2 Error principles

- Fail fast before guest command for config/preflight/sync issues.
- Always attempt artifact pull after guest command attempt.
- Emit short actionable remediation hints.

## 9. Security and Safety

- Treat dotenv as untrusted input; validate required keys and normalize values.
- Avoid constructing unescaped shell strings where possible.
- Prefer argument-vector subprocess APIs.
- For remote composite commands requiring shell, quote defensively.
- Default SSH options should keep non-interactive behavior (`BatchMode=yes`).

## 10. Repository Layout (for this repo)

Planned initial structure:

```text
.
├── SPEC.md
├── Package.swift
├── Sources/
│   └── e2e/
│       ├── main.swift
│       ├── CLI.swift
│       ├── Config.swift
│       ├── ConfigLoader.swift
│       ├── ProcessRunner.swift
│       ├── SSHRsync.swift
│       └── ExecCommand.swift
└── Tests/
    └── E2ETests/
        ├── ConfigTests.swift
        ├── ConfigLoaderTests.swift
        └── CommandRenderTests.swift
```

### 10.1 Swift package dependencies (v1)

- `swift-argument-parser` for CLI command/flag parsing and shell completion generation.
- `swiftlang/swift-subprocess` (`Subprocess` module) for process orchestration.
- `apple/swift-configuration` for layered config parsing/merging.
- `Rainbow` for colored CLI status output (`doctor` checklists, phase markers).
- `swift-log` for structured diagnostics and verbose/debug logging.

### 10.2 UX integrations (v1)

- Enable shell completion output from `swift-argument-parser` for `zsh`/`bash`/`fish`.
- Add Fig autocomplete spec support as an optional integration for richer interactive completion UX.

## 11. Phased Delivery Plan

### Phase 1 (required)

- Scaffold Swift package and `e2e exec` command.
- Implement config load/merge/validate.
- Implement preflight, sync, clear, exec, pull pipeline.
- Implement streaming output and exit-code propagation.
- Add unit tests for config parsing and command rendering.

### Phase 2 (recommended)

- Add `e2e init`.
- Add `e2e doctor` required checks.
- Add richer diagnostics and fix hints.

### Phase 3 (optional)

- `e2e pull`, `e2e sync`, `e2e shell`.
- Artifact rotation (`latest` symlink + timestamp dirs).
- Profile support (`--profile`, multiple env files).

## 12. Acceptance Criteria

`e2e exec` is accepted when:

- It runs `e2e exec -- echo hi` in a configured VM and prints `hi`.
- It returns guest exit code for failing command (example: `false` -> non-zero).
- It always attempts artifact pull after command execution.
- It honors config precedence and defaults.
- It works with both exclude file and inline excludes.
- It does not interfere with host GUI input.

## 13. Open Decisions to Confirm Before Coding

- Whether global dotenv (`~/.config/e2e/defaults.env`) is in v1 or deferred.
- Final exit-code mapping policy for remote failures vs transport failures.
