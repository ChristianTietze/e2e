---
status: accepted
---

# The worker's start is a command on the host

A worker that is a VM takes up to 16 GB of the host's memory, so it is off when nobody uses it. Agents then met an unreachable worker and stopped to ask. `e2e` now runs one command, `E2E_WORKER_START`, when `exec`, `provision` or `ui start` cannot reach the worker, and connects once more. `e2e` knows nothing about VMs: the command starts the worker, waits until it is ready and gives up by itself.

Only the worker file can name the command, because it runs on the host and a cloned repository must not name one; anywhere else it is a config error. Its first word is an absolute path for the same reason: a relative one would run a file of the current project. The worker file describes one worker, so the command does not run for a run that `E2E_SSH_HOST` or `E2E_SSH_PORT` sends elsewhere.

This guards against a repository's files, not against a hostile environment: whoever sets `HOME` chooses the worker file, but whoever sets `PATH` already chooses the `ssh` that `e2e` runs.

## Considered Options

- **A script and an instruction for agents, nothing in `e2e`**: works, and tested the script first, but every agent has to know about it, and scripts that call `e2e` do not.
- **`e2e` starts the VM itself**: ties `e2e` to one VM app, and a worker may be a Mac on the desk.
- **`e2e` polls ssh after the command returns**: spares the script the wait, but only the script knows what ready means and how long a boot takes.

## Consequences

- Preflight can take as long as the command does, and the trace shows up to three commands in it.
- Commands that only look, such as `doctor`, `lock status` and `ui status`, never start a worker.
- A connection lost later in a run starts nothing.
