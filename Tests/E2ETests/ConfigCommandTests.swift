import Testing
@testable import e2e

@Suite("Config Command")
struct ConfigCommandSuite {
    private let config = E2EConfig(
        sshHost: "vm.local",
        sshUser: "runner",
        sshPort: 2222,
        sshOpts: "-o BatchMode=yes",
        hostRoot: "/host/project",
        guestRoot: "/guest/project",
        guestOut: "/guest/project/out",
        hostOut: "/host/out",
        rsyncOpts: "-az --delete --mkpath",
        rsyncExcludes: ".git,.build",
        rsyncExcludeFile: "e2e/excludes.rsync",
        clearGuestOut: true,
        timeoutSSH: 10,
        printCommand: false,
        traceFile: ".e2e-trace.jsonl"
    )

    @Test func `prints all keys in env format`() {
        var lines: [String] = []
        let exitCode = ConfigCommand.run(config: config, keyName: nil, writer: { lines.append($0) })

        #expect(exitCode == 0)
        #expect(lines.count == 15)
        #expect(lines[0] == "E2E_SSH_HOST=vm.local")
        #expect(lines[1] == "E2E_SSH_USER=runner")
        #expect(lines[2] == "E2E_SSH_PORT=2222")
        #expect(lines[3] == "E2E_SSH_OPTS=-o BatchMode=yes")
        #expect(lines[4] == "E2E_HOST_ROOT=/host/project")
        #expect(lines[5] == "E2E_GUEST_ROOT=/guest/project")
        #expect(lines[6] == "E2E_GUEST_OUT=/guest/project/out")
        #expect(lines[7] == "E2E_HOST_OUT=/host/out")
        #expect(lines[8] == "E2E_RSYNC_OPTS=-az --delete --mkpath")
        #expect(lines[9] == "E2E_RSYNC_EXCLUDES=.git,.build")
        #expect(lines[10] == "E2E_RSYNC_EXCLUDE_FILE=e2e/excludes.rsync")
        #expect(lines[11] == "E2E_CLEAR_GUEST_OUT=1")
        #expect(lines[12] == "E2E_TIMEOUT_SSH=10")
        #expect(lines[13] == "E2E_PRINT_COMMAND=0")
        #expect(lines[14] == "E2E_TRACE_FILE=.e2e-trace.jsonl")
    }

    @Test func `prints single key value`() {
        var lines: [String] = []
        let exitCode = ConfigCommand.run(config: config, keyName: "E2E_SSH_HOST", writer: { lines.append($0) })

        #expect(exitCode == 0)
        #expect(lines == ["vm.local"])
    }

    @Test func `unknown key returns nil`() {
        let exitCode = ConfigCommand.run(config: config, keyName: "BOGUS_KEY", writer: { _ in })

        #expect(exitCode == nil)
    }

    @Test func `annotates values with source from dotenv`() {
        let sources = ConfigSources(
            dotenv: ["E2E_SSH_HOST": "vm.local", "E2E_SSH_USER": "runner"],
            environment: [:],
            dotenvPath: ".e2e.env"
        )
        var lines: [String] = []
        _ = ConfigCommand.run(config: config, keyName: "E2E_SSH_HOST", sources: sources, writer: { lines.append($0) })

        #expect(lines == ["vm.local (from .e2e.env)"])
    }

    @Test func `annotates values with source from environment`() {
        let sources = ConfigSources(
            dotenv: ["E2E_SSH_HOST": "dotenv.local"],
            environment: ["E2E_SSH_HOST": "env.local"],
            dotenvPath: ".e2e.env"
        )
        var lines: [String] = []
        _ = ConfigCommand.run(config: config, keyName: "E2E_SSH_HOST", sources: sources, writer: { lines.append($0) })

        #expect(lines == ["vm.local (from environment)"])
    }

    @Test func `annotates default values`() {
        let sources = ConfigSources(
            dotenv: [:],
            environment: [:],
            dotenvPath: ".e2e.env"
        )
        var lines: [String] = []
        _ = ConfigCommand.run(config: config, keyName: "E2E_TIMEOUT_SSH", sources: sources, writer: { lines.append($0) })

        #expect(lines == ["10 (default)"])
    }

    @Test func `all-keys output includes source annotations`() {
        let sources = ConfigSources(
            dotenv: ["E2E_SSH_HOST": "vm.local"],
            environment: ["E2E_SSH_USER": "runner"],
            dotenvPath: ".e2e.env"
        )
        var lines: [String] = []
        _ = ConfigCommand.run(config: config, keyName: nil, sources: sources, writer: { lines.append($0) })

        #expect(lines[0] == "E2E_SSH_HOST=vm.local (from .e2e.env)")
        #expect(lines[1] == "E2E_SSH_USER=runner (from environment)")
        #expect(lines[2] == "E2E_SSH_PORT=2222 (default)")
    }
}
