import Foundation
import Testing
@testable import e2e

@Suite("CLI Parse", .serialized)
struct CLISuite {
    private let cli = CLI()

    @Test
    func `bare invocation returns help`() throws {
        let parsed = try cli.parse(arguments: ["e2e"])

        switch parsed {
        case .help:
            break
        default:
            Issue.record("expected .help")
        }
    }

    @Test
    func `--help flag returns help`() throws {
        let parsed = try cli.parse(arguments: ["e2e", "--help"])

        switch parsed {
        case .help:
            break
        default:
            Issue.record("expected .help")
        }
    }

    @Test
    func `help subcommand returns help`() throws {
        let parsed = try cli.parse(arguments: ["e2e", "help"])

        switch parsed {
        case .help:
            break
        default:
            Issue.record("expected .help")
        }
    }

    @Test
    func `help exits zero`() async {
        let exitCode = await cli.run(arguments: ["e2e"])
        #expect(exitCode == 0)
    }

    @Test
    func `parses exec invocation without options`() throws {
        let parsed = try cli.parse(arguments: ["e2e", "exec", "--", "echo", "ok"])

        switch parsed {
        case let .exec(invocation):
            #expect(invocation.options == CLI.ExecOptions())
            #expect(invocation.guestCommand == ["echo", "ok"])
        default:
            Issue.record("expected .exec")
        }
    }

    @Test
    func `parses init command`() throws {
        let parsed = try cli.parse(arguments: ["e2e", "init"])

        switch parsed {
        case .initCommand:
            #expect(Bool(true))
        default:
            Issue.record("expected .init")
        }
    }

    @Test
    func `parses provision command`() throws {
        let parsed = try cli.parse(arguments: [
            "e2e",
            "provision",
            "--script",
            "e2e/setup-guest.sh",
            "--env-file",
            ".custom.env",
            "--timeout-ssh",
            "12"
        ])

        switch parsed {
        case let .provision(invocation):
            #expect(invocation.scriptPath == "e2e/setup-guest.sh")
            #expect(invocation.options.envFile == ".custom.env")
            #expect(invocation.options.timeoutSSH == 12)
        default:
            Issue.record("expected .provision")
        }
    }

    @Test
    func `parses doctor command`() throws {
        let parsed = try cli.parse(arguments: [
            "e2e",
            "doctor",
            "--env-file",
            ".doctor.env",
            "--timeout-ssh",
            "9"
        ])

        switch parsed {
        case let .doctor(invocation):
            #expect(invocation.options.envFile == ".doctor.env")
            #expect(invocation.options.timeoutSSH == 9)
        default:
            Issue.record("expected .doctor")
        }
    }

    @Test
    func `parses supported exec options`() throws {
        let invocation = try cli.parseExecInvocation(arguments: [
            "--no-clear-out",
            "--verbose",
            "--env-file", ".custom.env",
            "--timeout-ssh", "17",
            "--",
            "swift", "test"
        ])

        #expect(invocation.options.noClearOut == true)
        #expect(invocation.options.printCommand == true)
        #expect(invocation.options.envFile == ".custom.env")
        #expect(invocation.options.timeoutSSH == 17)
        #expect(invocation.guestCommand == ["swift", "test"])
    }

    @Test
    func `treats args after separator as guest command`() throws {
        let invocation = try cli.parseExecInvocation(arguments: [
            "--",
            "--no-clear-out",
            "--verbose"
        ])

        #expect(invocation.options == CLI.ExecOptions())
        #expect(invocation.guestCommand == ["--no-clear-out", "--verbose"])
    }

    @Test
    func `returns usage error for missing separator`() {
        expectUsageError {
            _ = try cli.parseExecInvocation(arguments: ["--no-clear-out"])
        }
    }

    @Test
    func `returns usage error for missing guest command`() {
        expectUsageError {
            _ = try cli.parseExecInvocation(arguments: ["--"])
        }
    }

    @Test
    func `returns usage error for unknown exec option`() {
        expectUsageError {
            _ = try cli.parseExecInvocation(arguments: ["--unknown", "--", "echo"])
        }
    }

