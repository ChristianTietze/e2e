---
name: swift-orchestration-gate
description: Orchestrate Swift implementation work with specialized subagents and strict verification gates. Use when tasks should be split into implementer/reviewer/fixer roles, validated with `swift test`, and committed only after reviewer approval and green tests.
---

# Swift Orchestration Gate

## Overview

Use this skill to execute Swift feature work with low cognitive overhead in the lead agent: delegate implementation, delegate review, run a local `swift test` gate, and only then commit verified files in atomic commits.

## Workflow

1. Split work into small, independently testable tasks.
2. Spawn implementer subagents with explicit file ownership.
3. For each implementer output, spawn a separate reviewer subagent.
4. Run `swift test --package-path .` in the repo root.
5. If tests fail, spawn a fixer subagent scoped to failing files and repeat review + test.
6. Commit only verified files after tests are green.

## Subagent Roles

### Implementer

- Own only assigned files.
- Apply red/green TDD using Swift Testing (`@Suite`, backticked test names).
- Report changed files and test status.

### Reviewer

- Report findings first: bugs, regressions, spec mismatches.
- Include file and line references.
- If no findings, state "none".

### Fixer

- Address reviewer findings with smallest safe change.
- Keep ownership boundaries.
- Re-run tests (or explain why blocked).

## Commit Rules

- Use smallest possible atomic commits.
- Commit after each successful gate (tests green).
- Stage only reviewer-verified files.
- Do not mix unrelated changes.

## Standard Gate

Run:

```bash
swift test --package-path .
```

If sandbox blocks SwiftPM cache writes, rerun with approved permissions or controlled cache env vars and repeat the same gate.

## Output Contract

After each task, produce:

1. Reviewer verdict (findings or none)
2. `swift test` result
3. Commit hash + message (if green)
4. Remaining risks/next task
