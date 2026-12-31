# Using e2e

`e2e` runs a project's commands on a worker, a second Mac, and drives the worker's apps, so the host's desktop stays free. Run it in the project directory or below. `e2e --help` lists the commands, and `e2e exec -h`, `e2e ui -h` and so on give their options.

`e2e doctor` checks the setup, and `e2e config` shows every value and names the file, the environment or the default it came from. A new project needs `e2e init`, then `e2e config set -e e2e/project.env E2E_WORKER_ROOT PATH` with the directory on the worker that mirrors it, then `e2e doctor`. Run that `config set` in the project directory itself, because the path after `-e` is relative to the current directory. The ssh keys belong in `~/.config/e2e/worker.env` on the host, not in the project.

Ask once whether to start or use the worker when the desktop choice is open. A short manual test on the host is appropriate with the user's agreement. Follow an existing choice of worker directly. When the worker is off, `exec`, `provision` and `ui start` start it if the worker file names a start command, which `e2e config E2E_WORKER_START` shows; allow them some minutes then. Without one, ask about starting the worker. When the start fails, its message says why: do not work around it. If SSH fails although the worker runs, verify its current address and saved host identity.

## Running tests

`e2e exec -- CMD` syncs the host root to the worker root, runs CMD there, and pulls worker out (`e2e-out/` by default) back to host out, also when CMD fails. It exits with CMD's exit code. Leave in worker out whatever has to come back. Each argument after `--` is quoted on its own, so wrap shell syntax in `sh -c`. `e2e exec -n -- CMD` prints the commands of each phase without running them, `e2e exec --json -- CMD` prints one JSON result, and `e2e exec --no-clear-out -- CMD` keeps what worker out held. `e2e provision --script SCRIPT` runs a setup script from the host root on the worker.

### Leave nothing behind on the worker

CMD gets an empty folder on the worker as `TMPDIR`, which is deleted when CMD ends, also when it fails or is interrupted. Put everything temporary there: `mktemp -d "$TMPDIR/name.XXXXXX"`, since a plain `mktemp -d` and Swift's `temporaryDirectory` ignore `TMPDIR` on macOS, and `-derivedDataPath "$TMPDIR/DerivedData"` for an `xcodebuild` that needs no warm cache. For fast rebuilds on the worker, use one fixed Derived Data path in the worker root instead and exclude it from sync. What a later command needs, such as an app that CMD builds for `e2e ui start --app WORKER_PATH`, goes in the worker root without an exclude: the next run's sync deletes it. Never create folders next to the worker root: nobody deletes them, and the worker is shared. Delete what you copy there over plain ssh yourself.

`e2e exec --keep-tmp -- CMD` keeps the folder for a look until the next run of any project, and prints its path. When a run says that the worker's disk is nearly full, `e2e doctor` lists its largest folders; ask their owner before deleting any.

### Build on the host, test on the worker

Save this as `e2e/test.sh`, set `scheme`, add `e2e-build/` and `e2e-out/` to `.gitignore` and run `sh e2e/test.sh` on the host. It exits nonzero when a test fails, when the app crashes and when no test passed. It assumes the default host root and worker out. The host and the worker need the same Xcode, which `e2e doctor` checks. Do not pipe `xcodebuild` into a log filter: the pipeline would exit with the filter's code.

```sh
#!/bin/sh
# Builds the tests on the host and runs them on the worker.
set -eu
cd "$(dirname "$0")/.."
scheme=MyApp # add -project or -workspace to build-for-testing if xcodebuild needs it
products=e2e-build/tests.xctestproducts

if [ "${1-}" != --on-worker ]; then
    rm -rf "$products"
    xcodebuild build-for-testing -scheme "$scheme" -destination 'platform=macOS' -testProductsPath "$products"
    exec e2e exec -- sh e2e/test.sh --on-worker
fi

report=e2e-out/tests.xcresult
rm -rf "$report"
xcodebuild test-without-building -testProductsPath "$products" -destination 'platform=macOS' -resultBundlePath "$report" -derivedDataPath "$TMPDIR/DerivedData"
# xcodebuild also exits 0 when it ran no test.
passed=$(xcrun xcresulttool get test-results summary --path "$report" | plutil -extract passedTests raw -o - -)
[ "$passed" -gt 0 ] || { echo "error: no test passed" >&2; exit 1; }
```