    @Test
    func `returns usage error for missing env file value`() {
        expectUsageError {
            _ = try cli.parseExecInvocation(arguments: ["--env-file", "--", "echo"])
        }
    }

    @Test
    func `returns usage error for timeout missing value`() {
        expectUsageError {
            _ = try cli.parseExecInvocation(arguments: ["--timeout-ssh", "--", "echo"])
        }
    }

    @Test
    func `returns usage error for invalid timeout value`() {
        expectUsageError {
            _ = try cli.parseExecInvocation(arguments: ["--timeout-ssh", "abc", "--", "echo"])
        }
    }

    @Test
    func `doctor rejects unknown option`() {
        expectUsageError {
            _ = try cli.parse(arguments: ["e2e", "doctor", "--verbose"])
        }
    }

    @Test
    func `doctor rejects positional arguments`() {
        expectUsageError {
            _ = try cli.parse(arguments: ["e2e", "doctor", "extra"])
        }
    }

    @Test
    func `doctor rejects invalid timeout value`() {
        expectUsageError {
            _ = try cli.parse(arguments: ["e2e", "doctor", "--timeout-ssh", "abc"])
        }
    }

    @Test
    func `parses config command with no arguments`() throws {
        let parsed = try cli.parse(arguments: ["e2e", "config"])

        switch parsed {
        case let .config(invocation):
            #expect(invocation.subcommand == .read(keyName: nil))
            #expect(invocation.options == CLI.ConfigOptions())
        default:
            Issue.record("expected .config")
        }
    }

    @Test
    func `parses config command with key name`() throws {
        let parsed = try cli.parse(arguments: ["e2e", "config", "E2E_SSH_HOST"])

        switch parsed {
        case let .config(invocation):
            #expect(invocation.subcommand == .read(keyName: "E2E_SSH_HOST"))
            #expect(invocation.options.envFile == nil)
        default:
            Issue.record("expected .config")
        }
    }

    @Test
    func `parses config command with --env-file`() throws {
        let parsed = try cli.parse(arguments: ["e2e", "config", "--env-file", ".custom.env"])

        switch parsed {
        case let .config(invocation):
            #expect(invocation.subcommand == .read(keyName: nil))
            #expect(invocation.options.envFile == ".custom.env")
        default:
            Issue.record("expected .config")
        }
    }

    @Test
    func `rejects unknown config options`() {
        expectUsageError {
            _ = try cli.parse(arguments: ["e2e", "config", "--verbose"])
        }
    }

    @Test
    func `parses config set with key and value`() throws {
        let parsed = try cli.parse(arguments: ["e2e", "config", "set", "E2E_SSH_HOST", "new.host"])

        switch parsed {
        case let .config(invocation):
            #expect(invocation.subcommand == .setKeyValue(key: "E2E_SSH_HOST", value: "new.host"))
        default:
            Issue.record("expected .config")
        }
    }

    @Test
    func `parses config set with no arguments for interactive mode`() throws {
        let parsed = try cli.parse(arguments: ["e2e", "config", "set"])

        switch parsed {
        case let .config(invocation):
            #expect(invocation.subcommand == .setInteractive)
        default:
            Issue.record("expected .config")
        }
    }

    @Test
    func `parses config set with --env-file`() throws {
        let parsed = try cli.parse(arguments: [
            "e2e", "config", "set", "--env-file", ".custom.env", "E2E_SSH_HOST", "new.host"
        ])

        switch parsed {
        case let .config(invocation):
            #expect(invocation.subcommand == .setKeyValue(key: "E2E_SSH_HOST", value: "new.host"))
            #expect(invocation.options.envFile == ".custom.env")
        default:
            Issue.record("expected .config")
        }
    }

    @Test
    func `config set with key only is a usage error`() {
        expectUsageError {
            _ = try cli.parse(arguments: ["e2e", "config", "set", "E2E_SSH_HOST"])
        }
    }

    @Test
    func `config set with too many arguments is a usage error`() {
        expectUsageError {
            _ = try cli.parse(arguments: ["e2e", "config", "set", "E2E_SSH_HOST", "value", "extra"])
        }
    }

