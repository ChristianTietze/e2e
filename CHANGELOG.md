# Changelog

All notable changes to this project will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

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

- Added the initial `e2e` CLI execution pipeline:
  preflight SSH, sync host-to-guest, optional guest output clear, guest command execution, and artifact pullback.
- Added JSONL trace emission and golden trace tests.
- Added end-to-end integration testing with fake `ssh`/`rsync` fixtures.
- Added user and contributor documentation (`README.md`, `CONTRIBUTING.md`).
- Added `--verbose` flag for command visibility.

### Changed

- Enforced SSH connect timeout behavior in command rendering and execution paths.
