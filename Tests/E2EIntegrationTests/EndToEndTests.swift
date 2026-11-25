import Testing

@Suite("End-to-End")
struct EndToEndTests {
    private let harness = EndToEndHarness()

    @Test
    func `full success flow order and exit zero`() async throws {
        let result = try await harness.run(guestCommand: ["echo", "ok"])

        #expect(result.exitCode == 0)
        #expect(result.fakeCalls.map(\.phase) == ["preflight", "sync", "clear", "exec", "pull"])
        #expect(result.stderr.contains("[e2e] total runtime"))
    }

    @Test
    func `no clear out omits clear phase`() async throws {
        let result = try await harness.run(guestCommand: ["echo", "ok"], noClearOut: true)

        #expect(result.exitCode == 0)
        #expect(result.fakeCalls.map(\.phase) == ["preflight", "sync", "exec", "pull"])
    }

    @Test
    func `guest failure returns guest code and still pulls`() async throws {
        let result = try await harness.run(guestCommand: ["echo", "ok"], failPhase: "exec", failCode: 23)

        #expect(result.exitCode == 23)
        #expect(result.fakeCalls.map(\.phase) == ["preflight", "sync", "clear", "exec", "pull"])
    }

    @Test
    func `pull failure after guest success returns pull failure`() async throws {
        let result = try await harness.run(guestCommand: ["echo", "ok"], failPhase: "pull", failCode: 31)

        #expect(result.exitCode == 31)
        #expect(result.fakeCalls.map(\.phase) == ["preflight", "sync", "clear", "exec", "pull"])
    }

    @Test
    func `preflight failure names the phase and keeps its exit code`() async throws {
        let result = try await harness.run(guestCommand: ["echo", "ok"], failPhase: "preflight", failCode: 255)

        #expect(result.exitCode == 255)
        #expect(result.stderr.contains("error: preflight failed (exit 255)\n"))
        #expect(!result.stderr.contains("PhaseFailure"))
    }
}