    @Test
    func `exec --help returns subcommand help`() throws {
        let parsed = try cli.parse(arguments: ["e2e", "exec", "--help", "--", "echo"])
        switch parsed {
        case let .subcommandHelp(text):
            #expect(text.contains("e2e exec"))
        default:
            Issue.record("expected .subcommandHelp")
        }
    }

    @Test
    func `doctor --help returns subcommand help`() throws {
        let parsed = try cli.parse(arguments: ["e2e", "doctor", "--help"])
        switch parsed {
        case let .subcommandHelp(text):
            #expect(text.contains("e2e doctor"))
        default:
            Issue.record("expected .subcommandHelp")
        }
    }

    @Test
    func `config --help returns subcommand help`() throws {
        let parsed = try cli.parse(arguments: ["e2e", "config", "--help"])
        switch parsed {
        case let .subcommandHelp(text):
            #expect(text.contains("e2e config"))
        default:
            Issue.record("expected .subcommandHelp")
        }
    }

    @Test
    func `provision --help returns subcommand help`() throws {
        let parsed = try cli.parse(arguments: ["e2e", "provision", "--help"])
        switch parsed {
        case let .subcommandHelp(text):
            #expect(text.contains("e2e provision"))
        default:
            Issue.record("expected .subcommandHelp")
        }
    }

    @Test(arguments: [
        ["init", "--help"], ["init", "-h"],
        ["doctor", "--help"], ["config", "--help"], ["config", "set", "--help"],
        ["exec", "--help"], ["provision", "-h"],
        ["ui", "--help"], ["ui", "-h"],
        ["ui", "check", "--help"], ["ui", "start", "--help"], ["ui", "status", "--help"],
        ["ui", "observe", "--help"], ["ui", "click", "--help"], ["ui", "read", "--help"],
        ["ui", "type", "--help"], ["ui", "key", "--help"], ["ui", "relaunch", "--help"],
        ["ui", "stop", "--help"], ["ui", "abort", "-h"],
    ])
    func `every subcommand answers help with exit zero`(arguments: [String]) async {
        let exitCode = await cli.run(arguments: ["e2e"] + arguments)
        #expect(exitCode == 0)
    }

    @Test
    func `init --help describes init`() throws {
        let parsed = try cli.parse(arguments: ["e2e", "init", "--help"])
        switch parsed {
        case let .subcommandHelp(text):
            #expect(text.contains("usage: e2e init"))
        default:
            Issue.record("expected .subcommandHelp")
        }
    }

    @Test
    func `parses --dry-run flag`() throws {
        let invocation = try cli.parseExecInvocation(arguments: ["--dry-run", "--", "echo", "ok"])

        #expect(invocation.options.dryRun == true)
        #expect(invocation.guestCommand == ["echo", "ok"])
    }