## Driving the UI

`e2e ui` drives a native app on the worker's desktop through one session. Replies are JSON on stdout. Run `e2e ui --help` for the actions, `e2e ui click -h` for one action, and `e2e ui check` to verify that a session can start; its reply may have `warnings` about the worker's settings, for the person who runs the worker. To use another env file, put it before the action, as in `e2e ui --env-file PATH check`.

### Start

Run `e2e ui status` before starting to discover the active session ID. While the worker is unreachable, nobody can say whether a session exists; when the worker was off, there is none, and `start` starts the worker where a start command is set. Recover your own session or coordinate with its owner. Start with `e2e ui start --bundle-id ID` or `e2e ui start --app WORKER_PATH`, an app bundle on the worker, and pass fixture arguments after `--`, as in `e2e ui start --bundle-id ID -- ARGS...`. XCTest launches the target, so choose disposable documents. Set the session's timeout in seconds (default 1800) as in `e2e ui start --idle SECONDS --bundle-id ID`. Save the ID returned by start and give it to every session action.

Choose a fresh, nonempty, case-sensitive key for each new session and pass it as in `e2e ui start --request-id KEY --bundle-id ID`. If the SSH reply is lost, repeat `start` with the same key, worker login, launch flag and literal value, effective idle timeout, and app arguments after `--` in order. Omitted `--idle` is equivalent to `--idle 1800`. A matching retry waits for startup readiness if needed and returns the original ID even if the test runner has since ended or abort is in progress. Use `session` from the JSON reply on stdout. The ID printed to stderr before connecting is a candidate. If startup fails to reach readiness after the worker has published a session, follow the scoped `status` and `abort` commands in the diagnostic. The key stays with the session through any failed archive fetch. Once `stop` or `abort` saves the archive and releases the session, the same key can start a new session. If an unkeyed start disconnects, compare the ID it printed to stderr before connecting with the active ID from bare `e2e ui status`.

### Look and act

`e2e ui --session ID observe --tree-only` finds identifiers, titles and labels without capturing a PNG. `e2e ui --session ID observe` also captures the window; its reply names the PNG on the host in `screenshot`.

Select an element with `--id`, or with `--text`, which matches an element whose title or label is the text: `e2e ui --session ID click --id IDENTIFIER`, `e2e ui --session ID click --text TEXT`. `e2e ui --session ID read --id IDENTIFIER` retrieves one known value. `e2e ui --session ID click --secondary --text TEXT` opens a context menu; choose its item with `click --text`. An item the menu bar also has, such as Cut or Copy, matches twice; pick the context menu's one by the identifier the error lists for it in a window, with `click --id`. `e2e ui click --help` gives the selector syntax. Coordinate clicks, `e2e ui --session ID click --point X Y`, use points from the window's top-left corner, as does `e2e ui --session ID drag --from X Y --to X Y`. `e2e ui --session ID hover --id IDENTIFIER` moves the pointer without a click, for what an app shows under the pointer; it takes `--text TEXT` and `--point X Y` too, and `e2e ui --session ID hover --from X Y --to X Y --steps N` moves along a line, about 0.15 seconds per step. `e2e ui --session ID scroll --id IDENTIFIER --by DX DY` scrolls there, also with `--text TEXT` or `--point X Y`: `--by 0 -200` shows content 200 points further down. One request takes at most 10000 points each way.

Type with `e2e ui --session ID type TEXT`, press keys with `e2e ui --session ID key CHORD`, such as cmd+n, return or cmd+opt+down (`e2e ui key -h` lists the named keys), and restart the app with `e2e ui --session ID relaunch`.

