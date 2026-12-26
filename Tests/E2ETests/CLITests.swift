import Foundation
import Testing
@testable import e2e

@Suite("CLI Parse", .serialized)
struct CLISuite {
    private let cli = CLI()

    @Test(arguments: [[], ["--help"], ["-h"], ["help"]] as [[String]])
    func `bare invocation and help flags show the banner`(arguments: [String]) throws {
        #expect(try cli.parse(arguments: ["e2e"] + arguments).isBanner)
    }

    @Test(arguments: [
        (["exec", "--help", "--", "echo"], "usage: e2e exec [options] -- <cmd...>"),
        (["exec", "-h"], "usage: e2e exec [options] -- <cmd...>"),
        (["doctor", "--help"], "usage: e2e doctor [options]"),
        (["config", "--help"], "usage: e2e config [options] [<key>]"),
        (["config", "set", "--help"], "usage: e2e config [options] [<key>]"),
        (["provision", "-h"], "usage: e2e provision [options] --script <path>"),
        (["init", "--help"], "usage: e2e init"),
        (["lock", "--help"], "usage: e2e lock status [options]"),
        (["lock", "hold", "-h", "--", "sleep", "1"], "usage: e2e lock status [options]"),
    ])
    func `a help flag shows that subcommand's usage`(arguments: [String], firstLine: String) throws {
        let text = try #require(try cli.parse(arguments: ["e2e"] + arguments).helpText)
        #expect(text.split(separator: "\n").first.map(String.init) == firstLine)
    }

    @Test(arguments: [
        [], ["help"],
        ["init", "--help"], ["init", "-h"],
        ["doctor", "--help"], ["config", "--help"], ["config", "set", "--help"],
        ["exec", "--help"], ["provision", "-h"], ["lock", "--help"],
        ["ui", "--help"], ["ui", "-h"],
        ["ui", "check", "--help"], ["ui", "start", "--help"], ["ui", "status", "--help"],
        ["ui", "observe", "--help"], ["ui", "click", "--help"], ["ui", "read", "--help"],
        ["ui", "type", "--help"], ["ui", "key", "--help"], ["ui", "relaunch", "--help"],
        ["ui", "stop", "--help"], ["ui", "abort", "-h"],
    ] as [[String]])
    func `every subcommand answers help with exit zero`(arguments: [String]) async {
        let exitCode = await cli.run(arguments: ["e2e"] + arguments)
        #expect(exitCode == 0)
    }

    @Test(arguments: [
        (["status"], LockCommand.Action.status),
        (["hold"], .hold(reason: nil, command: [])),
        (["hold", "--reason", "demo video", "--", "screencapture", "-v", "--reason"],
         .hold(reason: "demo video", command: ["screencapture", "-v", "--reason"])),
    ])
    func `lock parses status and hold with its reason and command`(arguments: [String], action: LockCommand.Action) throws {
        guard case let .lock(invocation) = try cli.parse(arguments: ["e2e", "lock"] + arguments) else {
            Issue.record("not a lock command")
            return
        }
        #expect(invocation.action == action)
    }

    @Test(arguments: [
        ([], "lock expects 'status' or 'hold'"),
        (["release"], "lock expects 'status' or 'hold'"),
        (["status", "--reason", "x"], "unknown lock status option '--reason'"),
        (["status", "--", "true"], "lock status does not run a command"),
        (["hold", "--"], "missing command after '--'"),
        (["hold", "--reason"], "missing value for --reason"),
        (["hold", "--reason", "two\nlines"], "--reason must be one nonempty line"),
    ])
    func `lock refuses malformed arguments`(arguments: [String], message: String) {
        #expect(throws: CLI.UsageError.self) { try cli.parse(arguments: ["e2e", "lock"] + arguments) }
        do {
            _ = try cli.parse(arguments: ["e2e", "lock"] + arguments)
        } catch let error as CLI.UsageError {
            #expect(error.message == message)
        } catch {
            Issue.record("unexpected \(error)")
        }
    }

