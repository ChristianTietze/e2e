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
    func `configured port and options reach every ssh call and rsync remote shell`(
        arguments: [String],
        phases: [String]
    ) async throws {
        let result = try await e2e.run(arguments, environment: [
            "E2E_SSH_PORT": "2222",
            "E2E_SSH_OPTS": "-o BatchMode=yes -o IdentityFile=/keys/vm",
        ])

        #expect(result.exitCode == 0)
        #expect(result.phases == phases)
        #expect(Set(result.fakeCalls.compactMap(\.remoteShell)) == [
            "ssh -p 2222 -o ConnectTimeout=5 -o BatchMode=yes -o IdentityFile=/keys/vm"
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
}
