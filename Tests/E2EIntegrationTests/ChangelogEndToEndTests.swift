import Foundation
import Testing
@testable import e2e

@Suite("Changelog End-to-End")
struct ChangelogEndToEndTests {
    private let e2e: EndToEndHarness

    init() throws {
        e2e = try EndToEndHarness()
    }

    /// Runs without any config that the project's files do not set.
    private func run(_ arguments: [String], in directory: URL? = nil) async throws -> EndToEndHarness.Result {
        try await e2e.run(arguments, unset: EndToEndHarness.defaultKeys + ["HOME"], in: directory)
    }

    private func headings(_ result: EndToEndHarness.Result) -> [String] {
        result.stdout.split(separator: "\n").filter { $0.hasPrefix("## ") }.map(String.init)
    }

    @Test
    func `prints the releases after the project's, oldest first and whole`() async throws {
        try e2e.write("E2E_VERSION=0.10.0\n", to: "e2e/project.env")

        let result = try await run(["changelog"])

        #expect(result.exitCode == 0)
        #expect(result.stdout.hasPrefix("## [0.11.0] - 2026-12-10\n\n### Added\n"))
        #expect(headings(result).prefix(3) == ["## [0.11.0] - 2026-12-10", "## [0.12.0] - 2026-12-13", "## [0.13.0] - 2026-12-26"])
        #expect(headings(result).last?.hasPrefix("## [\(Version.current)]") == true)
        #expect(result.stdout.contains("\n\nUpgrading from 0.11: install this version on every host"))
        #expect(!result.stdout.contains("Unreleased"))
        #expect(result.stderr == "[e2e] next: update the project's scripts and agent instructions to match, then run `e2e changelog --done`\n")
        #expect(result.fakeCalls == [])
    }

    @Test
    func `--since picks another start, outside a project and over the project's`() async throws {
        let outside = try await run(["changelog", "--since", "0.12.0"])
        try e2e.write("E2E_VERSION=not a version\n", to: "e2e/project.env")
        let inside = try await run(["changelog", "--since", "0.12.0"])

        #expect(outside.exitCode == 0)
        #expect(outside.stderr == "")
        #expect(headings(outside).first == "## [0.13.0] - 2026-12-26")
        #expect(inside.exitCode == 0)
        #expect(inside.stdout == outside.stdout)
    }

    @Test(arguments: ["", "0.13", "v0.13.0", "latest"])
    func `a --since that is not a version is a usage error`(value: String) async throws {
        let result = try await run(["changelog", "--since", value])

        #expect(result.exitCode == 2)
        #expect(result.stderr.hasPrefix("error: invalid --since '\(value)'; expected a release such as \(Version.current)\n"))
        #expect(result.stdout == "")
    }

    @Test(arguments: [nil, "E2E_LOCK_WAIT=1\n", "E2E_VERSION=\n"])
    func `prints every release without an E2E_VERSION`(projectFile: String?) async throws {
        if let projectFile {
            try e2e.write(projectFile, to: "e2e/project.env")
        }

        let result = try await run(["changelog"])

        #expect(result.exitCode == 0)
        #expect(headings(result).prefix(2) == ["## [0.1.0] - 2026-02-25", "## [0.2.0] - 2026-02-25"])
        #expect(headings(result).last?.hasPrefix("## [\(Version.current)]") == true)
    }

    @Test(arguments: [
        (["changelog"], "\(Version.current)", "project usages are current at \(Version.current)"),
        (["changelog"], "99.0.0", "project usages are at 99.0.0, e2e is \(Version.current); update e2e"),
        (["changelog", "--since", "99.0.0"], "0.1.0", "no releases after 99.0.0; e2e is \(Version.current)"),
    ])
    func `says so when there is no later release`(arguments: [String], version: String, message: String) async throws {
        try e2e.write("E2E_VERSION=\(version)\n", to: "e2e/project.env")

        let result = try await run(arguments)

        #expect(result.exitCode == 0)
        #expect(result.stdout == "")
        #expect(result.stderr == "[e2e] \(message)\n")
    }

    @Test
    func `works from a subdirectory while a retired key keeps the config from loading`() async throws {
        try e2e.write("E2E_VERSION=0.12.0\nE2E_GUEST_ROOT=/w\n", to: "e2e/project.env")
        try e2e.write("", to: "sub/file")

        let result = try await run(["changelog"], in: e2e.hostRoot.appendingPathComponent("sub"))

        #expect(result.exitCode == 0)
        #expect(headings(result).first == "## [0.13.0] - 2026-12-26")
    }