    @Test(arguments: [
        ("free\n", "screen: free"),
        ("held\nhold for demo since 2026-12-13T10:00:00.000Z from host mac\n", "screen: held by hold for demo since 2026-12-13T10:00:00.000Z from host mac"),
        ("held\n", "screen: held"),
    ])
    func `lock status names the screen's holder`(output: String, line: String) {
        #expect(LockCommand.statusLine(output) == line)
    }

    @Test(arguments: [
        ([], CLI.ExecOptions()),
        (["--no-clear-out"], CLI.ExecOptions(noClearOut: true)),
        (["--verbose"], CLI.ExecOptions(printCommand: true)),
        (["-v"], CLI.ExecOptions(printCommand: true)),
        (["-p"], CLI.ExecOptions(printCommand: true)),
        (["--print-command"], CLI.ExecOptions(printCommand: true)),
        (["--dry-run"], CLI.ExecOptions(mode: .dryRun)),
        (["-n"], CLI.ExecOptions(mode: .dryRun)),
        (["--json"], CLI.ExecOptions(mode: .json)),
        (["--env-file", ".custom.env"], CLI.ExecOptions(envFile: ".custom.env")),
        (["-e", ".custom.env"], CLI.ExecOptions(envFile: ".custom.env")),
        (["--connect-timeout", "17"], CLI.ExecOptions(connectTimeout: WorkerConnection.ConnectTimeout(17))),
        (["-t", "17"], CLI.ExecOptions(connectTimeout: WorkerConnection.ConnectTimeout(17))),
        (["--no-clear-out", "-v", "-e", ".custom.env", "-t", "17"],
         CLI.ExecOptions(noClearOut: true, printCommand: true, envFile: ".custom.env", connectTimeout: WorkerConnection.ConnectTimeout(17))),
    ] as [([String], CLI.ExecOptions)])
    func `each exec option and alias sets its field`(flags: [String], options: CLI.ExecOptions) throws {
        let invocation = try #require(try cli.parse(arguments: ["e2e", "exec"] + flags + ["--", "swift", "test"]).exec)

        #expect(invocation.options == options)
        #expect(invocation.projectCommand == ["swift", "test"])
    }

    @Test(arguments: [
        ["--no-clear-out", "--verbose"],
        ["make", "--help"],
    ])
    func `everything after the separator is the project command`(projectCommand: [String]) throws {
        let invocation = try #require(try cli.parse(arguments: ["e2e", "exec", "--"] + projectCommand).exec)

        #expect(invocation.options == CLI.ExecOptions())
        #expect(invocation.projectCommand == projectCommand)
    }

    @Test(arguments: [
        ["--script", "e2e/setup.sh", "--env-file", ".custom.env", "--connect-timeout", "12"],
        ["-s", "e2e/setup.sh", "-e", ".custom.env", "-t", "12"],
    ])
    func `parses provision options`(arguments: [String]) throws {
        let invocation = try #require(try cli.parse(arguments: ["e2e", "provision"] + arguments).provision)

        #expect(invocation.scriptPath == "e2e/setup.sh")
        #expect(invocation.options == CLI.ProvisionOptions(envFile: ".custom.env", connectTimeout: WorkerConnection.ConnectTimeout(12)))
    }

    @Test(arguments: [
        ["--env-file", ".doctor.env", "--connect-timeout", "9"],
        ["-e", ".doctor.env", "-t", "9"],
    ])
    func `parses doctor options`(arguments: [String]) throws {
        let invocation = try #require(try cli.parse(arguments: ["e2e", "doctor"] + arguments).doctor)

        #expect(invocation.options == CLI.DoctorOptions(envFile: ".doctor.env", connectTimeout: WorkerConnection.ConnectTimeout(9)))
    }

