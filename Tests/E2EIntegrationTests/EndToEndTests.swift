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
        #expect(result.phases == ["preflight", "sync", "clear", "exec", "pull"])
        #expect(result.stderr.contains("[e2e] total runtime"))
    }

    @Test
    func `no clear out omits clear phase`() async throws {
        let result = try await e2e.run(["exec", "--no-clear-out", "--", "echo", "ok"])

        #expect(result.exitCode == 0)
        #expect(result.phases == ["preflight", "sync", "exec", "pull"])
    }

    @Test
    func `verbose prints each command before running it`() async throws {
        let result = try await e2e.run(["exec", "-v", "--", "echo", "ok"])

        #expect(result.exitCode == 0)
        #expect(result.stderr.contains("""
            [e2e] guest exec...
            [e2e] $ ssh -p 22 -o ConnectTimeout=5 -o BatchMode=yes -o StrictHostKeyChecking=accept-new \
            runner@vm.local "cd '/guest/work' && 'echo' 'ok'"

            """))
    }

    @Test
    func `dry run prints the commands and runs none`() async throws {
        let result = try await e2e.run(["exec", "-n", "--no-clear-out", "--", "echo", "ok"])

        #expect(result.exitCode == 0)
        #expect(result.phases == [])
        #expect(result.traceEvents.isEmpty)
        #expect(result.stderr.contains("""
            [sync host->guest] rsync -az --delete --mkpath -e 'ssh -p 22 -o ConnectTimeout=5 -o BatchMode=yes -o StrictHostKeyChecking=accept-new' \
            \(e2e.hostRoot.path)/ runner@vm.local:/guest/work/
            [guest exec] ssh
            """))
    }

    @Test
    func `guest failure returns guest code and still pulls`() async throws {
        let result = try await e2e.run(
            ["exec", "--", "echo", "ok"],
            environment: ["FAKE_FAIL_PHASE": "exec", "FAKE_FAIL_CODE": "23"]
        )

        #expect(result.exitCode == 23)
        #expect(result.phases == ["preflight", "sync", "clear", "exec", "pull"])
    }

    @Test
    func `pull failure after guest success returns pull failure`() async throws {
        let result = try await e2e.run(
            ["exec", "--", "echo", "ok"],
            environment: ["FAKE_FAIL_PHASE": "pull", "FAKE_FAIL_CODE": "31"]
        )

        #expect(result.exitCode == 31)
        #expect(result.phases == ["preflight", "sync", "clear", "exec", "pull"])
    }

    @Test
    func `provision runs the script with bash in the guest root and never clears`() async throws {
        let script = e2e.hostRoot.appendingPathComponent("e2e/setup-guest.sh")
        try FileManager.default.createDirectory(at: script.deletingLastPathComponent(), withIntermediateDirectories: true)
        try "echo provisioned\n".write(to: script, atomically: true, encoding: .utf8)

        let result = try await e2e.run(
            ["provision", "--script", "e2e/setup-guest.sh"],
            environment: ["E2E_CLEAR_GUEST_OUT": "1"]
        )

        #expect(result.exitCode == 0)
        #expect(result.phases == ["preflight", "sync", "exec", "pull"])
        #expect(result.fakeCalls[2].argv.last == "cd '/guest/work' && 'bash' 'e2e/setup-guest.sh'")
    }

    @Test(arguments: [
        (["FAKE_UI_REPLY": #"{"session": "s", "error": "No active session"}"#], Int32(1), #""error": "No active session""#),
        (["FAKE_FAIL_PHASE": "ui", "FAKE_FAIL_CODE": "255"], Int32(255), "Guest unreachable."),
    ])
    func `ui exits one for a guest error and forwards ssh failures`(
        environment: [String: String],
        exitCode: Int32,
        diagnostic: String
    ) async throws {
        let result = try await e2e.run(["ui", "status"], environment: environment)

        #expect(result.exitCode == exitCode)
        #expect((result.stdout + result.stderr).contains(diagnostic))
    }

    @Test(arguments: [
        ("preflight", Int32(255), ["preflight"], "[e2e] preflight failed after", "error: preflight failed (exit 255)\n"),
        ("sync", Int32(12), ["preflight", "sync"], "[e2e] sync host->guest failed after", "error: sync host->guest failed (exit 12)\n"),
        ("clear", Int32(3), ["preflight", "sync", "clear"], "[e2e] clear guest out failed after", "error: clear guest out failed (exit 3)\n"),
    ])
    func `a failed phase before the guest command stops the run with its own exit code`(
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
        (["exec", "echo", "ok"], [:], Int32(2), "error: missing '--' separator before guest command\n"),
        (["exec", "--", "echo", "ok"], ["E2E_HOST_ROOT": "/missing/root"], Int32(2), "error: E2E_HOST_ROOT does not exist: /missing/root\n"),
        (["provision", "--script", "setup.sh"], ["E2E_HOST_ROOT": "/missing/root"], Int32(2), "error: E2E_HOST_ROOT does not exist: /missing/root\n"),
        (["exec", "--", "echo", "ok"], ["E2E_SSH_HOST": ""], Int32(1), "hint: set E2E_SSH_HOST in env or --env-file"),
        (["exec", "--", "echo", "ok"], ["E2E_SSH_PORT": "abc"], Int32(1), "hint: set E2E_SSH_PORT to a valid integer (current: 'abc')"),
    ] as [([String], [String: String], Int32, String)])
    func `usage and config errors exit before any guest call`(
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
        #expect(result.phases == ["preflight", "sync", "clear", "exec", "pull"])
    }
}
