# Changelog

All notable changes to this project will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

### Added

- Added `--dry-run` / `-n` for `e2e exec` to print each phase command without executing it.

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
