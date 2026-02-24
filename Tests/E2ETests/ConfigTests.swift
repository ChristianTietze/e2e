import Testing
@testable import e2e

@Suite("Config Model")
struct ConfigModelSuite {
    @Test
    func `required fields can be initialized`() {
        let config = E2EConfig(
            sshHost: "vb-macos.local",
            sshUser: "runner",
            hostRoot: "/tmp/repo",
            guestRoot: "/Users/runner/work/repo",
            guestOut: "/Users/runner/work/repo/.e2e-out",
            hostOut: "/tmp/repo/.e2e-artifacts"
        )

        #expect(config.sshHost == "vb-macos.local")
        #expect(config.sshUser == "runner")
    }
}
