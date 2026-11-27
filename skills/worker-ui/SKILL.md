---
name: worker-ui
description: Drive a native macOS app on the e2e worker with the shared e2e ui CLI. Use for repeated desktop tests and interactive investigations.
---

Ask once whether to start or use the worker when the desktop choice is open. A short manual test on the host is appropriate with the user's agreement. Follow an existing choice of worker directly.

Run `e2e ui --help` and `e2e ui check` in the configured project. Use `e2e ui --env-file PATH ACTION` to select an existing env file. If SSH fails, verify the worker's current address and saved host identity. Ask about starting the worker when needed.

Run `e2e ui status` before starting to discover the active session ID. Recover your own session or coordinate with its owner. Start with a bundle ID or app bundle path on the worker and pass fixture arguments after `--`. XCTest launches the target, so choose disposable documents. Save the ID returned by start and prefix every session action with `e2e ui --session ID`. Use `observe --tree-only` to find identifiers, titles and labels without capturing a PNG. Use `observe` when you also need the window image. Select an element with `--id IDENTIFIER`, or with `--text VALUE`, which matches an element whose title or label is VALUE. Use `read` to retrieve one known value. Run `e2e ui click --help` for selector syntax. Coordinate clicks use points from the window's top-left corner.

Every request gets a number, `request` in the reply. Its receipt is the driver's answer; an error receipt means no input reached the app. If start disconnects, compare the ID it printed to stderr before connecting with the active ID from bare `e2e ui status`. Use `e2e ui --session ID status` after a disconnect: `outcome` is `answered` when the last request has a receipt and `unknown` when it has none. Verify the visible or on-disk effect of a request with no receipt before sending more input. Run `e2e ui --session ID stop` to end the session and collect its log and xcresult; the reply's `evidence` names the session archive in the session folder of the history (`E2E_HISTORY_DIR/sessions/<id>/`). An ended test runner can be collected with the same stop command. If a request remains unresolved and stop cannot finish, run `e2e ui --session ID abort` with the ID from start.
