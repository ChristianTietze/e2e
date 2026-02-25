---
name: create-release
description: "Run project release preparation and tagging for this Swift package. Use when the user asks to cut a release, create a tag, or prepare a SemVer version; run all tests, verify release readiness against SPEC.md, ensure the repo is on main, and create a non-`v` SemVer tag. Accept optional explicit version input (for example: `create-release 1.2.3`), otherwise ask whether to bump patch or minor."
---

# Create Release

## Overview

Use this skill to perform a release gate and tag flow for this repository. The flow is: verify branch and cleanliness, run tests, check spec/readme alignment, resolve version, and create a SemVer tag without the `v` prefix.

## Inputs

- Optional explicit version argument (example: `create-release 1.2.3`).
- If no explicit version is provided, ask the user whether to create a patch or minor release.

## Workflow

1. Confirm git branch is `main`.
2. Confirm worktree is clean.
3. Run all tests (`swift test --package-path .`).
4. Verify release readiness against `SPEC.md` and user-facing docs (`README.md`, `CONTRIBUTING.md`).
5. Resolve target SemVer version:
   - If explicit version provided, validate it.
   - If not provided, compute candidate next patch/minor and ask user which to use.
6. Ensure tag does not already exist.
7. Create tag (no `v` prefix).
8. Report results and any follow-up actions.

## Required Checks

### Branch and repo state

Run:

```bash
git branch --show-current
git status --porcelain
```

Rules:

- If branch is not `main`, stop and ask user whether to switch.
- If worktree is dirty, stop and ask user to confirm whether to proceed.

### Test gate

Run:

```bash
swift test --package-path .
```

Rules:

- If tests fail, do not tag.
- Summarize failures and ask for fix direction.

### Spec and doc gate

Check for obvious mismatches between implementation expectations and docs:

- `SPEC.md`
- `README.md`
- `CONTRIBUTING.md`

Rules:

- If mismatches are material, stop and present findings to the user before tagging.

## Version Resolution

Use `scripts/release_semver.py` to validate/suggest versions.

### Explicit version

If the user provides a version argument:

```bash
python3 .codex/skills/create-release/scripts/release_semver.py validate 1.2.3
```

Rules:

- Must be strict SemVer `MAJOR.MINOR.PATCH`.
- Must not start with `v`.
- Must not already exist as a tag.

### No explicit version

Run:

```bash
python3 .codex/skills/create-release/scripts/release_semver.py suggest
```

Then ask user to choose:

- patch: `<major>.<minor>.<patch+1>`
- minor: `<major>.<minor+1>.0`

If no prior SemVer tags exist, default base is `0.0.0`.

## Tagging

Create annotated tag:

```bash
git tag -a <version> -m "Release <version>"
```

Do not prefix with `v`.

Verify:

```bash
git tag --list | rg "^<version>$"
```

## Output Contract

Report:

1. Branch and cleanliness status
2. Test status
3. Spec/doc readiness findings (or "none")
4. Chosen version and why
5. Tag creation result
6. Suggested next step: `git push origin <version>`
