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

        #expect(newestRelease.map(String.init) == Version.current.description)
    }

    @Test(arguments: [("0.9.0", "0.10.0"), ("0.10.0", "0.10.1"), ("0.99.99", "1.0.0")])
    func `versions compare as numbers`(older: String, newer: String) throws {
        #expect(try #require(Version(older)) < #require(Version(newer)))
    }

    @Test(arguments: ["", "1", "0.13", "0.13.0.1", "v0.13.0", "0.13.x", "0.013.0", "+0.13.0", "0.-1.0", "0..13.0", " 0.13.0", "0.13.0-beta"])
    func `anything but three numbers is not a version`(text: String) {
        #expect(Version(text) == nil)
    }
}
