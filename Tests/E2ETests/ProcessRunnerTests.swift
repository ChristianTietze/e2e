import Testing
@testable import e2e

@Suite("Process Runner")
struct ProcessRunnerSuite {
    @Test
    func `successful command returns zero`() async throws {
        let status = try await ProcessRunner.run(["/usr/bin/true"])
        #expect(status == 0)
    }

    @Test
    func `failing command returns non-zero`() async throws {
        let status = try await ProcessRunner.run(["/usr/bin/false"])
        #expect(status != 0)
    }
}
