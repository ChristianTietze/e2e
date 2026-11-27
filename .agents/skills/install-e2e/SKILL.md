---
name: install-e2e
description: Install or update the host e2e CLI from this checkout when the user wants the current version available on PATH.
---

Run `./scripts/install-local` from the e2e repository root. It builds the release executable and installs it together with the XCTest driver that runs on the worker. An `Already current` result also indicates success.

Verify that `command -v e2e` resolves to `$HOME/.local/bin/e2e` and that `e2e ui observe --help` lists `--tree-only`. If a different executable wins, use `type -a e2e` to identify it and report the PATH ordering.
