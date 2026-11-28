import Foundation
import Testing
@testable import e2e

@Suite("Version")
struct VersionTests {
    private static let changelog = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .appendingPathComponent("CHANGELOG.md")

    @Test
    func `the version matches the newest release in the changelog`() throws {
        let lines = try String(contentsOf: Self.changelog, encoding: .utf8).split(separator: "\n")
        let newestRelease = lines.lazy
            .compactMap { $0.firstMatch(of: /^## \[(\d+\.\d+\.\d+)\]/)?.output.1 }
            .first

        #expect(newestRelease.map(String.init) == Version.current)
    }
}