    @Test(arguments: [
        ([], CLI.ConfigSubcommand.read(keyName: nil), nil),
        (["E2E_SSH_HOST"], .read(keyName: "E2E_SSH_HOST"), nil),
        (["--env-file", ".custom.env"], .read(keyName: nil), ".custom.env"),
        (["-e", ".custom.env", "E2E_SSH_HOST"], .read(keyName: "E2E_SSH_HOST"), ".custom.env"),
        (["set"], .setInteractive, nil),
        (["set", "E2E_SSH_HOST", "new.host"], .setKeyValue(key: "E2E_SSH_HOST", value: "new.host"), nil),
        (["set", "--env-file", ".custom.env", "E2E_SSH_HOST", "new.host"],
         .setKeyValue(key: "E2E_SSH_HOST", value: "new.host"), ".custom.env"),
        (["set", "-e", ".custom.env"], .setInteractive, ".custom.env"),
    ] as [([String], CLI.ConfigSubcommand, String?)])
    func `parses config and config set`(arguments: [String], subcommand: CLI.ConfigSubcommand, envFile: String?) throws {
        let invocation = try #require(try cli.parse(arguments: ["e2e", "config"] + arguments).config)

        #expect(invocation.subcommand == subcommand)
        #expect(invocation.options == CLI.ConfigOptions(envFile: envFile))
    }

