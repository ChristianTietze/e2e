import Foundation
import Testing

@Suite("History End-to-End")
struct HistoryEndToEndTests {
    private let e2e: EndToEndHarness
    private let hostOut: URL
    private let runs: URL

    init() throws {
        e2e = try EndToEndHarness()
        hostOut = e2e.hostRoot.deletingLastPathComponent().appendingPathComponent("host-out")
        runs = e2e.hostRoot.appendingPathComponent("e2e-history/runs")
    }

    private func runFolders() throws -> [URL] {
        try FileManager.default.contentsOfDirectory(at: runs, includingPropertiesForKeys: nil).sorted { $0.path < $1.path }
    }

    @Test
    func `each run keeps a copy of host out in its own run folder, also when the project command fails`() async throws {
        try FileManager.default.createDirectory(at: hostOut, withIntermediateDirectories: true)
        try "first".write(to: hostOut.appendingPathComponent("report.txt"), atomically: true, encoding: .utf8)
        let first = try await e2e.run(["exec", "--", "echo", "ok"])
        try "second".write(to: hostOut.appendingPathComponent("report.txt"), atomically: true, encoding: .utf8)
        let second = try await e2e.run(["exec", "--", "false"], environment: ["FAKE_FAIL_PHASE": "execute", "FAKE_FAIL_CODE": "7"])

        #expect((first.exitCode, second.exitCode) == (0, 7))
        let folders = try runFolders()
        #expect(folders.count == 2)
        #expect(try folders.map { try String(contentsOf: $0.appendingPathComponent("report.txt"), encoding: .utf8) } == ["first", "second"])
        #expect(folders.allSatisfy { $0.lastPathComponent.range(of: #"^\d{8}T\d{6}\.\d{3}Z-[0-9a-f]{8}$"#, options: .regularExpression) != nil })
        #expect(first.stderr.contains("/e2e-history/runs/\(folders[0].lastPathComponent)\n"))
        #expect(first.stderr.contains("[e2e] run folder: /"))
    }

    @Test
    func `each run folder keeps its own files when host out is a symlink`() async throws {
        try e2e.write("first", to: "~/volume/report.txt")
        try FileManager.default.createSymbolicLink(at: hostOut, withDestinationURL: e2e.home.appendingPathComponent("volume"))
        let first = try await e2e.run(["exec", "--", "true"])
        try e2e.write("second", to: "~/volume/report.txt")
        let second = try await e2e.run(["exec", "--", "true"])

        #expect((first.exitCode, second.exitCode) == (0, 0))
        #expect(try runFolders().map { try String(contentsOf: $0.appendingPathComponent("report.txt"), encoding: .utf8) } == ["first", "second"])
        #expect(try FileManager.default.destinationOfSymbolicLink(atPath: hostOut.path) == e2e.home.appendingPathComponent("volume").path)
    }

    @Test
    func `a run folder that cannot be saved fails a successful run and leaves a failed one's exit code`() async throws {
        let blocked = e2e.hostRoot.appendingPathComponent("history-file")
        try "".write(to: blocked, atomically: true, encoding: .utf8)
        let environment = ["E2E_HISTORY_DIR": blocked.path]

        let succeeded = try await e2e.run(["exec", "--", "echo", "ok"], environment: environment)
        let failed = try await e2e.run(["exec", "--", "false"], environment: environment.merging(["FAKE_FAIL_PHASE": "execute", "FAKE_FAIL_CODE": "7"]) { $1 })

        #expect(succeeded.exitCode == 1)
        #expect(failed.exitCode == 7)
        let escape = NSRegularExpression.escapedPattern(for:)
        let notSaved = "run folder \(escape(blocked.path))/runs/\\d{8}T\\d{6}\\.\\d{3}Z-[0-9a-f]{8} not saved \\(E2E_HISTORY_DIR=\(escape(blocked.path))\\): .+\\. "
            + "Host out still holds the pulled files at \(escape(hostOut.path))\\."
        let mentions = { (stderr: String) in stderr.split(separator: "\n").filter { $0.contains("not saved") }.map(String.init) }
        #expect(mentions(succeeded.stderr).map { $0.range(of: "^error: \(notSaved)$", options: .regularExpression) != nil } == [true])
        #expect(mentions(failed.stderr).map { $0.range(of: "^\\[e2e\\] \(notSaved)$", options: .regularExpression) != nil } == [true])
    }

    @Test
    func `a history inside host out is a config error before anything runs`() async throws {
        let result = try await e2e.run(["exec", "--", "true"], environment: ["E2E_HOST_OUT": "./out", "E2E_HISTORY_DIR": "out/history"])

        #expect(result.exitCode == 1)
        let workingDirectory = try #require(realpath(e2e.hostRoot.path, nil))
        defer { free(workingDirectory) }
        let hostRoot = String(cString: workingDirectory)
        #expect(result.stderr == """
        error: config: set E2E_HISTORY_DIR and E2E_HOST_OUT so that neither lies inside the other, since each pull overwrites host out \
        (current: E2E_HISTORY_DIR '\(hostRoot)/out/history', E2E_HOST_OUT '\(hostRoot)/out')

        """)
        #expect(result.fakeCalls == [])
    }

    @Test
    func `a history inside the folder that a symlinked host out leads to is a config error`() async throws {
        try e2e.write("", to: "e2e/file")
        try FileManager.default.createSymbolicLink(at: hostOut, withDestinationURL: e2e.hostRoot.appendingPathComponent("e2e"))

        let result = try await e2e.run(["exec", "--", "true"], environment: ["E2E_HISTORY_DIR": "e2e/history"])

        #expect(result.exitCode == 1)
        #expect(result.stderr.hasPrefix("error: config: set E2E_HISTORY_DIR and E2E_HOST_OUT so that neither lies inside the other, "))
        #expect(result.fakeCalls == [])
    }
}
