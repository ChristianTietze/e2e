---
status: accepted
---

# Config split by owner, usages stamped with a version

One env file per project mixes three things with different owners: how to reach the worker (the developer's Mac), how the project uses `e2e` (the project) and local overrides (one clone). Because it holds the first and the last, it is gitignored, so nothing committed says which release of `e2e` a project's scripts and agent instructions were written for, and they go stale unnoticed. We split config into three files by owner and record that release as `E2E_VERSION` in the committed one, so `e2e` can say when a project's usages are behind.

| File | Owner | Holds |
|---|---|---|
| `~/.config/e2e/worker.env` | the host | ssh address, user, port and options |
| `e2e/project.env` | the project, committed | `E2E_VERSION`, `E2E_WORKER_ROOT`, exceptions from the defaults |
| `e2e/local.env` | one clone, gitignored | overrides; replaces `.e2e.env` |

Later rows override earlier ones; the environment and flags override all three. `-e`/`--env-file` names a file to use instead of `e2e/local.env`. The history moves to `e2e/history/`, also gitignored. Host out stays at `e2e-out/`.

## Evidence

The env files and scripts of the projects on the developer's machine, 2026-12-26:

- Every env file points at the same worker, some by hostname and some by IP address with a `HostKeyAlias`.
- One shared env file only describes the worker, but needs made-up worker paths to load, and its host root names one unrelated project, so by default the history of every project using it lands there.
- Worker out is `<worker root>/e2e-out` in every env file of a real project, and host out is `./e2e-out`.
- Three projects still have keys that 0.8 retired.
- The installed `e2e` was 0.10.0 while the linked `worker-ui` skill described 0.13.0.

## Considered Options

- **Version key in `.e2e.env`**: the file is gitignored, so each clone would give its own answer, and in an env file shared by several projects, updating one project would silence the notice for all of them.
- **Separate `e2e/version` file**: works, but adds a file only because no committed config exists.
- **Hidden `.e2e/` folder**: separates the tool's files from the project's own scripts in `e2e/`, but hides the committed config from people and from searches that skip hidden folders.
- **`e2e migrate` command**: a handful of projects exist, and following `e2e changelog` to migrate them tests the changelog itself.

## Consequences

- `e2e/project.env` is committed, so in a public project the worker root's path is public. Connection keys do not belong in it.
- The project's own scripts share `e2e/` and may run on the worker, so sync always excludes `e2e/local.env` and `e2e/history/`, never the whole folder.
- `.e2e.env` is still read, with a notice, until the known projects have moved; then the fallback goes.
- `E2E_VERSION` is only ever changed on request. Updating it automatically would silence the notice with the usages still stale.
- Named workers (#13) wait until a second worker is in use.
