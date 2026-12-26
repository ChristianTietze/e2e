import Foundation
import Testing

@Suite("Config End-to-End")
struct ConfigEndToEndTests {
    private let e2e: EndToEndHarness

    init() throws {
        e2e = try EndToEndHarness()
    }

    @Test
    func `config prints a key with its source`() async throws {
        let result = try await e2e.run(["config", "E2E_SSH_HOST"])

        #expect(result.exitCode == 0)
        #expect(result.stdout == "vm.local (from environment)\n")
    }

    @Test
    func `config shows the e2e/excludes.rsync it found as an absolute path`() async throws {
        let excludes = e2e.hostRoot.appendingPathComponent("e2e/excludes.rsync")
        try FileManager.default.createDirectory(at: excludes.deletingLastPathComponent(), withIntermediateDirectories: true)
        try ".git/\n".write(to: excludes, atomically: true, encoding: .utf8)

        let result = try await e2e.run(["config", "E2E_RSYNC_EXCLUDE_FILE"])

        #expect(result.exitCode == 0)
        let workingDirectory = try #require(realpath(e2e.hostRoot.path, nil))
        defer { free(workingDirectory) }
        #expect(result.stdout == "\(String(cString: workingDirectory))/e2e/excludes.rsync (default)\n")
    }

    @Test
    func `config rejects an unknown key as a usage error`() async throws {
        let result = try await e2e.run(["config", "E2E_BOGUS"])

        #expect(result.exitCode == 2)
        #expect(result.stderr.hasPrefix("error: unknown config key 'E2E_BOGUS'\n"))
    }

    @Test
    func `config set writes the key into e2e/local.env, creating its folder`() async throws {
        let result = try await e2e.run(["config", "set", "E2E_SSH_PORT", "2222"])

        #expect(result.exitCode == 0)
        let written = try String(contentsOf: e2e.hostRoot.appendingPathComponent("e2e/local.env"), encoding: .utf8)
        #expect(written == "E2E_SSH_PORT=2222\n")
    }

    @Test(arguments: [
        (["config", "set", "E2E_BOGUS", "x"], Int32(2), "error: unknown key 'E2E_BOGUS' (target: e2e/local.env)\n"),
        (["config", "set", "E2E_SSH_PORT", "abc"], Int32(1), "error: 'E2E_SSH_PORT' requires an integer value (target: e2e/local.env)\n"),
        (["config", "set", "E2E_SSH_PORT", "0"], Int32(1), "error: 'E2E_SSH_PORT' requires an integer from 1 to 65535 (target: e2e/local.env)\n"),
        (["config", "set", "-e", "/missing/dir/local.env", "E2E_SSH_PORT", "22"], Int32(1), "error: could not write /missing/dir/local.env"),
    ])
    func `config set exits two for an unknown key and one for a bad value or write failure`(
        arguments: [String],
        exitCode: Int32,
        diagnostic: String
    ) async throws {
        let result = try await e2e.run(arguments)

        #expect(result.exitCode == exitCode)
        #expect(result.stderr.hasPrefix(diagnostic))
        #expect(!FileManager.default.fileExists(atPath: e2e.hostRoot.appendingPathComponent("e2e/local.env").path))
    }
}

@Suite("Config source labels End-to-End")
struct ConfigSourceLabelEndToEndTests {
    private let e2e: EndToEndHarness

    init() throws {
        e2e = try EndToEndHarness()
    }

    @Test(arguments: [
        ("E2E_SSH_PORT=\n", [String: String](), "E2E_SSH_PORT", "22 (default)\n"),
        ("E2E_SSH_PORT=2000\n", ["E2E_SSH_PORT": "3000"], "E2E_SSH_PORT", "3000 (from environment)\n"),
        ("E2E_SSH_PORT=2000\n", ["E2E_SSH_PORT": ""], "E2E_SSH_PORT", "22 (default)\n"),
        ("E2E_SSH_PORT=2000\n", [:], "E2E_SSH_PORT", "2000 (from e2e/local.env)\n"),
        ("", [:], "E2E_RSYNC_EXCLUDES", " (not set)\n"),
        ("", [:], "E2E_RSYNC_EXCLUDE_FILE", " (not set)\n"),
        ("E2E_SSH_OPTS=\n", [:], "E2E_SSH_OPTS", " (from e2e/local.env)\n"),
    ])
    func `config labels each value with the source that won, or not set`(
        envFile: String,
        environment: [String: String],
        key: String,
        line: String
    ) async throws {
        try e2e.write(envFile, to: "e2e/local.env")

        let result = try await e2e.run(["config", key], environment: environment)

        #expect(result.exitCode == 0)
        #expect(result.stdout == line)
    }

    @Test
    func `config set takes ssh and rsync options as a value, and its own option on either side of the pair`() async throws {
        let first = try await e2e.run(["config", "set", "E2E_SSH_OPTS", "-o BatchMode=yes", "-e", "a.env"])
        let second = try await e2e.run(["config", "set", "-e", "a.env", "E2E_RSYNC_OPTS", "-a"])
        let unknown = try await e2e.run(["config", "set", "--file", "E2E_LOCK_WAIT", "1"])
        let mistyped = try await e2e.run(["config", "set", "E2E_SSH_HOST", "--env-fil"])
        let extra = try await e2e.run(["config", "set", "E2E_LOCK_WAIT", "1", "--file"])

        #expect(first.exitCode == 0)
        #expect(second.exitCode == 0)
        #expect(try String(contentsOf: e2e.hostRoot.appendingPathComponent("a.env"), encoding: .utf8) == "E2E_SSH_OPTS=-o BatchMode=yes\nE2E_RSYNC_OPTS=-a\n")
        #expect(unknown.exitCode == 2)
        #expect(mistyped.exitCode == 2)
        #expect(extra.exitCode == 2)
        #expect(extra.stderr.hasPrefix("error: unknown config set option '--file'\n"))
    }
}
