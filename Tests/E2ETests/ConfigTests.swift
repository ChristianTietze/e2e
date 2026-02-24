import Testing
@testable import e2e

@Suite("Config Model")
struct ConfigModelSuite {
    @Test
    func `stores all required and optional fields`() {
        let config = E2EConfig(
            sshHost: "vb-macos.local",
            sshUser: "runner",
            sshPort: 2202,
            sshOpts: "-o StrictHostKeyChecking=no",
            hostRoot: "/tmp/repo",
            guestRoot: "/Users/runner/work/repo",
            guestOut: "/Users/runner/work/repo/.e2e-out",
            hostOut: "/tmp/repo/.e2e-artifacts",
            rsyncOpts: "--archive --delete",
            rsyncExcludes: ".git,.build",
            clearGuestOut: false,
            timeoutSSH: 15,
            logDir: "/tmp/repo/.e2e-logs",
            saveLog: true,
            printCommand: true
        )

        #expect(config.sshHost == "vb-macos.local")
        #expect(config.sshUser == "runner")
        #expect(config.sshPort == 2202)
        #expect(config.sshOpts == "-o StrictHostKeyChecking=no")
        #expect(config.rsyncOpts == "--archive --delete")
        #expect(config.rsyncExcludes == ".git,.build")
        #expect(config.clearGuestOut == false)
        #expect(config.timeoutSSH == 15)
        #expect(config.logDir == "/tmp/repo/.e2e-logs")
        #expect(config.saveLog == true)
        #expect(config.printCommand == true)
    }
}
