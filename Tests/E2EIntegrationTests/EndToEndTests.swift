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

    @Test
    func `preflight failure names the phase and keeps its exit code`() async throws {
        let result = try await e2e.run(
            ["exec", "--", "echo", "ok"],
            environment: ["FAKE_FAIL_PHASE": "preflight", "FAKE_FAIL_CODE": "255"]
        )

        #expect(result.exitCode == 255)
        #expect(result.stderr.contains("error: preflight failed (exit 255)\n"))
        #expect(!result.stderr.contains("PhaseFailure"))
    }
}
