---
name: guest-ui
description: Drive a native macOS app in the VirtualBuddy test guest with the shared e2e ui CLI. Use for repeated desktop checks and interactive investigations.
---

Ask once whether to launch or use the VM when the desktop choice is open. A short manual host check is appropriate with the user's agreement. Follow an existing guest choice directly.

Run `e2e ui --help` and `e2e ui check` in the configured project. Use `e2e ui --env-file PATH ACTION` to select an existing VM config. If SSH fails, check the guest's current address and saved host identity. Ask about launching the VM when needed.

Run `e2e ui status` before starting to discover the active session ID. Recover your own session or coordinate with its owner. Start with a guest bundle ID or app bundle path and pass fixture arguments after `--`. XCTest launches the target, so choose disposable documents. Save the ID returned by start and prefix every session action with `e2e ui --session ID`. Use `observe --tree-only` to find identifiers and labels without capturing a PNG. Use `observe` when you also need the window image. Use `read --id ID` to retrieve one known value. Run `e2e ui click --help` for selector syntax. Coordinate clicks use points from the window's top-left corner.

If start disconnects, compare the ID it printed to stderr before connecting with the active ID from bare `e2e ui status`. Use `e2e ui --session ID status` to inspect your last numbered receipt after a disconnect, then verify the visible or on-disk effect before sending more input. Run `e2e ui --session ID stop` to collect your session log and xcresult under the configured host output directory. An ended runner can be collected with the same stop command. If input remains unresolved and stop cannot finish, run `e2e ui --session ID abort` with the ID from start. Check the effect of an input with no receipt before repeating it.
