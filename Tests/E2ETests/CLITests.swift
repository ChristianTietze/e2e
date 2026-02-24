import Testing
@testable import e2e

@Suite("CLI Parse")
struct CLISuite {
    private let cli = CLI()

    @Test
    func `parses exec invocation without options`() throws {
        let parsed = try cli.parse(arguments: ["e2e", "exec", "--", "echo", "ok"])

        switch parsed {
        case let .exec(invocation):
            #expect(invocation.options == CLI.ExecOptions())
            #expect(invocation.guestCommand == ["echo", "ok"])
        }
    }

    @Test
    func `parses supported exec options`() throws {
        let invocation = try cli.parseExecInvocation(arguments: [
            "--no-clear-out",
            "--print-command",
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
            "--print-command"
        ])

        #expect(invocation.options == CLI.ExecOptions())
        #expect(invocation.guestCommand == ["--no-clear-out", "--print-command"])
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
            logDir: "./.e2e-logs",
            saveLog: true,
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
        #expect(updated.saveLog == true)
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
