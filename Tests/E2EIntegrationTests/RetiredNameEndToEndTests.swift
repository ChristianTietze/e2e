import Foundation
import Testing

@Suite("Retired names End-to-End")
struct RetiredNameEndToEndTests {
    private let e2e: EndToEndHarness

    init() throws {
        e2e = try EndToEndHarness()
    }

    private func writeEnvFile(_ name: String, _ content: String) throws {
        try content.write(to: e2e.hostRoot.appendingPathComponent(name), atomically: true, encoding: .utf8)
    }

    @Test
    func `a retired key in the env file stops with its replacement and the file`() async throws {
        try writeEnvFile("worker.env", "E2E_GUEST_ROOT=/old\n")

        let result = try await e2e.run(["exec", "-e", "worker.env", "--", "echo", "ok"])

        #expect(result.exitCode == 1)
        #expect(result.stderr == "error: config: E2E_GUEST_ROOT was renamed to E2E_WORKER_ROOT in 0.8; rename it in worker.env\n")
        #expect(result.phases == [])
    }

    @Test
    func `doctor lists every retired key from the env file and the environment, also next to the new key`() async throws {
        try e2e.write("E2E_CLEAR_GUEST_OUT=0\nE2E_GUEST_OUT=/old/out\n", to: "e2e/local.env")

        let result = try await e2e.run(["doctor"], environment: ["E2E_GUEST_OUT": "/old/out"])

        #expect(result.exitCode == 1)
        #expect(result.stderr == """
            [ ] config loaded
                hint: E2E_GUEST_OUT was renamed to E2E_WORKER_OUT in 0.8; rename it in e2e/local.env
                hint: E2E_GUEST_OUT was renamed to E2E_WORKER_OUT in 0.8; unset it, and rename it where it is exported (shell profile, CI)
                hint: E2E_CLEAR_GUEST_OUT was renamed to E2E_CLEAR_WORKER_OUT in 0.8; rename it in e2e/local.env

            """)
    }

    @Test
    func `config set refuses a retired key as a usage error`() async throws {
        let result = try await e2e.run(["config", "set", "E2E_GUEST_ROOT", "/w"])

        #expect(result.exitCode == 2)
        #expect(result.stderr == "error: E2E_GUEST_ROOT was renamed to E2E_WORKER_ROOT in 0.8 (target: e2e/local.env)\n")
        #expect(!FileManager.default.fileExists(atPath: e2e.hostRoot.appendingPathComponent("e2e/local.env").path))
    }

    @Test
    func `config set renames the retired key it replaces, so the env file loads again`() async throws {
        try writeEnvFile("old.env", "# worker\nexport E2E_GUEST_ROOT=/w\n")

        let set = try await e2e.run(["config", "set", "-e", "old.env", "E2E_WORKER_ROOT", "/w2"])
        let loaded = try await e2e.run(["config", "-e", "old.env", "E2E_SSH_HOST"])

        #expect(set.exitCode == 0)
        #expect(set.stderr == "renamed E2E_GUEST_ROOT to E2E_WORKER_ROOT in old.env\n")
        #expect(try String(contentsOf: e2e.hostRoot.appendingPathComponent("old.env"), encoding: .utf8) == "# worker\nexport E2E_WORKER_ROOT=/w2\n")
        #expect(loaded.exitCode == 0)
        #expect(loaded.stdout == "vm.local (from environment)\n")
    }

    @Test
    func `config prints what it resolves next to a retired key, names the key on stderr and fails`() async throws {
        try writeEnvFile("both.env", "E2E_GUEST_ROOT=/old\nE2E_WORKER_ROOT=/new\n")

        let result = try await e2e.run(["config", "-e", "both.env", "E2E_SSH_USER"])
        let all = try await e2e.run(["config", "-e", "both.env"])

        let diagnostic = "error: config: E2E_GUEST_ROOT was renamed to E2E_WORKER_ROOT in 0.8; rename it in both.env\n"
        #expect(result.exitCode == 1)
        #expect(result.stdout == "runner (from environment)\n")
        #expect(result.stderr == diagnostic)
        #expect(all.exitCode == 1)
        #expect(all.stdout.contains("E2E_WORKER_ROOT="))
        #expect(all.stderr == diagnostic)
    }

    @Test
    func `config shows the worker root as not set next to the retired key that still holds it`() async throws {
        try writeEnvFile("old.env", "E2E_GUEST_ROOT=/old\n")

        let result = try await e2e.run(["config", "-e", "old.env"], environment: ["E2E_WORKER_ROOT": ""])

        #expect(result.exitCode == 1)
        #expect(result.stdout.contains("\nE2E_WORKER_ROOT= (not set)\n"))
        #expect(result.stderr == "error: config: E2E_GUEST_ROOT was renamed to E2E_WORKER_ROOT in 0.8; rename it in old.env\n")
    }

    @Test
    func `config names a retired key and an unrelated error that keeps the config from resolving`() async throws {
        try writeEnvFile("old.env", "E2E_TIMEOUT_SSH=3\n")

        let result = try await e2e.run(["config", "-e", "old.env"], environment: ["E2E_SSH_PORT": "abc"])

        #expect(result.exitCode == 1)
        #expect(result.stdout == "")
        #expect(result.stderr == """
            error: config: E2E_TIMEOUT_SSH was renamed to E2E_CONNECT_TIMEOUT in 0.8; rename it in old.env
            error: config: set E2E_SSH_PORT to a valid integer (current: 'abc')

            """)
    }

    @Test(arguments: [
        ("E2E_NOPE", "error: unknown config key 'E2E_NOPE'\n"),
        ("E2E_GUEST_ROOT", "error: E2E_GUEST_ROOT was renamed to E2E_WORKER_ROOT in 0.8\n"),
    ])
    func `config names a retired key that is set also when asked for a key it does not have`(key: String, usageError: String) async throws {
        try writeEnvFile("both.env", "E2E_GUEST_ROOT=/old\nE2E_WORKER_ROOT=/new\n")

        let result = try await e2e.run(["config", "-e", "both.env", key])

        #expect(result.exitCode == 2)
        #expect(result.stderr.hasPrefix(
            "error: config: E2E_GUEST_ROOT was renamed to E2E_WORKER_ROOT in 0.8; rename it in both.env\n" + usageError
        ))
    }

    @Test
    func `config refuses to print a retired key`() async throws {
        let result = try await e2e.run(["config", "E2E_GUEST_OUT"])

        #expect(result.exitCode == 2)
        #expect(result.stderr.hasPrefix("error: E2E_GUEST_OUT was renamed to E2E_WORKER_OUT in 0.8\n"))
    }

    @Test
    func `a retired key in the environment stops with its replacement, also when set empty`() async throws {
        let result = try await e2e.run(["exec", "--", "echo", "ok"], environment: ["E2E_TIMEOUT_SSH": ""])

        #expect(result.exitCode == 1)
        #expect(result.stderr.contains("error: config: E2E_TIMEOUT_SSH was renamed to E2E_CONNECT_TIMEOUT in 0.8; unset it, and rename it where it is exported (shell profile, CI)\n"))
        #expect(result.phases == [])
    }

    private static let session = String(repeating: "a", count: 32)

    @Test(arguments: [
        ["exec", "--timeout-ssh", "5", "--", "echo", "ok"],
        ["provision", "--timeout-ssh", "5", "--script", "setup.sh"],
        ["doctor", "--timeout-ssh", "5"],
        ["ui", "--timeout-ssh", "5", "status"],
        ["ui", "-e", ".e2e.env", "--timeout-ssh", "9", "status"],
        ["ui", "--session", session, "--timeout-ssh", "3", "status"],
    ])
    func `every parser that took the connect timeout refuses its retired flag in any option position`(arguments: [String]) async throws {
        let result = try await e2e.run(arguments)

        #expect(result.exitCode == 2)
        #expect(result.stderr.hasPrefix("error: --timeout-ssh was renamed to --connect-timeout in 0.8\n"))
        #expect(result.phases == [])
    }

    @Test(arguments: [
        ["click", "--label", "Save"],
        ["read", "--label", "Save"],
        ["click", "--text", "Save", "--label", "Save"],
        ["click", "--secondary", "--label", "Save"],
    ])
    func `ui refuses the retired label selector, naming text`(action: [String]) async throws {
        let result = try await e2e.run(["ui", "--session", Self.session] + action)

        #expect(result.exitCode == 2)
        #expect(result.stderr.hasPrefix("error: --label was renamed to --text in 0.8\n"))
        #expect(result.phases == [])
    }

    @Test(arguments: [
        (["exec", "--label", "x", "--", "true"], "error: unknown exec option '--label'\n"),
        (["doctor", "--label", "x"], "error: unknown doctor option '--label'\n"),
        (["ui", "-e", ".e2e.env", "--label", "OK"], "error: unknown UI action or option '--label'\n"),
        (["ui", "--label", "OK"], "error: unknown UI action or option '--label'\n"),
    ])
    func `a retired flag is an ordinary unknown option where it never belonged`(arguments: [String], diagnostic: String) async throws {
        let result = try await e2e.run(arguments)

        #expect(result.exitCode == 2)
        #expect(result.stderr.hasPrefix(diagnostic))
    }
}