    @Test
    func `an E2E_VERSION that is not a version is an error that names the file and the value`() async throws {
        try e2e.write("E2E_VERSION=0.13\n", to: "e2e/project.env")

        let result = try await run(["changelog"])

        #expect(result.exitCode == 1)
        #expect(result.stderr == "error: config: set E2E_VERSION in \(try e2e.workingDirectory())/e2e/project.env "
            + "to a release such as \(Version.current) (current: '0.13')\n")
        #expect(result.stdout == "")
    }

    @Test(arguments: [
        ("# Mine\nE2E_LOCK_WAIT=1\nE2E_VERSION=0.10.0\n\n# Root\nE2E_WORKER_ROOT=/w\n",
         "# Mine\nE2E_LOCK_WAIT=1\nE2E_VERSION=NEW\n\n# Root\nE2E_WORKER_ROOT=/w\n"),
        ("  export E2E_VERSION = \"0.10.0\"  # checked by hand\nE2E_LOCK_WAIT=1", "  export E2E_VERSION =NEW  # checked by hand\nE2E_LOCK_WAIT=1"),
        ("E2E_VERSION= # none yet\r\nE2E_LOCK_WAIT=1\r\n", "E2E_VERSION=NEW # none yet\r\nE2E_LOCK_WAIT=1\r\n"),
        ("E2E_VERSION=not a version\n", "E2E_VERSION=NEW\n"),
        ("# E2E_VERSION=0.1.0\nE2E_WORKER_ROOT=/w\n", "# E2E_VERSION=0.1.0\nE2E_WORKER_ROOT=/w\nE2E_VERSION=NEW\n"),
        ("E2E_WORKER_ROOT=/w", "E2E_WORKER_ROOT=/w\nE2E_VERSION=NEW\n"),
        ("", "E2E_VERSION=NEW\n"),
    ])
    func `--done sets E2E_VERSION to the installed release and changes nothing else`(before: String, after: String) async throws {
        try e2e.write(before, to: "e2e/project.env")
        try e2e.write("", to: "sub/file")

        let result = try await run(["changelog", "--done"], in: e2e.hostRoot.appendingPathComponent("sub"))
        let next = try await run(["changelog"])

        let file = e2e.hostRoot.appendingPathComponent("e2e/project.env")
        #expect(result.exitCode == 0)
        #expect(result.stdout == "[e2e] E2E_VERSION is \(Version.current) in \(try e2e.workingDirectory())/e2e/project.env\n")
        #expect(try String(contentsOf: file, encoding: .utf8) == after.replacingOccurrences(of: "NEW", with: "\(Version.current)"))
        #expect(next.stderr == "[e2e] project usages are current at \(Version.current)\n")
    }

    @Test
    func `--done writes the file that a symlinked project file leads to`() async throws {
        try e2e.write("E2E_VERSION=0.10.0\n", to: "shared/project.env")
        try e2e.write("", to: "e2e/excludes.rsync")
        let projectFile = e2e.hostRoot.appendingPathComponent("e2e/project.env").path
        try FileManager.default.createSymbolicLink(atPath: projectFile, withDestinationPath: "../shared/project.env")

        let result = try await run(["changelog", "--done"])

        #expect(result.exitCode == 0)
        #expect(try FileManager.default.destinationOfSymbolicLink(atPath: projectFile) == "../shared/project.env")
        #expect(try String(contentsOf: e2e.hostRoot.appendingPathComponent("shared/project.env"), encoding: .utf8) == EndToEndHarness.currentUsages)
    }

    @Test
    func `--done without a project file names e2e init and creates nothing`() async throws {
        let result = try await run(["changelog", "--done"])

        #expect(result.exitCode == 1)
        #expect(result.stderr == "error: no e2e/project.env here or in a parent directory of this checkout to record the release in; run `e2e init`\n")
        #expect(!FileManager.default.fileExists(atPath: e2e.hostRoot.appendingPathComponent("e2e").path))
    }

    @Test(arguments: [
        (["--done", "--since", "0.1.0"], "--since and --done cannot be combined"),
        (["--since"], "missing value for --since"),
        (["0.1.0"], "unknown changelog option '0.1.0'"),
    ])
    func `other arguments are usage errors`(arguments: [String], message: String) async throws {
        let result = try await run(["changelog"] + arguments)

        #expect(result.exitCode == 2)
        #expect(result.stderr.hasPrefix("error: \(message)\n"))
    }

    @Test
    func `the changelog is a file next to the executable, not a link into the checkout`() throws {
        let products = Bundle(for: EndToEndHarness.self).bundleURL.deletingLastPathComponent()
        let bundle = try #require(Bundle(url: products.appendingPathComponent("e2e_e2e.bundle")))
        let changelog = try #require(bundle.resourceURL).appendingPathComponent("CHANGELOG.md")

        #expect(try FileManager.default.attributesOfItem(atPath: changelog.path)[.type] as? FileAttributeType == .typeRegular)
    }
}
