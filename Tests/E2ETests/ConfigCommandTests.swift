import Testing
@testable import e2e

@Suite("Config Command")
struct ConfigCommandSuite {
    private let config: E2EConfig

    init() throws {
        config = try loadedConfig([
            "E2E_SSH_USER": "runner",
            "E2E_SSH_PORT": "2222",
            "E2E_SSH_OPTS": "-o BatchMode=yes",
            "E2E_RSYNC_EXCLUDES": ".git,.build",
            "E2E_RSYNC_EXCLUDE_FILE": "e2e/excludes.rsync",
            "E2E_CONNECT_TIMEOUT": "10",
            "E2E_TRACE_FILE": ".e2e-trace.jsonl",
        ])
    }

    @Test func `prints all keys in env format`() {
        var lines: [String] = []
        let exitCode = ConfigCommand.run(config: config, keyName: nil, writer: { lines.append($0) })

        #expect(exitCode == 0)
        #expect(lines == [
            "E2E_SSH_HOST=vm.local",
            "E2E_SSH_USER=runner",
            "E2E_SSH_PORT=2222",
            "E2E_SSH_OPTS=-o BatchMode=yes",
            "E2E_WORKER_START=",
            "E2E_HOST_ROOT=/host/project",
            "E2E_WORKER_ROOT=/worker/project",
            "E2E_WORKER_OUT=/worker/project/out",
            "E2E_LOCK_WAIT=0",
            "E2E_HOST_OUT=/host/out",
            "E2E_HISTORY_DIR=/host/project/e2e-history",
            "E2E_RSYNC_OPTS=-az --delete --mkpath",
            "E2E_RSYNC_EXCLUDES=.git,.build",
            "E2E_RSYNC_EXCLUDE_FILE=/work/e2e/excludes.rsync",
            "E2E_CLEAR_WORKER_OUT=1",
            "E2E_CONNECT_TIMEOUT=10",
            "E2E_PRINT_COMMAND=0",
            "E2E_TRACE_FILE=/work/.e2e-trace.jsonl",
            "E2E_VERSION=",
        ])
    }

    @Test func `prints single key value`() {
        var lines: [String] = []
        let exitCode = ConfigCommand.run(config: config, keyName: "E2E_SSH_HOST", writer: { lines.append($0) })

        #expect(exitCode == 0)
        #expect(lines == ["vm.local"])
    }

    @Test(arguments: ["E2E_RSYNC_EXCLUDE_FILE", "E2E_TRACE_FILE"])
    func `an absent optional value prints as empty`(key: String) throws {
        var lines: [String] = []
        _ = ConfigCommand.run(config: try loadedConfig([key: ""]), keyName: key, writer: { lines.append($0) })

        #expect(lines == [""])
    }

    @Test func `annotates values with source from the env file`() {
        let sources = ConfigSources(
            project: ProjectDirectory(containing: "/work"),
            files: [ConfigFile(path: ".e2e.env", values: ["E2E_SSH_HOST": "vm.local", "E2E_SSH_USER": "runner"])],
            environment: [:]
        )
        var lines: [String] = []
        _ = ConfigCommand.run(config: config, keyName: "E2E_SSH_HOST", sources: sources, writer: { lines.append($0) })

        #expect(lines == ["vm.local (from .e2e.env)"])
    }

    @Test func `annotates values with source from environment`() {
        let sources = ConfigSources(
            project: ProjectDirectory(containing: "/work"),
            files: [ConfigFile(path: ".e2e.env", values: ["E2E_SSH_HOST": "dotenv.local"])],
            environment: ["E2E_SSH_HOST": "env.local"]
        )
        var lines: [String] = []
        _ = ConfigCommand.run(config: config, keyName: "E2E_SSH_HOST", sources: sources, writer: { lines.append($0) })

        #expect(lines == ["vm.local (from environment)"])
    }

    @Test func `annotates default values`() {
        let sources = ConfigSources(
            project: ProjectDirectory(containing: "/work"),
            files: [ConfigFile(path: ".e2e.env", values: [:])],
            environment: [:]
        )
        var lines: [String] = []
        _ = ConfigCommand.run(config: config, keyName: "E2E_CONNECT_TIMEOUT", sources: sources, writer: { lines.append($0) })

        #expect(lines == ["10 (default)"])
    }

    @Test func `all-keys output includes source annotations`() {
        let sources = ConfigSources(
            project: ProjectDirectory(containing: "/work"),
            files: [ConfigFile(path: ".e2e.env", values: ["E2E_SSH_HOST": "vm.local"])],
            environment: ["E2E_SSH_USER": "runner"]
        )
        var lines: [String] = []
        _ = ConfigCommand.run(config: config, keyName: nil, sources: sources, writer: { lines.append($0) })

        #expect(lines[0] == "E2E_SSH_HOST=vm.local (from .e2e.env)")
        #expect(lines[1] == "E2E_SSH_USER=runner (from environment)")
        #expect(lines[2] == "E2E_SSH_PORT=2222 (default)")
    }
}
