import Testing
@testable import e2e

@Suite("Changelog")
struct ChangelogTests {
    private let changelog = Changelog(markdown: """
        # Changelog

        About this file.

        ## [Unreleased]

        ### Added

        - Not out yet.

        ## [0.10.0] - 2026-02-01

        Upgrading from 0.9: do this.

        ### Added

        - Ten.

        ## [0.9.0] - 2026-01-01

        - Nine.

        """)

    @Test
    func `releases come oldest first with their whole section, without Unreleased`() {
        #expect(changelog.releases(after: nil).map(\.text) == [
            "## [0.9.0] - 2026-01-01\n\n- Nine.",
            "## [0.10.0] - 2026-02-01\n\nUpgrading from 0.9: do this.\n\n### Added\n\n- Ten.",
        ])
    }

    @Test(arguments: [("0.8.7", ["0.9.0", "0.10.0"]), ("0.9.0", ["0.10.0"]), ("0.10.0", []), ("0.11.0", [])])
    func `only releases after the given one are listed`(version: String, expected: [String]) throws {
        let releases = changelog.releases(after: try #require(Version(version)))

        #expect(releases.map(\.version.description) == expected)
    }
}
