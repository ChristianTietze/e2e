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
