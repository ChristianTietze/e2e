import Testing
@testable import e2e

@Suite("Exec Command")
struct ExecCommandSuite {
    @Test
    func `run currently throws for unimplemented placeholder`() async {
        await #expect(throws: Error.self) {
            _ = try await ExecCommand.run(["echo", "hello"])
        }
    }
}
