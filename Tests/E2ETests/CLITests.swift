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
    ])
    func `a help flag shows that subcommand's usage`(arguments: [String], firstLine: String) throws {
        let text = try #require(try cli.parse(arguments: ["e2e"] + arguments).helpText)
        #expect(text.split(separator: "\n").first.map(String.init) == firstLine)
    }

    @Test(arguments: [
        [], ["help"],
        ["init", "--help"], ["init", "-h"],
        ["doctor", "--help"], ["config", "--help"], ["config", "set", "--help"],
        ["exec", "--help"], ["provision", "-h"],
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
        ([], CLI.ExecOptions()),
        (["--no-clear-out"], CLI.ExecOptions(noClearOut: true)),
        (["--verbose"], CLI.ExecOptions(printCommand: true)),
        (["-v"], CLI.ExecOptions(printCommand: true)),
        (["-p"], CLI.ExecOptions(printCommand: true)),
        (["--print-command"], CLI.ExecOptions(printCommand: true)),
        (["--dry-run"], CLI.ExecOptions(dryRun: true)),
        (["-n"], CLI.ExecOptions(dryRun: true)),
        (["--env-file", ".custom.env"], CLI.ExecOptions(envFile: ".custom.env")),
        (["-e", ".custom.env"], CLI.ExecOptions(envFile: ".custom.env")),
        (["--timeout-ssh", "17"], CLI.ExecOptions(timeoutSSH: 17)),
        (["-t", "17"], CLI.ExecOptions(timeoutSSH: 17)),
        (["--no-clear-out", "-v", "-e", ".custom.env", "-t", "17"],
         CLI.ExecOptions(noClearOut: true, printCommand: true, envFile: ".custom.env", timeoutSSH: 17)),
    ] as [([String], CLI.ExecOptions)])
    func `each exec option and alias sets its field`(flags: [String], options: CLI.ExecOptions) throws {
        let invocation = try #require(try cli.parse(arguments: ["e2e", "exec"] + flags + ["--", "swift", "test"]).exec)

        #expect(invocation.options == options)
        #expect(invocation.guestCommand == ["swift", "test"])
    }

    @Test(arguments: [
        ["--no-clear-out", "--verbose"],
        ["make", "--help"],
    ])
    func `everything after the separator is the guest command`(guestCommand: [String]) throws {
        let invocation = try #require(try cli.parse(arguments: ["e2e", "exec", "--"] + guestCommand).exec)

        #expect(invocation.options == CLI.ExecOptions())
        #expect(invocation.guestCommand == guestCommand)
    }

    @Test(arguments: [
        ["--script", "e2e/setup.sh", "--env-file", ".custom.env", "--timeout-ssh", "12"],
        ["-s", "e2e/setup.sh", "-e", ".custom.env", "-t", "12"],
    ])
    func `parses provision options`(arguments: [String]) throws {
        let invocation = try #require(try cli.parse(arguments: ["e2e", "provision"] + arguments).provision)

        #expect(invocation.scriptPath == "e2e/setup.sh")
        #expect(invocation.options == CLI.ProvisionOptions(envFile: ".custom.env", timeoutSSH: 12))
    }

    @Test(arguments: [
        ["--env-file", ".doctor.env", "--timeout-ssh", "9"],
        ["-e", ".doctor.env", "-t", "9"],
    ])
    func `parses doctor options`(arguments: [String]) throws {
        let invocation = try #require(try cli.parse(arguments: ["e2e", "doctor"] + arguments).doctor)

        #expect(invocation.options == CLI.DoctorOptions(envFile: ".doctor.env", timeoutSSH: 9))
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
        (["exec", "--no-clear-out"], "missing '--' separator before guest command"),
        (["exec", "--"], "missing guest command after '--'"),
        (["exec", "--unknown", "--", "echo"], "unknown exec option '--unknown'"),
        (["exec", "--env-file", "--", "echo"], "missing value for --env-file"),
        (["exec", "--timeout-ssh", "--", "echo"], "missing value for --timeout-ssh"),
        (["exec", "--timeout-ssh", "abc", "--", "echo"], "invalid --timeout-ssh 'abc'"),
        (["exec", "-t", "0", "--", "echo"], "invalid --timeout-ssh '0'"),
        (["provision"], "missing required --script <path>"),
        (["provision", "--verbose"], "unknown provision option '--verbose'"),
        (["doctor", "--verbose"], "unknown doctor option '--verbose'"),
        (["doctor", "extra"], "doctor does not accept positional arguments"),
        (["doctor", "--timeout-ssh", "abc"], "invalid --timeout-ssh 'abc'"),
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

    @Test
    func `dryRun prints all phase commands`() {
        let config = E2EConfig(
            sshHost: "vm.local",
            sshUser: "builder",
            hostRoot: "/host/project",
            guestRoot: "/guest/project",
            guestOut: "/guest/project/out",
            hostOut: "/host/out"
        )
        var lines: [String] = []
        CLI.dryRun(guestCommand: ["echo", "ok"], config: config, writer: { lines.append($0) })

        #expect(lines.count == 6)
        #expect(lines[0] == "[e2e] dry run: nothing executed. These commands would run, in order:")
        #expect(lines[1].hasPrefix("[preflight]"))
        #expect(lines[2].hasPrefix("[sync host->guest]"))
        #expect(lines[3].hasPrefix("[clear guest out]"))
        #expect(lines[4].hasPrefix("[guest exec]"))
        #expect(lines[5].hasPrefix("[pull artifacts]"))
    }

    @Test
    func `dryRun renders each argument as one shell word`() {
        let config = E2EConfig(
            sshHost: "vm.local",
            sshUser: "builder",
            hostRoot: "/host/project",
            guestRoot: "/guest/project",
            guestOut: "/guest/project/out",
            hostOut: "/host/out"
        )
        var lines: [String] = []
        CLI.dryRun(guestCommand: ["echo", "ok"], config: config, writer: { lines.append($0) })

        let ssh = "ssh -p 22 -o ConnectTimeout=5 -o BatchMode=yes -o StrictHostKeyChecking=accept-new"
        #expect(lines.contains("[preflight] \(ssh) builder@vm.local 'echo ok'"))
        #expect(lines.contains("[sync host->guest] rsync -az --delete --mkpath -e '\(ssh)' /host/project/ builder@vm.local:/guest/project/"))
        #expect(lines.contains("[guest exec] \(ssh) builder@vm.local \"cd '/guest/project' && 'echo' 'ok'\""))
    }

    @Test
    func `dryRun skips clear when clearGuestOut is false`() {
        let config = E2EConfig(
            sshHost: "vm.local",
            sshUser: "builder",
            hostRoot: "/host/project",
            guestRoot: "/guest/project",
            guestOut: "/guest/project/out",
            hostOut: "/host/out",
            clearGuestOut: false
        )
        var lines: [String] = []
        CLI.dryRun(guestCommand: ["echo", "ok"], config: config, writer: { lines.append($0) })

        #expect(lines.count == 5)
        #expect(!lines.contains(where: { $0.hasPrefix("[clear guest out]") }))
    }

    @Test
    func `init command creates missing templates without overwriting existing files`() async throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("e2e-cli-init-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        try cli.runInit(baseDirectory: tempDir.path)
        let envPath = tempDir.appendingPathComponent(".e2e.env").path
        let excludesPath = tempDir.appendingPathComponent("e2e/excludes.rsync").path
        #expect(FileManager.default.fileExists(atPath: envPath))
        #expect(FileManager.default.fileExists(atPath: excludesPath))

        let original = try String(contentsOfFile: envPath, encoding: .utf8)
        try "custom=true\n".write(toFile: envPath, atomically: true, encoding: .utf8)

        try cli.runInit(baseDirectory: tempDir.path)
        let updated = try String(contentsOfFile: envPath, encoding: .utf8)
        #expect(updated == "custom=true\n")
        #expect(!original.isEmpty)
    }

    @Test
    func `provision command resolves script path relative to host root`() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("e2e-cli-provision-tests-\(UUID().uuidString)", isDirectory: true)
        let hostRoot = tempDir.appendingPathComponent("repo", isDirectory: true)
        let script = hostRoot.appendingPathComponent("e2e/setup-guest.sh")
        try FileManager.default.createDirectory(at: script.deletingLastPathComponent(), withIntermediateDirectories: true)
        try "#!/usr/bin/env bash\necho ok\n".write(to: script, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let command = try cli.provisionGuestCommand(
            scriptPath: script.path,
            hostRoot: hostRoot.path
        )

        #expect(command == ["bash", "e2e/setup-guest.sh"])
    }

    @Test
    func `provision command rejects script outside host root`() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("e2e-cli-provision-tests-\(UUID().uuidString)", isDirectory: true)
        let hostRoot = tempDir.appendingPathComponent("repo", isDirectory: true)
        let outsideScript = tempDir.appendingPathComponent("setup-guest.sh")
        try FileManager.default.createDirectory(at: hostRoot, withIntermediateDirectories: true)
        try "#!/usr/bin/env bash\n".write(to: outsideScript, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        #expect(throws: CLI.UsageError.self) {
            _ = try cli.provisionGuestCommand(
                scriptPath: outsideScript.path,
                hostRoot: hostRoot.path
            )
        }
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
