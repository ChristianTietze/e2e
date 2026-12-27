import Foundation
import Testing

@Suite("End-to-End")
struct EndToEndTests {
    private let e2e: EndToEndHarness

    init() throws {
        e2e = try EndToEndHarness()
    }

    @Test
    func `full success flow order and exit zero`() async throws {
        let result = try await e2e.run(["exec", "--", "echo", "ok"])

        #expect(result.exitCode == 0)
        #expect(result.phases == ["preflight", "lock", "sync", "clear", "execute", "pull"])
        #expect(result.stderr.contains("[e2e] total runtime"))
    }

    @Test
    func `no clear out omits clear phase`() async throws {
        let result = try await e2e.run(["exec", "--no-clear-out", "--", "echo", "ok"])

        #expect(result.exitCode == 0)
        #expect(result.phases == ["preflight", "lock", "sync", "execute", "pull"])
    }

    @Test
    func `verbose prints each command before running it`() async throws {
        let result = try await e2e.run(["exec", "-v", "--", "echo", "ok"])

        let runID = try #require(result.runID)
        #expect(result.exitCode == 0)
        let execute = try #require(result.stderr.firstMatch(of: /\[e2e\] execute\.\.\.\n\[e2e\] \$ (?<command>.*)\n/)).command
        #expect(execute.hasPrefix(#"""
            ssh -p 22 -o ConnectTimeout=5 -o BatchMode=yes -o StrictHostKeyChecking=accept-new \#
            runner@vm.local 'cd '\''/worker/work'\'' && { echo '\''\#(runID)'\'' $$ >
            """#))
        #expect(execute.contains(#"; '\''echo'\'' '\''ok'\'')"#))
    }

    @Test
    func `dry run prints the commands and runs none`() async throws {
        let result = try await e2e.run(["exec", "-n", "--no-clear-out", "--", "echo", "ok"])

        #expect(result.exitCode == 0)
        #expect(result.phases == [])
        #expect(result.traceEvents.isEmpty)
        #expect(result.stderr.contains("""
            [sync] rsync --exclude /e2e/local.env --exclude /e2e-history --exclude /e2e/history --exclude /out -az --delete --mkpath --exclude /e2e/local.env --exclude /e2e-history --exclude /e2e/history --exclude /out -e 'ssh -p 22 -o ConnectTimeout=5 -o BatchMode=yes -o StrictHostKeyChecking=accept-new' \
            \(e2e.hostRoot.path)/ runner@vm.local:/worker/work/
            [execute] ssh
            """))
    }

    @Test
    func `dry run sync leaves out host out inside the host root`() async throws {
        let result = try await e2e.run(["exec", "-n", "--", "true"], environment: ["E2E_HOST_ROOT": ".", "E2E_HOST_OUT": "./e2e-out"])

        #expect(result.exitCode == 0)
        #expect(result.stderr.contains("""
            [sync] rsync --exclude /e2e/local.env --exclude /e2e-history --exclude /e2e-out --exclude /e2e/history --exclude /out -az --delete --mkpath --exclude /e2e/local.env --exclude /e2e-history --exclude /e2e-out --exclude /e2e/history --exclude /out -e 'ssh -p 22 -o ConnectTimeout=5 -o BatchMode=yes -o StrictHostKeyChecking=accept-new' /
            """))
    }

    @Test
    func `project command failure returns project command's code and still pulls`() async throws {
        let result = try await e2e.run(
            ["exec", "--", "echo", "ok"],
            environment: ["FAKE_FAIL_PHASE": "execute", "FAKE_FAIL_CODE": "23"]
        )

        #expect(result.exitCode == 23)
        #expect(result.phases == ["preflight", "lock", "sync", "clear", "execute", "pull"])
    }

    @Test
    func `pull failure after project command success returns pull failure`() async throws {
        let result = try await e2e.run(
            ["exec", "--", "echo", "ok"],
            environment: ["FAKE_FAIL_PHASE": "pull", "FAKE_FAIL_CODE": "31"]
        )

        #expect(result.exitCode == 31)
        #expect(result.phases == ["preflight", "lock", "sync", "clear", "execute", "pull"])
        #expect(result.stderr.components(separatedBy: "\n").filter { $0.hasPrefix("[e2e] pull ") }.map { $0.components(separatedBy: " after ")[0] } == ["[e2e] pull failed"])
        #expect(result.normalizedTrace.suffix(4) == [
            .init(kind: "command_start", phase: "pull", exitCode: nil, note: nil),
            .init(kind: "command_exit", phase: "pull", exitCode: 31, note: nil),
            .init(kind: "phase_end", phase: "pull", exitCode: 31, note: "failed"),
            .init(kind: "process_exit", phase: nil, exitCode: 31, note: nil),
        ])
    }

    @Test
    func `provision runs the script with bash in the worker root and never clears`() async throws {
        let script = e2e.hostRoot.appendingPathComponent("e2e/setup-worker.sh")
        try FileManager.default.createDirectory(at: script.deletingLastPathComponent(), withIntermediateDirectories: true)
        try "echo provisioned\n".write(to: script, atomically: true, encoding: .utf8)

        let result = try await e2e.run(
            ["provision", "--script", "e2e/setup-worker.sh"],
            environment: ["E2E_CLEAR_WORKER_OUT": "1"]
        )

        #expect(result.exitCode == 0)
        #expect(result.phases == ["preflight", "lock", "sync", "execute", "pull"])
        let runID = try #require(result.runID)
        let execute = try #require(result.fakeCalls[3].argv.last)
        #expect(execute.hasPrefix("cd '/worker/work' && { echo '\(runID)' $$ > \"/tmp/e2e-lock-$(id -u)/69a23e9f82b6325b.execute\" || :; } 2>/dev/null && "))
        #expect(execute.contains("; 'bash' 'e2e/setup-worker.sh')"))
    }

    @Test(arguments: [
        ("preflight", Int32(255), ["preflight"], "[e2e] preflight failed after", "error: preflight failed (exit 255)\n"),
        ("sync", Int32(12), ["preflight", "lock", "sync"], "[e2e] sync failed after", "error: sync failed (exit 12)\n"),
        ("clear", Int32(3), ["preflight", "lock", "sync", "clear"], "[e2e] clear failed after", "error: clear failed (exit 3)\n"),
    ])
    func `a failed phase before the project command stops the run with its own exit code`(
        failPhase: String,
        failCode: Int32,
        phases: [String],
        statusLine: String,
        errorLine: String
    ) async throws {
        let result = try await e2e.run(
            ["exec", "--", "echo", "ok"],
            environment: ["FAKE_FAIL_PHASE": failPhase, "FAKE_FAIL_CODE": String(failCode)]
        )

        #expect(result.exitCode == failCode)
        #expect(result.phases == phases)
        #expect(result.stderr.contains(statusLine))
        #expect(result.stderr.hasSuffix(errorLine))
    }

    @Test(arguments: [
        (["exec", "echo", "ok"], [:], Int32(2), "error: missing '--' separator before the project command\n"),
        (["exec", "--", "echo", "ok"], ["E2E_HOST_ROOT": "/missing/root"], Int32(2), "error: E2E_HOST_ROOT does not exist: /missing/root\n"),
        (["provision", "--script", "setup.sh"], ["E2E_HOST_ROOT": "/missing/root"], Int32(2), "error: E2E_HOST_ROOT does not exist: /missing/root\n"),
        (["exec", "--", "echo", "ok"], ["E2E_SSH_HOST": ""], Int32(1), "/home/.config/e2e/worker.env, the environment or --env-file\n"),
        (["exec", "--", "echo", "ok"], ["E2E_SSH_PORT": "abc"], Int32(1), "error: config: set E2E_SSH_PORT to a valid integer (current: 'abc')\n"),
        (["exec", "--", "echo", "ok"], ["E2E_SSH_PORT": "a\nb"], Int32(1), "error: config: set E2E_SSH_PORT to a valid integer (current: 'a\\nb')\n"),
        (["exec", "--", "echo", "ok"], ["E2E_SSH_PORT": "70000"], Int32(1),
         "error: config: set E2E_SSH_PORT to an integer from 1 to 65535 (current: '70000')\n"),
        (["doctor"], ["E2E_CONNECT_TIMEOUT": "0"], Int32(1),
         "[ ] config loaded\n    hint: set E2E_CONNECT_TIMEOUT to an integer of at least 1 (current: '0') and rerun `e2e doctor`\n"),
        (["exec", "-t", "0", "--", "echo", "ok"], [:], Int32(2), "error: invalid --connect-timeout '0'\n"),
    ] as [([String], [String: String], Int32, String)])
    func `usage and config errors exit before any worker call`(
        arguments: [String],
        environment: [String: String],
        exitCode: Int32,
        diagnostic: String
    ) async throws {
        let result = try await e2e.run(arguments, environment: environment)

        #expect(result.exitCode == exitCode)
        #expect(result.stderr.contains(diagnostic))
        #expect(result.phases == [])
    }

    @Test
    func `an unwritable trace file does not change the run`() async throws {
        let notADirectory = e2e.hostRoot.appendingPathComponent("plain-file")
        try "".write(to: notADirectory, atomically: true, encoding: .utf8)

        let result = try await e2e.run(
            ["exec", "--", "echo", "ok"],
            environment: ["E2E_TRACE_FILE": notADirectory.appendingPathComponent("trace.jsonl").path]
        )

        #expect(result.exitCode == 0)
        #expect(result.phases == ["preflight", "lock", "sync", "clear", "execute", "pull"])
    }
}
