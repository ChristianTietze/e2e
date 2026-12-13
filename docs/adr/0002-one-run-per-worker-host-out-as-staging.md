---
status: accepted
---

# One run per worker root, host out as staging

Pull mirrors worker out into host out with `--delete`, so anything else stored in host out, such as `ui` session archives, is lost on the next pull. We keep host out a mirror and treat it as staging: each run's pull overwrites it, and a separate step assembles the result into a run folder, while each `ui` session writes its screenshots and archive straight into its own session folder. A worker root takes one run at a time and a second concurrent run fails fast, enforced by a lock on the worker rather than by documentation.

## Evidence

Agent transcripts on the developer's machine (Claude Code and Codex, through 2026-11-26), parsed for `e2e` tool calls with their start and end times:

- 157 tool calls (128 Codex, 29 Claude), about 230 `e2e` commands, nearly all `ui` (status, observe, stop, check, abort, key, type, click); 12 `exec` and 3 `provision`, almost all while developing `e2e` itself.
- 18 of 23 sessions used only `ui`; all real-project use came from one downstream project.
- No overlapping `exec` runs and no `exec` overlapping a `ui` session. Batched "parallel" calls were read-only (`ui --help` next to `ui check` or `ui status`).
- One real overlap: two agents (Codex `ui observe`, Claude `ui status`) hit the same session at once, which the existing worker-side `ui` lock serialized.

## Considered Options

- **Drop `--delete` from pull**: keeps `ui` archives alive, but stale artifacts from earlier runs mix with fresh ones and host out stops being trustworthy.
- **Separate worker out and staging per run to allow parallel runs**: removes the sharing, but the worker root stays shared and per-run worker roots cost a full sync and a cold Xcode build each time; nothing in observed usage needs parallel runs.
- **Clean between runs**: only correct if runs never overlap, which is exactly what the lock guarantees; without it, a clean destroys the other run's files.

## Consequences

Revisit the lock if parallel runs against one worker show up in usage; separating worker out and staging per run is the first step then.

The worker root lock was replaced by one screen lock per worker login; see [ADR 0003](0003-one-screen-lock-per-worker-login.md).
