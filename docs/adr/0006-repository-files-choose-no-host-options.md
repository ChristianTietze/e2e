---
status: accepted
---

# A repository's files choose no command or option on the host

`e2e exec` runs a project's commands on the worker, so a clone of somebody else's repository feels safe to run. But the clone can bring `e2e/project.env`, `e2e/local.env` and `.e2e.env`, and `E2E_SSH_OPTS` in one of the last two could name a `ProxyCommand` that runs on the host. We removed that key: `~/.ssh/config` holds the same options per hostname and outside any repository. `E2E_RSYNC_OPTS` stays, because rsync has no such file, but not in the files that `e2e` finds in a project. The worker login is checked, since a user name that starts with `-` would reach ssh as an option.

An env file named with `-e` may set rsync's options. Whoever names it has chosen it, and a repository's script that names its own already runs on the host.

## Considered Options

- **Refuse the keys only when Git tracks the file**: a downloaded archive has no Git, and the rule is hard to explain.
- **Allow a list of harmless options**: ssh and rsync have many, and new releases add more.

## Consequences

- Every ssh call gets `BatchMode=yes` and `StrictHostKeyChecking=accept-new`, which `~/.ssh/config` cannot override: a new worker's key is accepted once, a changed one refused.
- Open: `E2E_HOST_ROOT`, `E2E_HOST_OUT`, `E2E_HISTORY_DIR`, `E2E_TRACE_FILE` and `E2E_RSYNC_EXCLUDE_FILE` can still point outside the project, also from a repository's files. A pull then writes there, with `--delete`, and a sync uploads from there.
