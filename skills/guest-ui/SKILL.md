---
name: guest-ui
description: Drive a native macOS app in the VirtualBuddy test guest with the shared e2e ui CLI. Use for repeated desktop checks and interactive investigations.
---

Ask once whether to launch or use the VM when the desktop choice is open. A short manual host check is appropriate with the user's agreement. Follow an existing guest choice directly.

Run `e2e ui --help` and `e2e ui check` in the configured project. Use `e2e ui --env-file PATH ACTION` to select an existing VM config. If SSH fails, check the guest's current address and saved host identity. Ask about launching the VM when needed.

Run `e2e ui status` before starting. Recover your existing session or coordinate with its owner. Start with a guest bundle ID or registered app path and pass fixture arguments after `--`. XCTest launches the target, so choose disposable documents. Use `observe` to inspect the tree and window PNG, then `click`, `read`, `type` or `key`. Coordinate clicks use points from the window's top-left corner.

After a disconnect, inspect the last numbered receipt, then verify the visible or on-disk effect before sending more input. Stop the session to collect its log and xcresult under the configured host output directory. An ended runner can be collected with the same stop command.
