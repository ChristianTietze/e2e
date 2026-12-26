import Foundation
import Testing

@Suite("Worker file End-to-End")
struct WorkerFileEndToEndTests {
    private let e2e: EndToEndHarness
    private static let login = "E2E_SSH_HOST=vm.local\nE2E_SSH_USER=runner\n"

    init() throws {
        e2e = try EndToEndHarness(includeDefaultWorkerLogin: false)
    }

    private var workerFile: URL { e2e.home.appendingPathComponent(".config/e2e/worker.env") }
    private var envFile: URL { e2e.hostRoot.appendingPathComponent(".e2e.env") }

    private func writeWorkerFile(_ content: String) throws {
        try FileManager.default.createDirectory(at: workerFile.deletingLastPathComponent(), withIntermediateDirectories: true)
        try content.write(to: workerFile, atomically: true, encoding: .utf8)
    }

    @Test(arguments: [
        ["exec", "--", "make"],
        ["ui", "status"],
        ["lock", "status"],
        ["doctor"],
    ])
    func `the worker file's ssh keys alone reach the worker`(arguments: [String]) async throws {
        try writeWorkerFile(Self.login + "E2E_SSH_PORT=2222\n")

        let result = try await e2e.run(arguments)

        #expect(result.exitCode == 0)
        let remoteShells = result.fakeCalls.compactMap(\.remoteShell)
        #expect(!remoteShells.isEmpty)
        #expect(remoteShells.allSatisfy { $0.contains("-p 2222") })
    }

    @Test(arguments: [
        ("", [String: String](), "2001"),
        ("E2E_SSH_PORT=2002\n", [:], "2002"),
        ("E2E_SSH_PORT=2002\n", ["E2E_SSH_PORT": "2003"], "2003"),
        ("", ["E2E_SSH_PORT": "2003"], "2003"),
    ])
    func `the env file wins over the worker file, and the environment over both`(
        projectFile: String,
        environment: [String: String],
        port: String
    ) async throws {
        try writeWorkerFile(Self.login + "E2E_SSH_PORT=2001\n")
        try projectFile.write(to: envFile, atomically: true, encoding: .utf8)

        let result = try await e2e.run(["config", "E2E_SSH_PORT"], environment: environment)

        #expect(result.exitCode == 0)
        #expect(result.stdout.hasPrefix("\(port) (from "))
    }

    @Test
    func `config names the worker file as the source of each value it supplies`() async throws {
        try writeWorkerFile(Self.login + "E2E_SSH_PORT=2222\nE2E_SSH_OPTS=\n")
        try "E2E_SSH_USER=builder\n".write(to: envFile, atomically: true, encoding: .utf8)

        let result = try await e2e.run(["config"])

        #expect(result.exitCode == 0)
        #expect(result.stdout.hasPrefix("""
            E2E_SSH_HOST=vm.local (from \(workerFile.path))
            E2E_SSH_USER=builder (from .e2e.env)
            E2E_SSH_PORT=2222 (from \(workerFile.path))
            E2E_SSH_OPTS= (from \(workerFile.path))

            """))
    }

    @Test
    func `the worker file is read below a file named with --env-file`() async throws {
        try writeWorkerFile(Self.login)
        try "E2E_SSH_USER=builder\n".write(to: e2e.hostRoot.appendingPathComponent("other.env"), atomically: true, encoding: .utf8)

        let result = try await e2e.run(["config", "-e", "other.env", "E2E_SSH_HOST"])

        #expect(result.stdout == "vm.local (from \(workerFile.path))\n")
    }

    @Test(arguments: [
        ["exec", "--", "make"],
        ["config"],
    ])
    func `a retired key in the worker file is refused with that file`(arguments: [String]) async throws {
        try writeWorkerFile(Self.login + "E2E_TIMEOUT_SSH=9\n")

        let result = try await e2e.run(arguments)

        #expect(result.exitCode == 1)
        #expect(result.stderr == "error: config: E2E_TIMEOUT_SSH was renamed to E2E_CONNECT_TIMEOUT in 0.8; rename it in \(workerFile.path)\n")
        #expect(result.phases == [])
    }

    @Test(arguments: ["E2E_SSH_HOST", "E2E_SSH_USER"])
    func `a missing ssh key names the worker file as the place to set it`(key: String) async throws {
        let other = key == "E2E_SSH_HOST" ? "E2E_SSH_USER" : "E2E_SSH_HOST"

        let result = try await e2e.run(["exec", "--", "make"], environment: [other: "x"])

        #expect(result.exitCode == 1)
        #expect(result.stderr == "error: config: set \(key) in \(workerFile.path), the environment or --env-file\n")
    }

    @Test
    func `doctor names the worker file for a missing ssh key`() async throws {
        let result = try await e2e.run(["doctor"])

        #expect(result.exitCode == 1)
        #expect(result.stderr == """
            [ ] config loaded
                hint: set E2E_SSH_HOST in \(workerFile.path), the environment or --env-file and rerun `e2e doctor`

            """)
    }

    @Test
    func `config set creates the worker file and its folder, then updates it`() async throws {
        let created = try await e2e.run(["config", "set", "--env-file", workerFile.path, "E2E_SSH_HOST", "old.local"])
        let updated = try await e2e.run(["config", "set", "--env-file", workerFile.path, "E2E_SSH_HOST", "vm.local"])

        #expect(created.exitCode == 0)
        #expect(updated.exitCode == 0)
        #expect(try String(contentsOf: workerFile, encoding: .utf8) == "E2E_SSH_HOST=vm.local\n")
    }
}
