import Foundation
import Testing
@testable import e2e

@Suite("CLI Parse", .serialized)
struct CLISuite {
    private let cli = CLI()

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
    func `init command creates missing templates without overwriting existing files`() async throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("e2e-cli-init-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let previousDirectory = FileManager.default.currentDirectoryPath
        guard FileManager.default.changeCurrentDirectoryPath(tempDir.path) else {
            Issue.record("failed to change current directory")
            return
        }
        defer { _ = FileManager.default.changeCurrentDirectoryPath(previousDirectory) }

        let firstExitCode = await cli.run(arguments: ["e2e", "init"])
        #expect(firstExitCode == 0)
        #expect(FileManager.default.fileExists(atPath: ".e2e.env"))
        #expect(FileManager.default.fileExists(atPath: "e2e/excludes.rsync"))

        let original = try String(contentsOfFile: ".e2e.env", encoding: .utf8)
        try "custom=true\n".write(toFile: ".e2e.env", atomically: true, encoding: .utf8)

        let secondExitCode = await cli.run(arguments: ["e2e", "init"])
        #expect(secondExitCode == 0)
        let updated = try String(contentsOfFile: ".e2e.env", encoding: .utf8)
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
