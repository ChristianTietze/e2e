---
status: accepted
---

# One screen lock per worker login

Several projects and agent sessions drive one worker, each from its own worker root. The worker root lock from [ADR 0002](0002-one-run-per-worker-host-out-as-staging.md) kept runs on one worker root apart, and the opt-in `E2E_LOCK_NAME` was meant to keep runs on different worker roots apart, but no project set it. So runs, `ui` sessions and work outside e2e (screen recordings, plain `ssh … open`) disturbed each other on the one screen of the worker login. We replace both locks with one screen lock per worker login that every run, every `ui` session and every `e2e lock hold` takes by default.

## Evidence

- 2026-12-09: two takes of a screen recording on the shared worker were ruined, once by another project's UI run and its crash dialog, once by TextEdit relaunching under a `ui` session from another session.
- None of the six projects configured for the worker (`.e2e.env`) set `E2E_LOCK_NAME`.
- One worker login has one console session, and `ui` already allowed one session per worker login; the screen is the resource they share, not a worker root.

## Considered Options

- **Keep `E2E_LOCK_NAME`, document a shared name**: depends on every project opting in; observed usage shows they do not.
- **Screen lock for `ui` only, worker root lock for runs**: lets a build-only run overlap a session, but a run cannot be known not to touch the screen, and the per-root lock is then fully covered by the screen lock whenever the run does.
- **One screen lock, taken by everything** (chosen): runs that only build wait for each other too; that costs throughput nobody has needed so far.

## Consequences

Work outside e2e takes turns only when wrapped in `e2e lock hold`. A `ui` session holds the screen on the worker, not over a host connection, so a vanished host keeps it until the session's idle timeout or an `abort`. Revisit when parallel builds on one worker login matter; an opt-out for runs that do not touch the screen is the first step then.
