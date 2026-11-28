import Foundation
import Testing

@Suite("Version End-to-End")
struct VersionEndToEndTests {
    private let e2e: EndToEndHarness

    init() throws {
        e2e = try EndToEndHarness()
    }

    @Test(arguments: ["--version", "version"])
    func `prints the SemVer alone and exits 0`(argument: String) async throws {
        let result = try await e2e.run([argument])

        #expect(result.exitCode == 0)
        #expect(result.stdout == "0.8.0\n")
        #expect(result.stderr == "")
        #expect(result.fakeCalls == [])
    }

    @Test
    func `refuses arguments after it as a usage error`() async throws {
        let result = try await e2e.run(["version", "extra"])

        #expect(result.exitCode == 2)
        #expect(result.stderr.hasPrefix("error: version does not accept arguments\n"))
    }
}
