import Foundation
import Testing

@Suite("Version End-to-End")
struct VersionEndToEndTests {
    private let e2e: EndToEndHarness

    init() throws {
        e2e = try EndToEndHarness()
    }

    /// The newest released `## [X.Y.Z]` heading in CHANGELOG.md, which the binary must print.
    private static func newestRelease() throws -> String {
        let changelog = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("CHANGELOG.md")
        let release = try String(contentsOf: changelog, encoding: .utf8)
            .split(separator: "\n")
            .lazy
            .compactMap { $0.firstMatch(of: /^## \[(\d+\.\d+\.\d+)\]/)?.output.1 }
            .first
        return try #require(release.map(String.init))
    }

    @Test(arguments: ["--version", "version"])
    func `prints the SemVer alone and exits 0`(argument: String) async throws {
        let result = try await e2e.run([argument])

        #expect(result.exitCode == 0)
        #expect(result.stdout == (try Self.newestRelease()) + "\n")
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