    @Test(arguments: [
        (["bogus"], "unknown command 'bogus'"),
        (["init", "extra"], "init does not accept positional arguments"),
        (["exec", "--no-clear-out"], "missing '--' separator before the project command"),
        (["exec", "--"], "missing project command after '--'"),
        (["exec", "--unknown", "--", "echo"], "unknown exec option '--unknown'"),
        (["exec", "--env-file", "--", "echo"], "missing value for --env-file"),
        (["exec", "--connect-timeout", "--", "echo"], "missing value for --connect-timeout"),
        (["exec", "--connect-timeout", "abc", "--", "echo"], "invalid --connect-timeout 'abc'"),
        (["exec", "-t", "0", "--", "echo"], "invalid --connect-timeout '0'"),
        (["provision", "-s", "setup.sh", "--connect-timeout", "-1"], "invalid --connect-timeout '-1'"),
        (["doctor", "-t", "0"], "invalid --connect-timeout '0'"),
        (["provision"], "missing required --script <path>"),
        (["provision", "--verbose"], "unknown provision option '--verbose'"),
        (["doctor", "--verbose"], "unknown doctor option '--verbose'"),
        (["doctor", "extra"], "doctor does not accept positional arguments"),
        (["doctor", "--connect-timeout", "abc"], "invalid --connect-timeout 'abc'"),
        (["config", "--verbose"], "unknown config option '--verbose'"),
        (["config", "E2E_SSH_HOST", "E2E_SSH_USER"], "config accepts at most one positional argument"),
        (["config", "set", "E2E_SSH_HOST"], "config set requires both KEY and VALUE"),
        (["config", "set", "E2E_SSH_HOST", "value", "extra"], "config set accepts at most two positional arguments"),
    ])
    func `malformed invocations are usage errors that say what is wrong`(arguments: [String], message: String) {
        let error = #expect(throws: CLI.UsageError.self) {
            _ = try cli.parse(arguments: ["e2e"] + arguments)
        }
        #expect(error?.message == message)
    }

    @Test(arguments: [true, false])
    func `dry run lists each phase command as one shell line`(clearWorkerOut: Bool) throws {
        let config = try loadedRunConfig(["E2E_CLEAR_WORKER_OUT": clearWorkerOut ? "1" : "0"])
        var lines: [String] = []
        CLI.dryRun(projectCommand: ["echo", "ok"], config: config, runID: "487edce1", writer: { lines.append($0) })

        let ssh = "ssh -p 22 -o ConnectTimeout=5 -o BatchMode=yes -o StrictHostKeyChecking=accept-new"
        let clear = "[clear] \(ssh) builder@vm.local \"rm -rf '/worker/project/out' && mkdir -p '/worker/project/out'\""
        #expect(lines[2].hasPrefix("[lock] \(ssh) builder@vm.local 'umask 077; d=/tmp/e2e-lock-$(id -u);"))
        #expect(lines.filter { !$0.hasPrefix("[lock] ") } == [
            "[e2e] dry run: nothing executed. These commands would run, in order:",
            "[preflight] \(ssh) builder@vm.local 'echo ok'",
            "[sync] rsync --exclude /e2e-history/ -az --delete --mkpath -e '\(ssh)' /host/project/ builder@vm.local:/worker/project/",
        ] + (clearWorkerOut ? [clear] : []) + [
            #"[execute] \#(ssh) builder@vm.local 'cd '\''/worker/project'\'' && { echo '\''487edce1'\'' $$ > "/tmp/e2e-lock-$(id -u)/db69646f0ab2741e.execute" || :; } 2>/dev/null && '\''echo'\'' '\''ok'\'''"#,
            "[pull] rsync -az --delete --mkpath -e '\(ssh)' builder@vm.local:/worker/project/out/ /host/out/",
        ])
    }

    @Test
    func `init scaffolds a loadable config that excludes itself from sync, and keeps existing files`() throws {
        try withTemporaryDirectory { directory in
            let envFile = directory.appendingPathComponent(".e2e.env")
            let excludesFile = directory.appendingPathComponent("e2e/excludes.rsync")

            try cli.runInit(baseDirectory: directory.path)

            let config = try ConfigLoader.load(from: [:], envFilePath: envFile.path, workingDirectory: directory.path)
            #expect(config.ssh.hostname == "vm.local")
            #expect(config.workerOut?.path == "/Users/runner/work/project/e2e-out")
            let excludes = try String(contentsOf: excludesFile, encoding: .utf8).split(separator: "\n")
            #expect(excludes.contains(".e2e.env"))

            try "custom=env\n".write(to: envFile, atomically: true, encoding: .utf8)
            try "custom-excludes\n".write(to: excludesFile, atomically: true, encoding: .utf8)
            try cli.runInit(baseDirectory: directory.path)

            #expect(try String(contentsOf: envFile, encoding: .utf8) == "custom=env\n")
            #expect(try String(contentsOf: excludesFile, encoding: .utf8) == "custom-excludes\n")
        }
    }

    @Test(arguments: ["repo/e2e/setup-worker.sh", "repo/./e2e/../e2e/setup-worker.sh"])
    func `provision runs a script inside the host root by its relative path`(scriptPath: String) throws {
        try withTemporaryDirectory { directory in
            let script = directory.appendingPathComponent("repo/e2e/setup-worker.sh")
            try FileManager.default.createDirectory(at: script.deletingLastPathComponent(), withIntermediateDirectories: true)
            try "echo ok\n".write(to: script, atomically: true, encoding: .utf8)

            #expect(try cli.provisionProjectCommand(
                scriptPath: scriptPath, hostRoot: HostPath("repo", relativeTo: directory.path), currentDirectory: directory.path
            ) == ["bash", "e2e/setup-worker.sh"])
        }
    }

    @Test(arguments: [
        ("outside.sh", "provision script must be inside E2E_HOST_ROOT"),
        ("repo/../outside.sh", "provision script must be inside E2E_HOST_ROOT"),
        ("repo/missing.sh", "provision script does not exist: /work/repo/missing.sh"),
    ])
    func `provision rejects a script outside the host root or missing`(scriptPath: String, message: String) throws {
        try withTemporaryDirectory { directory in
            try FileManager.default.createDirectory(at: directory.appendingPathComponent("repo"), withIntermediateDirectories: true)
            try "echo outside\n".write(to: directory.appendingPathComponent("outside.sh"), atomically: true, encoding: .utf8)

            let error = #expect(throws: CLI.UsageError.self) {
                _ = try cli.provisionProjectCommand(
                    scriptPath: scriptPath, hostRoot: HostPath("repo", relativeTo: directory.path), currentDirectory: directory.path
                )
            }
            #expect(error?.message == message.replacingOccurrences(of: "/work", with: directory.path))
        }
    }

    private func withTemporaryDirectory(_ body: (URL) throws -> Void) throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("e2e-cli-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        try body(directory)
    }
}

private extension CLI.ParsedCommand {
    var isBanner: Bool {
        if case .help = self { true } else { false }
    }

    var helpText: String? {
        if case let .subcommandHelp(text) = self { text } else { nil }
    }

    var exec: CLI.ExecInvocation? {
        if case let .exec(invocation) = self { invocation } else { nil }
    }

    var provision: CLI.ProvisionInvocation? {
        if case let .provision(invocation) = self { invocation } else { nil }
    }

    var doctor: CLI.DoctorInvocation? {
        if case let .doctor(invocation) = self { invocation } else { nil }
    }

    var config: CLI.ConfigInvocation? {
        if case let .config(invocation) = self { invocation } else { nil }
    }
}