    @Test
    func `parses -n as dry-run alias`() throws {
        let invocation = try cli.parseExecInvocation(arguments: ["-n", "--", "echo", "ok"])

        #expect(invocation.options.dryRun == true)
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
    func `exec short flags parse correctly`() throws {
        let invocation = try cli.parseExecInvocation(arguments: [
            "-v", "-e", ".custom.env", "-t", "12", "--", "swift", "test"
        ])

        #expect(invocation.options.printCommand == true)
        #expect(invocation.options.envFile == ".custom.env")
        #expect(invocation.options.timeoutSSH == 12)
        #expect(invocation.guestCommand == ["swift", "test"])
    }

    @Test
    func `exec -p and --print-command are aliases for --verbose`() throws {
        let inv1 = try cli.parseExecInvocation(arguments: ["-p", "--", "echo"])
        let inv2 = try cli.parseExecInvocation(arguments: ["--print-command", "--", "echo"])

        #expect(inv1.options.printCommand == true)
        #expect(inv2.options.printCommand == true)
    }

    @Test
    func `provision short flags parse correctly`() throws {
        let parsed = try cli.parse(arguments: [
            "e2e", "provision", "-s", "e2e/setup.sh", "-e", ".custom.env", "-t", "8"
        ])

        switch parsed {
        case let .provision(invocation):
            #expect(invocation.scriptPath == "e2e/setup.sh")
            #expect(invocation.options.envFile == ".custom.env")
            #expect(invocation.options.timeoutSSH == 8)
        default:
            Issue.record("expected .provision")
        }
    }

    @Test
    func `doctor short flags parse correctly`() throws {
        let parsed = try cli.parse(arguments: [
            "e2e", "doctor", "-e", ".doctor.env", "-t", "3"
        ])

        switch parsed {
        case let .doctor(invocation):
            #expect(invocation.options.envFile == ".doctor.env")
            #expect(invocation.options.timeoutSSH == 3)
        default:
            Issue.record("expected .doctor")
        }
    }

    @Test
    func `config short flags parse correctly`() throws {
        let parsed = try cli.parse(arguments: ["e2e", "config", "-e", ".custom.env"])

        switch parsed {
        case let .config(invocation):
            #expect(invocation.options.envFile == ".custom.env")
        default:
            Issue.record("expected .config")
        }
    }

    @Test
    func `config set short flags parse correctly`() throws {
        let parsed = try cli.parse(arguments: [
            "e2e", "config", "set", "-e", ".custom.env", "E2E_SSH_HOST", "new.host"
        ])

        switch parsed {
        case let .config(invocation):
            #expect(invocation.options.envFile == ".custom.env")
            #expect(invocation.subcommand == .setKeyValue(key: "E2E_SSH_HOST", value: "new.host"))
        default:
            Issue.record("expected .config")
        }
    }

    @Test
    func `applies exec overrides without dropping unrelated config fields`() {
        let baseConfig = E2EConfig(
            sshHost: "vm.local",
            sshUser: "builder",
            sshPort: 2202,
            sshOpts: "-o BatchMode=yes",
            hostRoot: "/host/project",
            guestRoot: "/guest/project",
            guestOut: "/guest/project/out",
            hostOut: "/host/out",
            rsyncOpts: "-az --delete",
            rsyncExcludes: ".git,.build",
            rsyncExcludeFile: "e2e/excludes.rsync",
            clearGuestOut: true,
            timeoutSSH: 5,
            printCommand: false
        )

        let updated = cli.applyingExecOverrides(
            CLI.ExecOptions(noClearOut: true, printCommand: true, envFile: nil, timeoutSSH: 30),
            to: baseConfig
        )

        #expect(updated.clearGuestOut == false)
        #expect(updated.timeoutSSH == 30)
        #expect(updated.printCommand == true)
        #expect(updated.rsyncExcludeFile == "e2e/excludes.rsync")
        #expect(updated.rsyncExcludes == ".git,.build")
    }

    @Test
    func `returns usage error when host root does not exist`() async throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("e2e-cli-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let envFile = tempDir.appendingPathComponent(".e2e.env")
        try """
        E2E_SSH_HOST=vm.local
        E2E_SSH_USER=runner
        E2E_HOST_ROOT=/definitely/missing/path
        E2E_GUEST_ROOT=/guest/project
        E2E_GUEST_OUT=/guest/project/out
        E2E_HOST_OUT=/tmp/host/out
        """.write(to: envFile, atomically: true, encoding: .utf8)

        let exitCode = await cli.run(arguments: [
            "e2e",
            "exec",
            "--env-file",
            envFile.path,
            "--",
            "echo",
            "ok"
        ])

        #expect(exitCode == CLI.usageExitCode)
    }

    @Test
    func `doctor config load failure returns health-check failure exit code`() async throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("e2e-cli-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let envFile = tempDir.appendingPathComponent(".e2e.env")
        try """
        E2E_SSH_USER=runner
        E2E_HOST_ROOT=/tmp/host
        E2E_GUEST_ROOT=/guest/project
        E2E_GUEST_OUT=/guest/project/out
        E2E_HOST_OUT=/tmp/host/out
        """.write(to: envFile, atomically: true, encoding: .utf8)

        let exitCode = await cli.run(arguments: [
            "e2e",
            "doctor",
            "--env-file",
            envFile.path
        ])

        #expect(exitCode == 1)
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

    private func expectUsageError(_ body: () throws -> Void) {
        do {
            try body()
            Issue.record("expected CLI.UsageError")
        } catch let error as CLI.UsageError {
            #expect(error.exitCode == CLI.usageExitCode)
        } catch {
            Issue.record("expected CLI.UsageError, got \(error)")
        }
    }
}
