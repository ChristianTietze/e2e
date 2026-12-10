# OSMates vs VirtualBuddy vs our e2e: research notes

- Last checked: 2026-12-10
- Latest OSMates release seen: 0.5.0 Beta, 10 December 2026 (GitHub tag `v0.5.0-beta.1`, published 2026-12-10T06:11:04Z)
- Latest VirtualBuddy release seen: stable 2.2.1, 2026-10-19 (tag `2.2.1`); prerelease 2.3 Beta 2, 2026-11-27 (tag `2.3-b2`); also a legacy "2.1 (326)" build, 2026-11-03 (tag `2.1-326`)

## How to update

Re-check these sources, in this order, and append what is new to the "Updates" log at the bottom (newest first, one dated entry per check). Do not rewrite the body unless a release invalidates a claim; then fix the claim and note the fix in the log.

1. OSMates changelog page, https://osmates.com/changelog: entries are newest first, headed `<version> Beta` and a date. Diff only versions above the "Latest OSMates release seen" in the header. The docs also serve Markdown (for example https://osmates.com/docs/index.md), which is easier to diff than the HTML.
2. OSMates GitHub releases: `gh release list -R osmates/osmates` or the Atom feed https://github.com/osmates/osmates/releases.atom. GitHub dates are UTC and can be a day before the changelog's date (see the release table).
3. OSMates pricing, https://osmates.com/pricing, and editions, https://osmates.com/docs/editions: Team "Comes with 1.0", so re-check prices at 1.0.
4. OSMates user reports: `gh issue list -R osmates/osmates --state all` and GitHub Discussions Q&A (https://github.com/osmates/osmates/discussions/categories/q-a); a web search for "OSMates" excluding osmates.com.
5. VirtualBuddy releases: `gh release list -R insidegui/VirtualBuddy` (issues are disabled on that repo; feedback lives in Discussions). Diff only tags above the "Latest VirtualBuddy release seen". Watch for 2.3 going stable, since `vbctl` exists only in the 2.3 betas.
6. Update the two "Latest … seen" lines and "Last checked" in the header, and re-rank the ideas only if a new release changes one of them.

## Premise check

We thought OSMates was "a paid solution for macOS VMs". That is only half right. It is [open source under the MIT License](https://osmates.com/) with a Free edition "[For anyone, for any use, at work too](https://osmates.com/pricing)", and a paid Pro tier. It also is not macOS-only: it runs "[Windows, Linux, and macOS virtual machines on your Mac, for you and your AI agents](https://osmates.com/)". It is very young: the GitHub repository was created on 2026-10-08, and all six releases are betas from December 2026 (GitHub API, `gh repo view osmates/osmates`). The project is by one developer: the TablePro terms name "[Ngo Quoc Dat, an individual developer based in Vietnam](https://tablepro.app/terms)", and the account behind OSMates is the TablePro Account ("[You buy it with a TablePro Account](https://osmates.com/pricing)").

## 1. What OSMates built

### Scope

A Mac app, a background service and a CLI that run VMs, built for people and for AI agents alike. Machines include Windows 11 for Arm, many Linux distributions, FreeBSD 15.1 and macOS ([Requirements](https://osmates.com/docs/requirements) lists "Every machine runs an Arm64 system" and the per-system defaults).

### Architecture and virtualization

- Two engines. "[The OSMates engine is a virtual machine monitor written in Swift on Apple's Hypervisor framework](https://osmates.com/docs/architecture)", running Windows, FreeBSD and Linux desktops. "[Apple Virtualization is the framework built into macOS. It runs macOS and Linux servers](https://osmates.com/docs/architecture)". So macOS guests, the part that matters to us, run on Apple's Virtualization.framework, the same as VirtualBuddy.
- No QEMU: "[OSMates doesn't run or include QEMU](https://osmates.com/docs/architecture)".
- Process model: a background service `osmatesd` that "[Keeps the library, jobs, networks, permissions, and the audit trail. Every client goes through it](https://osmates.com/docs/architecture)", one worker process per running machine, so "[quitting the app leaves machines running. A crash in a worker stops only its machine](https://osmates.com/docs/architecture)", and "[Every program on your Mac runs in your login session, with no root process](https://osmates.com/docs/architecture)".
- A guest agent `osmates-agent`, "[Runs programs and copies files inside a guest. It's written in Rust](https://osmates.com/docs/architecture)". It lets the host "[Run programs and copy files through the guest agent, without a network connection or an SSH key](https://osmates.com/changelog)" (0.1.0).
- Public APIs only: "[the engine calls only public, documented Apple APIs](https://osmates.com/docs/why-osmates)", with DXMT (Direct3D 11) as a named exception.

### Hosts and guests

- Host: "[You need macOS 26.4 or later on a Mac with Apple silicon](https://osmates.com/docs/requirements)". Unattended macOS setup and "[macOS for Xcode](https://osmates.com/docs/requirements)" need macOS 27 on the host.
- macOS guests: from "[Apple's newest restore image for your Mac, or from an IPSW file](https://osmates.com/docs/macos)". With macOS 27 on host and guest, "[OSMates sets up the account and the guest agent for you](https://osmates.com/docs/macos)", and "[The account signs in by itself](https://osmates.com/docs/macos)".
- Apple's limit still applies: "[Apple allows two running macOS machines, counting every app on your Mac](https://osmates.com/docs/macos)". That also counts VirtualBuddy's VMs on the same host.
- A macOS guest gets one display: "[A macOS machine has one display, the most Apple Virtualization gives it](https://osmates.com/docs/macos)".

### Snapshots, clones, templates

- Snapshots with or without memory: `osmates snapshot create dev --name clean --memory` / `osmates snapshot revert dev clean` ([Save and restore a machine](https://osmates.com/docs/snapshots)). They also take snapshots on their own, for example "[Before a machine first starts on a new OSMates version, it saves a `Before OSMates <version>` snapshot, or doesn't start](https://osmates.com/docs/snapshots)", and before an in-guest macOS update: "[OSMates first saves a `Before macOS <version>` snapshot, and installs nothing without it](https://osmates.com/docs/macos)".
- Clones: "[A clone takes almost no space until it writes](https://osmates.com/docs/clone)"; `--ephemeral` makes "[a clone that deletes itself when it stops](https://osmates.com/docs/clone)".
- One-shot runs: `osmates run dev --copy-in src:/srv/src -- make -C /srv/src test` "[clones `dev`, copies in `src`, and runs the command. Then it deletes the clone and exits with the command's status](https://osmates.com/docs/clone)".
- Templates: "[A template never starts, and its settings, snapshots, and disk don't change](https://osmates.com/docs/templates)". Templates can be pushed to and pulled from a registry ([Share templates through a registry](https://osmates.com/docs/registries)). Pushing needs Pro.

### Xcode testing (the closest feature to our use case)

- An Xcode template: `osmates vm create xcode --image macos-xcode --password-stdin --agree-to-xcode-license`. "[Creation installs macOS, copies Xcode in, downloads the Simulator, and makes `xcode` a template. Its account signs in by itself, so tests run with nobody at the machine](https://osmates.com/docs/macos-xcode)". It needs about 90 GB free and macOS 27 on the host.
- Each test run is a clean clone: "[Each run clones the template, copies your project in, runs the tests on the account's desktop, and deletes the clone](https://osmates.com/docs/macos-xcode)". Artifacts: "[The result bundle comes back to `./MyApp.xcresult`, also when a test fails](https://osmates.com/docs/macos-xcode)".
- Signing: "[A clone gets a new one, so an app signed with a provisioning profile for the template doesn't run in it](https://osmates.com/docs/macos-xcode)", hence `osmates vm clone xcode xcode-2 --keep-identifier`. Then "[Only one machine with an identifier runs at a time](https://osmates.com/docs/macos-xcode)".
- Updating Xcode: "[A template keeps the Xcode it copied. To use a newer Xcode, delete the template and make it again](https://osmates.com/docs/macos-xcode)".

### CI integration and test matrix

- GitHub Actions and GitLab: "[GitHub Actions and GitLab CI jobs run in fresh clones of a Linux, Windows, or macOS template, one clone per job](https://osmates.com/docs/ci-runners)". GitLab uses the `custom` executor, calling `osmates runner gitlab config|prepare|run|cleanup`. Limits: "[Your Mac runs two macOS clones at once, across every pool and job](https://osmates.com/docs/ci-runners)".
- Test matrix (Pro): "[Test one script on several systems at once, each in a throwaway clone, and get a JUnit report](https://osmates.com/docs/matrix)". The report folder holds `junit.xml`, per-machine `stdout.txt`/`stderr.txt` and `artifacts/`. Ctrl-C: "[Each clone is deleted before the command ends … The report is still written, and the command exits 130](https://osmates.com/docs/matrix)".

### CLI, JSON API, SDKs, MCP

- CLI: `osmates vm exec dev -- uname -a`, with `--desktop` "[to run it as the user signed in at the screen](https://osmates.com/docs/cli)", and detached jobs (`--detach`, `osmates job status <job> --wait`, `osmates job output <job> --follow`).
- Screen automation from the CLI: `osmates vm screenshot` prints a frame identifier, and `osmates vm click dev 250 150 --frame <frame>`. "[The frame stops a click from landing after the display changed or the machine restarted](https://osmates.com/docs/cli)". Element-level: `osmates vm elements dev --mode interactive` and `osmates vm act dev <reference> set-value "hello"`. Waiting: `osmates vm wait dev --until stable`.
- A machine-readable contract: "[Scripts can rely on four things from `osmates`: `--json` output, exit statuses, error objects, and the published schemas](https://osmates.com/docs/api)". Exit `75` means "[The same command may work later](https://osmates.com/docs/api)". `vm exec --json` "[exits 0 once the program ends, and the program's status is in `exitCode`](https://osmates.com/docs/api)". With `--json`, "[The last line of standard error is an `error` object](https://osmates.com/docs/api)" with `code`, `kind` (`failed`, `temporary`, `wrongInput`), `message` and `actions`. "[Each action has a `purpose` and a `destructive` flag, and either a `command` with `<placeholders>` or a `url`](https://osmates.com/docs/api)". Schemas use "[JSON Schema 2020-12](https://osmates.com/docs/api)", with a stated SemVer promise from 1.0.0.
- MCP: an MCP server with "[45 tools](https://osmates.com/docs/mcp)" in profiles `read-only` (14 tools), `operator` (38), and full ([MCP tools](https://osmates.com/docs/mcp)). Input results are "[`verified` | The screen changed](https://osmates.com/docs/agent-tools)", "[`unverified` | The input arrived, but the screen didn't change within a second](https://osmates.com/docs/agent-tools)", or `failed`. On macOS, controls are read through "[the macOS accessibility API](https://osmates.com/docs/why-osmates)", and you "[allow OSMates Agent](https://osmates.com/docs/agent-tools)" once in the guest.
- An agent CLI with its own instructions: `osmates agent` "[drives machines with the same tools as MCP](https://osmates.com/docs/agent-cli)", and agents are told: "[Exit 75 means wait and retry the same command](https://osmates.com/docs/agent-cli)". `osmates mcp` "[serves the OSMates skill through MCP's skills extension, so a client that supports it gets the skill from the server, current with each update](https://osmates.com/changelog)" (0.4.0).

### Headless and unattended operation

- "[Add `--no-window` to start without a window, where screenshots and input still work](https://osmates.com/docs/power)".
- Power settings: `--keep-awake`, `--start-at-login`, and `--watchdog`, which "[Restarts the machine when the guest agent doesn't answer for 3 minutes](https://osmates.com/docs/power)". The watchdog needs Pro.
- Screens stay usable: in an agent sandbox, "[Windows and macOS sandboxes are muted, and keep the screen on and unlocked while idle](https://osmates.com/docs/agent-sandbox)", and "[The guest's sleep, screen saver, and screen lock are turned off when its guest agent connects](https://osmates.com/docs/agent-sandbox)". For a locked macOS screen: "[run `osmates vm sign-in mac --locked`](https://osmates.com/docs/macos)".
- Exclusive control: "[One agent session drives a machine at a time](https://osmates.com/docs/agent-control)". A person can take over (`osmates vm control dev --pause|--resume|--end`), and "[An agent's first change takes a snapshot of the machine's disks](https://osmates.com/docs/agent-control)", so `osmates vm undo-session dev` can roll the session back.
- Evidence: an audit trail ("[Each record has the agent, tool, machine, and result](https://osmates.com/docs/agent-history)"), and optional recordings that keep "[the agent's screenshots and accessibility trees, and the screen after each step](https://osmates.com/docs/agent-history)". Recording export and trajectories need Pro.

### Known macOS-guest gaps (vendor-documented)

- "[In a macOS 27 machine with fewer than 4 CPUs, Safari and apps that show web pages draw nothing](https://osmates.com/docs/known-issues)" (a WebKit bug; workaround: 4 or more CPUs).
- "[An update inside a machine to macOS 14.8.9, 15.8, 15.8.1, or 26.7.x can break it](https://osmates.com/docs/known-issues)".
- "[After a macOS machine resumes from saved memory, its process on your Mac is reported to grow past the machine's memory](https://osmates.com/docs/known-issues)".
- "[macOS 26 and 27 machines are reported to get no push notifications (APNs)](https://osmates.com/docs/known-issues)".
- On Apple Virtualization shared folders, "[a file deleted or moved away at the top of a shared folder doesn't notify guest file watchers](https://osmates.com/docs/known-issues)".

## 2. Pricing and licensing (OSMates)

- Free: "[$0](https://osmates.com/pricing)", "[Any number of machines, up to 2 of them macOS](https://osmates.com/pricing)", plus CLI, MCP, templates and CI runners.
- Pro early access: "[$49 once, per person](https://osmates.com/pricing)", "[For one person, on up to 3 of your Macs](https://osmates.com/pricing)". It adds credentials kept out of machines, recording export, agent trajectories, the test matrix, template push, watchdog restarts and unattended updates. It covers "[Every beta between now and 1.0](https://osmates.com/pricing)" and "[A year of updates from the day 1.0 comes out](https://osmates.com/pricing)", "[Then $49 a year if you want more](https://osmates.com/pricing)".
- Team: "[$79 a seat, a year](https://osmates.com/pricing)", "[from 3 seats](https://osmates.com/pricing)", and it "[Comes with 1.0](https://osmates.com/pricing)".
- Prices are "[US dollars, plus VAT or sales tax at checkout where it applies. Full refund within 14 days](https://osmates.com/pricing)".
- License: "[Yes, under the MIT License, Pro's features included. Only the account sign-in comes from a private package that the official app carries, so a build from source runs as Free from 1.0](https://osmates.com/pricing)". A Pro release falls back to Free outside your update year: "[After your last year ends | Free](https://osmates.com/docs/editions)".
- Beta storage caveat: "[A beta can change how machines are stored. When one does, you'll have to make some machines again before 1.0](https://osmates.com/pricing)".
- History: in 0.1.0, "[Pro adds more than two machines at once, credentials, agent sandboxes, making templates, CI runners and a test matrix](https://osmates.com/changelog)". Since 0.3.0, "[OSMates Free is for any use, work included](https://osmates.com/changelog)", and templates and CI runners moved to Free.

VirtualBuddy, for comparison: "[VirtualBuddy is free and open-source](https://github.com/insidegui/VirtualBuddy)", under the BSD 2-Clause license (GitHub API), with optional payment via Gumroad or GitHub Sponsors.

## 3. Release history

### OSMates

Source of truth: the changelog page https://osmates.com/changelog, and GitHub releases https://github.com/osmates/osmates/releases (Atom: https://github.com/osmates/osmates/releases.atom). Every release so far is a GitHub "Pre-release".

| Version | Changelog date | GitHub tag, published (UTC) | Headline |
|---|---|---|---|
| 0.5.0 | 10 Dec 2026 | `v0.5.0-beta.1`, 2026-12-10T06:11 | "[Windows machines with 3D on can suspend and keep their memory in snapshots again, and Wayland desktops on Apple Virtualization can be viewed from another Mac or a browser](https://osmates.com/changelog)" |
| 0.4.0 | 9 Dec 2026 | `v0.4.0-beta.1`, 2026-12-08T19:36 | "[Windows machines draw Direct3D 11 and Vulkan on your Mac's GPU](https://osmates.com/changelog)"; `osmates vm isolate`; signed build attestations |
| 0.3.1 | 7 Dec 2026 | `v0.3.1-beta.1`, 2026-12-06T19:51 | "[two security fixes](https://osmates.com/changelog)", update notifications |
| 0.3.0 | 6 Dec 2026 | `v0.3.0-beta.1`, 2026-12-06T08:59 | Welcome window, Ubuntu 26.04 Desktop, Free for any use, "[The source of OSMates is public under the MIT license, on GitHub](https://osmates.com/changelog)" |
| 0.2.0 | 5 Dec 2026 | `v0.2.0-beta.1`, 2026-12-05T08:28 | "[Run OSMates on macOS 26.4 or later, not only macOS 27](https://osmates.com/changelog)"; Pro early access opens |
| 0.1.0 | 2 Dec 2026 | `v0.1.0-beta.1`, 2026-12-05T08:27 | "[The first beta of OSMates](https://osmates.com/changelog)" |

The 0.1.0 GitHub release is three days after its changelog date. It was published together with 0.2.0, which suggests the GitHub releases started when the source went public. The other one-day gaps match a UTC+7 author timezone. Six betas in nine days: expect fast churn and API breaks before 1.0 ("[Before 1.0.0, any release can change the API](https://osmates.com/docs/api)").

Changes relevant to us, by release:

- 0.1.0: guest-agent exec and copy, snapshots and clones, `--json` with "[exit statuses and published schemas](https://osmates.com/changelog)".
- 0.3.0: `osmates vm create --start`; macOS Recovery start; `vm start --recovery`.
- 0.4.0: `vm isolate`; refused network egress is now listed in `vm_exec` results; "[osmates vm compact waits for a machine that osmates vm stop is shutting down](https://osmates.com/changelog)"; typing at the Windows lock screen waits for a text box; and "[A macOS machine imported with fewer than 4 CPUs gets 4, since web pages stay blank in macOS 27 with fewer](https://osmates.com/changelog)".
- 0.5.0: "[A macOS machine that Apple Intelligence drafts in New Machine gets at least 4 CPUs](https://osmates.com/changelog)", plus help-text fixes for `vm set`.

### VirtualBuddy

Source: https://github.com/insidegui/VirtualBuddy/releases (`gh release list -R insidegui/VirtualBuddy`).

| Version | Published (UTC) | What changed |
|---|---|---|
| 2.3 Beta 2 (prerelease) | 2026-11-27 | Experimental Xcode run and debug in a VM; Service Tunnels; the new `vbctl` CLI ([release notes](https://github.com/insidegui/VirtualBuddy/releases/tag/2.3-b2)) |
| 2.3 Beta 1 (prerelease) | 2026-11-18 | Change shared folders and resolution while running; guest appearance; guest system info; "[Guest > Force Stop & Close](https://github.com/insidegui/VirtualBuddy/releases/tag/2.3-b1)" |
| 2.1 (326) | 2026-11-03 | Legacy build: "[This is probably not the version you're looking for!](https://github.com/insidegui/VirtualBuddy/releases/tag/2.1-326)". Fixes a guest app that could self-update past its guest OS |
| 2.2.1 (Latest) | 2026-10-19 | Fixes saving state when the library is on another volume ([release notes](https://github.com/insidegui/VirtualBuddy/releases/tag/2.2.1)) |
| 2.2 | 2026-10-13 | Save and Resume; skip Setup Assistant and USB passthrough on macOS 27; MDM restrictions; "[Addresses an issue that could cause APFS disk corruption in macOS virtual machines](https://github.com/insidegui/VirtualBuddy/releases/tag/2.2)" |

## 4. What users like and complain about

There is little independent evidence about OSMates yet: it went public about five days before this check.

### OSMates: vendor-claimed (first party)

- No testimonials on the site. The fetched home page has none.
- Self-description: "[Open source and free for any use](https://osmates.com/docs/why-osmates)", "[Public Apple APIs only](https://osmates.com/docs/why-osmates)", "[Remote access with no OSMates server](https://osmates.com/docs/why-osmates)".
- The vendor's launch post on X: "[Built in Swift, with a custom VMM for Windows and Linux — no QEMU](https://x.com/tableproapp/status/2129140365391515789)" (known from a search snippet; the post itself was not opened).

### OSMates: user-reported (GitHub)

The repository has only 3 issues in total, all closed (`gh issue list -R osmates/osmates --state all`). It had 422 stars and 31 forks on 2026-12-10. GitHub Discussions returned 0 discussions through the API.

- Issue #470 (macOS guest, official app 0.1.0, M5 host): "[In a macOS 27.2.1 guest, every WebKit view stays blank](https://github.com/osmates/osmates/issues/470)". The maintainer reproduced it the same day and traced it to WebKit at fewer than 4 CPUs. The reporter had set 2 CPUs himself and closed it with "[Thanks for the quick help and the known issues entry](https://github.com/osmates/osmates/issues/470)". This is relevant to us if a worker VM runs with fewer than 4 vCPUs and the app under test uses WebKit.
- Issue #417 (Windows creation on macOS 26.6.2) included the reporter's own root-cause analysis. The maintainer answered "[Thanks for the report and the diagnosis, it was exactly right. Fixed in main by #418](https://github.com/osmates/osmates/issues/417)", the same day.
- Issue #446 (Windows display black during an agent session, a source build of 0.1.0): the reporter retried on 0.3.0 and "[it does not happen here either](https://github.com/osmates/osmates/issues/446)".
- Pattern across the three: maintainer responses are fast and technical. So far, all reports come from a small set of early adopters.

### OSMates: independent coverage (third party, no hands-on usage stated)

- WindowsForum (2026-12-08, covers 0.4.0). It praised verified input: "[That is a sensible answer to the classic problem of agents blindly resending clicks](https://windowsforum.com/news/osmates-0-4-0-brings-windows-11-arm-vms-and-ai-agent-control-to-apple-silicon-macs.456023/)". It also warns: "[For production CI, wait for the beta label to come off and the known issues to shrink](https://windowsforum.com/news/osmates-0-4-0-brings-windows-11-arm-vms-and-ai-agent-control-to-apple-silicon-macs.456023/)", and admits "[I haven't benchmarked any of them](https://windowsforum.com/news/osmates-0-4-0-brings-windows-11-arm-vms-and-ai-agent-control-to-apple-silicon-macs.456023/)".
- Foro3D (2026-12-08, covers 0.3.0): "[its adoption in production environments requires evaluating the real state of the project and the pace at which those shortcomings are fixed](https://foro3d.com/en/2026/diciembre/osmates-ejecuta-windows-11-arm-en-mac-sin-qemu-y-anade-control-por-age.html)".
- Clement Mondary's blog (French, 2026-12-08, covers 0.2.0): "[Reste une idée simple et bien exécutée](https://mondary.design/2026/12/osmates-windows-linux-et-macos-en-machines-virtuelles-sur-votre-mac/)", and caveats that "[une mise à jour peut changer le format de stockage](https://mondary.design/2026/12/osmates-windows-linux-et-macos-en-machines-virtuelles-sur-votre-mac/)". The post does not say the author ran it. Its "[Le plan gratuit limite à deux machines allumées en même temps](https://mondary.design/2026/12/osmates-windows-linux-et-macos-en-machines-virtuelles-sur-votre-mac/)" was true for 0.2.0 but is outdated since 0.3.0.
- X, CyberSatoshi (2026-12-06), enthusiasm without usage detail: "[gives local agents a compartmentalized desktop instead of your real Mac](https://x.com/XBToshi/status/2129426864028696860)".
- Hacker News: no hits. An exact-match Algolia search for "osmates" returned 0 results.

### VirtualBuddy: user-reported (GitHub Discussions; issues are disabled)

- Snapshots: asked for in 2022. The maintainer answered "[There's no built-in support for it in Virtualization or VirtualBuddy … duplicate a VM, do a bunch of tests, delete duplicated VM when done](https://github.com/insidegui/VirtualBuddy/discussions/76)". An earlier save-state "snapshot" feature (1.5) "[resulted in the corruption of my VM](https://github.com/insidegui/VirtualBuddy/discussions/352)", per a user, and the maintainer said "[the Virtualization mechanism for save/restore still has some reliability issues](https://github.com/insidegui/VirtualBuddy/discussions/352)".
- CLI and CI: a user asked for "[A command line interface to start a VM and execute a command](https://github.com/insidegui/VirtualBuddy/discussions/18)". The maintainer's position: "[CI is not a focus of this project](https://github.com/insidegui/VirtualBuddy/discussions/18)" (2022), and on 2026-11-27, `vbctl` "[is still not meant as a CI tool or anything like that, but it might work for some use cases](https://github.com/insidegui/VirtualBuddy/discussions/18)".
- Headless: "[a lot of the VM lifecycle is directly tied to the app's UI](https://github.com/insidegui/VirtualBuddy/discussions/296)" (maintainer, 2024).
- Auto-start at login was requested in "[Allow VMs to start automatically](https://github.com/insidegui/VirtualBuddy/discussions/60)" (2022).

## 5. Three-way comparison

| Concern | OSMates | VirtualBuddy (our current host tool) | e2e (our layer) |
|---|---|---|---|
| macOS guest engine | Apple Virtualization | Apple Virtualization | none; the worker can be any Mac ([ADR 0001](../adr/0001-worker-not-guest.md)) |
| Host requirement | "[macOS 26.4 or later](https://osmates.com/docs/requirements)"; Xcode template needs 27 | "[macOS 14 Sonoma or later](https://github.com/insidegui/VirtualBuddy)" | any host with ssh and rsync |
| Concurrent macOS VMs | 2 (Apple) | 2 (Apple; 2.2 "[Improves the error message when you've reached the limit](https://github.com/insidegui/VirtualBuddy/releases/tag/2.2)") | n/a |
| Reset to a known state | snapshots, revert, ephemeral clones, templates | "[Duplicate](https://github.com/insidegui/VirtualBuddy)" (APFS clone) and save/resume; no snapshots | none; worker root persists, which the Xcode build cache relies on ([ADR 0002](../adr/0002-one-run-per-worker-host-out-as-staging.md)) |
| CLI | `osmates`, full lifecycle, `--json`, schemas | `vbctl`, 2.3 beta only: "[start and stop virtual machines, change display settings, manage shared folders and service tunnels, and check guest status](https://github.com/insidegui/VirtualBuddy/releases/tag/2.3-b2)" | `e2e exec/provision/ui`, JSONL trace |
| Running a command in the guest | guest agent `vm exec`, no SSH needed | none; SSH is our path | ssh + rsync |
| Unattended sign-in | macOS 27: "[The account signs in by itself](https://osmates.com/docs/macos)" | macOS 27: "[create the first user account automatically to skip Setup Assistant](https://github.com/insidegui/VirtualBuddy)" | requires a signed-in console user (`check()` in `Sources/e2e/UI/worker.py:30`) |
| Screen lock and sleep | turned off by the guest agent; `vm sign-in --locked` | no documented control | not checked |
| Headless | `--no-window` | no; lifecycle "[tied to the app's UI](https://github.com/insidegui/VirtualBuddy/discussions/296)" | n/a |
| Watchdog and autostart | `--watchdog` (Pro), `--start-at-login` | autostart requested ([#60](https://github.com/insidegui/VirtualBuddy/discussions/60)); no watchdog seen | lock heartbeat, freed after about 30 s |
| UI automation | screenshots plus frame IDs, AX elements, verified/unverified input | none | XCTest driver: click, drag, type, key, read, observe |
| Exclusive use | "[One agent session drives a machine at a time](https://osmates.com/docs/agent-control)"; macOS start queue `--queue` | none | worker-root lock plus `E2E_LOCK_NAME`/`E2E_LOCK_WAIT` |
| Evidence | audit trail, recordings, JUnit from matrix | none | run folders, session archives (requests, receipts) |
| CI | GitHub/GitLab runners in clones | "[not a focus](https://github.com/insidegui/VirtualBuddy/discussions/18)" | runs anywhere ssh does |
| Xcode | test template plus `--keep-identifier` for provisioning | 2.3 b2: debug from Xcode into the VM, "[register the virtual machine with your developer team using its Provisioning UDID](https://github.com/insidegui/VirtualBuddy/releases/tag/2.3-b2)" | `xcodebuild` parity check in `doctor` |
| Maturity | 0.x beta, six releases in nine days | 2.x stable, since 2022 | 0.10.0 |
| Price | Free; Pro $49 | Free | ours |

### Ranked ideas

Each idea names a kind: **[e2e code]** means changing our own code, **[VirtualBuddy feature]** means using something in VirtualBuddy we may not use yet, and **[switch to OSMates]** means moving the worker VM to OSMates.

1. **[e2e code] Give `exec`'s own outcome a machine-readable channel, separate from the project command's status.** Today README says exit `75` means a busy worker "only when stderr holds a line starting with `error: worker busy:`", and `130`/`143` only with `error: interrupted by` (`README.md:169`, `README.md:294`). OSMates solves the same ambiguity with `vm exec --json`, which "[exits 0 once the program ends, and the program's status is in `exitCode`](https://osmates.com/docs/api)", and with an `error` object whose `kind` is `temporary` for "run the command again later". Proposal: `e2e exec --json` prints one result object on stdout (`runFolder`, `phases`, `projectExitCode`, `error: {code: "workerBusy", kind: "temporary", holder…}`). Where: `Sources/e2e/ExecCommand.swift`, `Sources/e2e/Trace.swift`, README "Exit codes". Agents running `e2e` would stop grepping stderr.
2. **[e2e code] Put recovery `actions` in `ui` refusals and errors as data.** The two refusals in `README.md:259-260` carry the next command only in prose ("run e2e ui --session ID stop…"). OSMates errors list "[Steps that may fix it](https://osmates.com/docs/api)", each with "[a `purpose` and a `destructive` flag](https://osmates.com/docs/api)". `abort` is our destructive step. Proposal: `ui` refusals print a JSON error on stdout with `actions: [{command: "e2e ui --session X status", destructive: false}, {command: "… abort", destructive: true}]`. Where: `Sources/e2e/UI/worker.py`, `Sources/e2e/UI/client.py`, `Sources/e2e/UICommand.swift`.
3. **[e2e code] Check that the worker's screen is awake and unlocked in `ui check` and `doctor`.** Our `check()` only checks that the SSH user owns `/dev/console` (`Sources/e2e/UI/worker.py:30`). A locked or sleeping screen makes XCUITest fail in confusing ways. OSMates turns off "[sleep, screen saver, and screen lock](https://osmates.com/docs/agent-sandbox)" and offers `vm sign-in --locked`; VirtualBuddy offers neither (its CLI has no such command in the [vbctl reference](https://github.com/insidegui/VirtualBuddy/blob/main/Documentation/CommandLine.md)). Proposal: a `worker screen unlocked` check (for example `CGSessionCopyCurrentDictionary` lock state, `pmset -g` display sleep) with a hint naming the `pmset`/`defaults` settings to set once on the worker. Where: `worker.py` `check()`, `Sources/e2e/DoctorCommand.swift`.
4. **[VirtualBuddy feature, then e2e code] Reset the worker from a pristine copy instead of trusting a long-lived VM.** VirtualBuddy has no snapshots, but its maintainer's own workflow is "[duplicate a VM, do a bunch of tests, delete duplicated VM when done](https://github.com/insidegui/VirtualBuddy/discussions/76)", and on APFS "[the two copies initially share disk space](https://github.com/insidegui/VirtualBuddy)". With `vbctl` (2.3 beta) a script can `vbctl stop <vm> --wait` and `vbctl start <vm> --wait-for-guest`, but duplicating is not among its listed commands, so it stays a manual step (or a `cp -c` of the bundle; untested). On the e2e side, we could add an optional host-side hook run before preflight, for example `E2E_WORKER_RESET`, that shells out to `vbctl`, `osmates snapshot revert`, or anything else. That keeps [ADR 0001](../adr/0001-worker-not-guest.md)'s "a VM, a Mac on the desk, or a remote Mac" intact. Trade-off: ADR 0002 notes per-run fresh roots "cost a full sync and a cold Xcode build each time". A reset per session rather than per run fits better.
5. **[e2e code] Report whether an input changed anything.** OSMates' `input_actions` returns `verified` when "[The screen changed](https://osmates.com/docs/agent-tools)" and `unverified` when "[The input arrived, but the screen didn't change within a second](https://osmates.com/docs/agent-tools)". WindowsForum singled this out as the answer to "[agents blindly resending clicks](https://windowsforum.com/news/osmates-0-4-0-brings-windows-11-arm-vms-and-ai-agent-control-to-apple-silicon-macs.456023/)". Our receipts say whether input reached the app, but not whether the app reacted. Proposal: the driver compares an accessibility-tree digest before and after each `click`/`type`/`key`/`drag` and adds `changed: true|false` to the receipt. Where: `Sources/e2e/UI/WorkerDriver.swift`, receipts in `worker.py`, README `e2e ui` section.
6. **[e2e code] Guard point-based input against a stale picture.** `--point` and `drag` coordinates are "in points from the top-left of the first window" (`README.md:268`). If the window moved or another window became first between `observe` and the click, the click lands elsewhere. OSMates binds clicks to the screenshot they were read from: "[The frame stops a click from landing after the display changed or the machine restarted](https://osmates.com/docs/cli)". Proposal: `observe` returns a `frame` ID (window identity plus frame), and `click --point`/`drag` accept `--frame` and refuse when the window's frame differs. Where: `WorkerDriver.swift`, `UICommand.swift`.
7. **[e2e code] Write a manifest into each run folder.** OSMates' trajectory `entry.json` holds "[The task, whether it passed, and the size and SHA-256 of every file](https://osmates.com/docs/trajectories)", and its matrix writes `junit.xml`. Our run folder is only a copy of host out (`RunHistory.save`, `Sources/e2e/RunHistory.swift:26`), so the command, exit code, phase timings and e2e version are lost unless `E2E_TRACE_FILE` was set. Proposal: `run.json` with argv, project exit code, phases with `durationMs`, worker login, e2e version, and per-file SHA-256.
8. **[e2e code] Ship the agent skill from the binary.** OSMates serves its skill over MCP, "[current with each update](https://osmates.com/changelog)", and `osmates agent guide` prints instructions. Ours must be linked by hand and relinked on renames (`README.md:28`, `skills/worker-ui`). Proposal: `e2e ui guide` prints the skill text embedded in the installed version, so instructions never drift from the binary.
9. **[switch to OSMates] Consider OSMates as the worker substrate, keeping e2e on top. Revisit at 1.0, not now.** What it would give us: an Xcode template with auto-sign-in, snapshots, watchdog, keep-awake and start at login, headless start, and `ssh <name>` access, so e2e would run unchanged against it. Against it: beta storage changes ("[you'll have to make some machines again](https://osmates.com/pricing)"), the macOS 27 host needed for the Xcode template, a template that "[keeps the Xcode it copied](https://osmates.com/docs/macos-xcode)", the same two-macOS-VM limit, and third-party advice to "[wait for the beta label to come off](https://windowsforum.com/news/osmates-0-4-0-brings-windows-11-arm-vms-and-ai-agent-control-to-apple-silicon-macs.456023/)". A cheap trial: build one OSMates macOS worker beside the VirtualBuddy one and point a second env file at it. Both apps count against Apple's limit of two running macOS VMs.
10. **[VirtualBuddy feature] Use VirtualBuddy 2.3's Service Tunnels instead of networked SSH, once it is stable.** Tunnels "[forward TCP ports and Unix sockets even when the virtual machine's network adapter is turned off](https://github.com/insidegui/VirtualBuddy/releases/tag/2.3-b2)". A tunnel `host:2222 → guest:22` would give e2e a stable `E2E_SSH_HOST=127.0.0.1` / `E2E_SSH_PORT=2222` with no dependence on DHCP addresses, and works with the existing config keys. Caveat: tunnels "[require a connected, up-to-date copy of VirtualBuddyGuest](https://github.com/insidegui/VirtualBuddy/releases/tag/2.3-b2)" and need review on the host.

Parity, so no action: both OSMates and e2e use exit `75` for "try again later" ([api](https://osmates.com/docs/api) and `README.md:290`), both forward the program's exit status, and both end in-guest work on Ctrl-C and exit `130`. Our worker lock with heartbeat matches OSMates' "one session drives a machine at a time" rule. OSMates queues macOS starts (`--queue`) where we wait on a lock (`E2E_LOCK_WAIT`).

## What could not be verified

- Reddit: the JSON search endpoint refused and the lynx rung rendered an empty JS shell (`old.reddit.com` search showed only "Skip to main content"). No Reddit opinions are included.
- Mastodon: unauthenticated `mastodon.social/api/v2/search` returned no statuses, which does not prove there are none, since status search needs login there. Bluesky was not searched.
- X: only the CyberSatoshi post was read in full (through Kagi extract). The TablePro launch post is quoted from a search snippet. Replies were not read.
- Discord (`#osmates-feedback`, the beta forum) needs an account and was not read. That is where most beta feedback seems to go ("[Report a problem in the #osmates-feedback forum on Discord](https://osmates.com/changelog)").
- No hands-on test: none of the OSMates or `vbctl` commands above were run here. Claims about them are the vendors' documentation.
- OSMates GitHub Discussions: the GraphQL API returned `totalCount 0`, even though the Q&A category is linked from the docs. Either it is empty or the API did not show it.
- The app's update feed (appcast at `downloads.osmates.com`) is mentioned in the docs but was not fetched. Use the changelog and GitHub releases instead.
- VirtualBuddy discussions were searched by keyword through the GitHub search API, not read in full. Its issues are disabled.

## Updates

- 2026-12-10: initial research. OSMates 0.1.0 to 0.5.0; VirtualBuddy up to 2.2.1 stable and 2.3 Beta 2.
