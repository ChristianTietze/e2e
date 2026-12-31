import Foundation
import Testing

@Suite("SSH options End-to-End")
struct SSHOptionsEndToEndTests {
    private let e2e: EndToEndHarness

    init() throws {
        e2e = try EndToEndHarness()
        try "echo provisioned\n".write(
            to: e2e.hostRoot.appendingPathComponent("setup.sh"),
            atomically: true,
            encoding: .utf8
        )
    }

    @Test(arguments: [
        (["exec", "--", "echo", "ok"], ["preflight", "lock", "sync", "clear", "execute", "pull"]),
        (["provision", "--script", "setup.sh"], ["preflight", "lock", "sync", "execute", "pull"]),
        (["doctor"], ["host_rsync", "preflight", "doctor", "doctor", "doctor", "doctor", "doctor", "doctor"]),
        (["ui", "check"], ["ui"]),
    ])
    func `configured port and the fixed options reach every ssh call and rsync remote shell`(
        arguments: [String],
        phases: [String]
    ) async throws {
        let result = try await e2e.run(arguments, environment: [
            "E2E_SSH_PORT": "2222",
        ])

        #expect(result.exitCode == 0)
        #expect(result.phases == phases)
        #expect(Set(result.fakeCalls.compactMap(\.remoteShell)) == [
            "ssh -p 2222 -o ConnectTimeout=5 -o BatchMode=yes -o StrictHostKeyChecking=accept-new"
        ])
    }

    @Test(arguments: [
        ["exec", "-t", "17", "--", "echo", "ok"],
        ["exec", "--connect-timeout", "17", "--", "echo", "ok"],
        ["provision", "-t", "17", "--script", "setup.sh"],
        ["doctor", "--connect-timeout", "17"],
        ["ui", "-t", "17", "check"],
    ])
    func `timeout flag overrides the configured ssh timeout in every call`(arguments: [String]) async throws {
        let result = try await e2e.run(arguments, environment: ["E2E_CONNECT_TIMEOUT": "9"])

        #expect(result.exitCode == 0)
        #expect(Set(result.fakeCalls.compactMap(\.remoteShell)) == [
            "ssh -p 22 -o ConnectTimeout=17 -o BatchMode=yes -o StrictHostKeyChecking=accept-new"
        ])
    }

    @Test(arguments: ["e2e/project.env", "e2e/local.env", ".e2e.env", "~/.config/e2e/worker.env", "environment"])
    func `the removed ssh options are refused wherever they are set`(place: String) async throws {
        if place != "environment" { try e2e.write("E2E_SSH_OPTS=\n", to: place) }

        let result = try await e2e.run(["exec", "--", "true"], environment: place == "environment" ? ["E2E_SSH_OPTS": "-4"] : [:])
        let set = try await e2e.run(["config", "set", "-e", "a.env", "E2E_SSH_OPTS", "-4"])

        #expect(result.exitCode == 1)
        #expect(result.phases == [])
        #expect(result.stderr.contains("error: config: E2E_SSH_OPTS was removed in 0.20; put the options for the worker's hostname in ~/.ssh/config"))
        #expect(set.exitCode == 2)
    }

    @Test(arguments: ["e2e/project.env", "e2e/local.env", ".e2e.env"])
    func `rsync options from a file that a repository may bring are refused`(place: String) async throws {
        try e2e.write("E2E_RSYNC_OPTS=--log-file=/tmp/x\n", to: place)

        let result = try await e2e.run(["exec", "--", "true"])
        let set = try await e2e.run(["config", "set", "-e", place, "E2E_RSYNC_OPTS", "-a"])

        #expect(result.exitCode == 1)
        #expect(result.phases == [])
        #expect(result.stderr.contains("error: config: E2E_RSYNC_OPTS can make rsync write any file on this host, so it belongs in "))
        #expect(set.exitCode == 1)
    }

    @Test(arguments: [
        ("E2E_SSH_USER", "-oProxyCommand=touch /tmp/x"), ("E2E_SSH_USER", "-V"), ("E2E_SSH_USER", "/Users/me/x"), ("E2E_SSH_USER", "a:b"),
        ("E2E_SSH_HOST", "-V"), ("E2E_SSH_HOST", "a b"), ("E2E_SSH_HOST", "a/b"), ("E2E_SSH_HOST", "$(x)"),
    ])
    func `a login that ssh or rsync could read as something else is refused`(key: String, value: String) async throws {
        try e2e.write("\(key)=\(value)\n", to: "e2e/local.env")

        let result = try await e2e.run(["lock", "status"], unset: [key])
        let set = try await e2e.run(["config", "set", key, value])

        #expect(result.exitCode == 1)
        #expect(result.phases == [])
        #expect(result.stderr.contains("error: config: set \(key) to a plain "))
        #expect(set.exitCode != 0)
    }

    @Test(arguments: [("E2E_SSH_USER", "jörg.k+x@corp-1"), ("E2E_SSH_HOST", "192.168.64.35"), ("E2E_SSH_HOST", "[fe80::1%en0]")])
    func `ordinary logins are accepted`(key: String, value: String) async throws {
        let result = try await e2e.run(["config", key], environment: [key: value])

        #expect(result.stdout == "\(value) (from environment)\n")
    }

    @Test
    func `rsync options from the worker file or a named env file are used`() async throws {
        try e2e.write("E2E_RSYNC_OPTS=-a --stats\n", to: "~/.config/e2e/worker.env")
        try e2e.write("E2E_RSYNC_OPTS=-a --checksum\n", to: "my.env")

        let worker = try await e2e.run(["exec", "--", "true"])
        let named = try await e2e.run(["exec", "-e", "my.env", "--", "true"])

        #expect(try #require(worker.fakeCalls.first { $0.phase == "sync" }).argv.contains("--stats"))
        #expect(try #require(named.fakeCalls.first { $0.phase == "sync" }).argv.contains("--checksum"))
    }
}
