import Testing

@Suite("End-to-End")
struct EndToEndTests {
    private let harness = EndToEndHarness()

    @Test
    func `full success flow order and exit zero`() throws {
        let result = try harness.run(guestCommand: ["echo", "ok"])

        #expect(result.exitCode == 0)
        #expect(result.fakeCalls.map(\.phase) == ["preflight", "sync", "clear", "exec", "pull"])
    }

    @Test
    func `no clear out omits clear phase`() throws {
        let result = try harness.run(guestCommand: ["echo", "ok"], noClearOut: true)

        #expect(result.exitCode == 0)
        #expect(result.fakeCalls.map(\.phase) == ["preflight", "sync", "exec", "pull"])
    }

    @Test
    func `guest failure returns guest code and still pulls`() throws {
        let result = try harness.run(guestCommand: ["echo", "ok"], failPhase: "exec", failCode: 23)

        #expect(result.exitCode == 23)
        #expect(result.fakeCalls.map(\.phase) == ["preflight", "sync", "clear", "exec", "pull"])
    }

    @Test
    func `pull failure after guest success returns pull failure`() throws {
        let result = try harness.run(guestCommand: ["echo", "ok"], failPhase: "pull", failCode: 31)

        #expect(result.exitCode == 31)
        #expect(result.fakeCalls.map(\.phase) == ["preflight", "sync", "clear", "exec", "pull"])
    }
}