Append `--screenshot` after the complete operands of `click`, `hover`, `scroll`, `drag`, `type` or `key`, as in `e2e ui --session ID key CHORD --screenshot`, to capture the app's first window after input. `type --screenshot` delivers that literal text; `type --screenshot --screenshot` also requests a PNG. The successful reply carries `ok`, `session` and `request` plus the absolute `screenshot` path in the session folder when capture and transfer succeed. If an older driver refuses the option, follow its `stop` or `abort` guidance and start a fresh session. An exit `0` reply with `screenshotError` confirms input delivery. Use `observe` to inspect the current window without repeating input. If capture is still in progress, retry `observe` once capture finishes or use the existing `abort` recovery if it stays stuck. If SSH disconnects before the reply, check scoped `status` and follow its delivery outcome before issuing more input.

### Errors and doubt

A driver reply with an `error` key is an error receipt and confirms no input reached the app. Other worker refusals print plain text on stderr with empty stdout. With `e2e ui --json-refusals --session ID status`, that is `--json-refusals` before the action, a supported refusal exits 1 with a `refusal` key on stdout and a code of `runner_ended` or `missing_receipt`. It identifies the affected request and says whether this invocation `submitted` it. Run command entries as `argv` arrays from `cwd` with the original config environment.

After a disconnect or a structured refusal, use a fresh `e2e ui --session ID status` for the same session and request. Its `outcome` is `answered` when the last request has a receipt, `unknown` when it has none, and absent before the first request. Its `failure`, when present, is the XCTest failure that ended the test runner: "not hittable" means that the pointer could not reach the element, for example because it lies outside the screen. Discard stale cleanup guidance if status fails or reports a different session or request. A newer request number cannot settle an earlier request. A late successful receipt settles the request. A late error receipt restores the retry guarantee.

For an unresolved request, first inspect the worker desktop or the app's saved state to verify its effect. Use destructive `abort` (`e2e ui --session ID abort`) only after inspection and an explicit caller choice, with fresh status showing the same request is still unknown and the test runner is alive. Use `stop` after the test runner ends and fresh status shows the same request, with inspection first if the request remains unresolved. That `stop` collects evidence and releases the session. Both leave the app running unless you add `--quit`, which loses its unsaved changes. Make a separate caller decision before replaying any request.

Run `e2e ui --session ID stop --quit` when you finish a live session with no unresolved requests. It force-quits the app, ends the session and collects evidence. The app's unsaved changes are lost; leave out `--quit` to keep the app running, for example when a person takes over. Otherwise quit it, because leftover apps get in the way of the next run on the shared worker. A reply with `quitError` exits 0 and means that the session ended but the app may still be running; quit the app another way. The reply's `evidence` names the session archive.

## Where results are kept

Host out, `e2e-out/` by default, is staging: each pull makes it a copy of worker out. Nothing is kept there. Every run that gets past pull copies it into its own run folder in the history, `E2E_HISTORY_DIR/runs/<UTC start>-<id>/`, and prints the path on stderr. A session's screenshots and session archive go to `E2E_HISTORY_DIR/sessions/<session ID>/`. The history is `e2e/history/` in a project, nothing in it is overwritten, and `e2e config E2E_HISTORY_DIR` names it.

## Sharing the screen

One worker login has one screen. Every run, `ui` session and hold takes the screen lock, so they take turns, builds included. A run or `ui start` that finds it held fails with `error: worker busy:` on stderr and exit `75`; retry when the holder ends, and only on that line, because a project command can exit `75` itself. `e2e lock status` shows the holder. `e2e config set E2E_LOCK_WAIT VALUE` sets the seconds a run or hold waits instead of failing; keep it below any timeout on your command, or run `e2e` in the background. For work outside e2e that uses the worker's screen, such as a recording, hold it with `e2e lock hold --reason TEXT -- CMD`, where CMD runs on the host. A `ui` session holds the screen until its test runner ends, so stop it when you are done.

## Upgrading

`e2e` says on stderr when a project's usages, its scripts and agent instructions, were last checked against an older release. Then run `e2e changelog`, which prints what changed since, update the project's usages to match, and run `e2e changelog --done` to record the installed release in `e2e/project.env`. Do not run `--done` before the usages match. `e2e changelog --since X.Y.Z` prints the releases after another one.
