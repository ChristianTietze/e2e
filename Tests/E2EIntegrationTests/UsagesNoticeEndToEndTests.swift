import Foundation
import Testing
@testable import e2e

@Suite("Usages notice End-to-End")
struct UsagesNoticeEndToEndTests {
    private static let atOldRelease = "[e2e] project usages are at 0.9.0, e2e is \(Version.current); run `e2e changelog`\n"
    private static let commands = [
        ["config"], ["config", "E2E_SSH_HOST"], ["config", "NO_SUCH_KEY"], ["doctor"], ["lock", "status"], ["ui", "status"], ["ui", "check"],
        ["exec", "--", "true"], ["exec", "--json", "--", "true"],
        ["provision", "--script", "missing.sh"],
    ]
    /// The worker's reply to `ui` when it refuses because the test runner has ended.
    private static let refusal = ["FAKE_UI_REPLY": #"{"refusal": {"code": "runner_ended", "message": "ended"}, "session": "0123456789abcdef0123456789abcdef"}"#]
    private let e2e: EndToEndHarness

    init() throws {
        e2e = try EndToEndHarness()
    }

    private func occurrences(of text: String, in output: String) -> Int {
        output.components(separatedBy: text).count - 1
    }

    /// Stdout without `E2E_VERSION`'s own line, and a JSON reply without the run folder and with its keys in order.
    private func stableOutput(_ result: EndToEndHarness.Result) throws -> String {
        guard var reply = try? JSONSerialization.jsonObject(with: Data(result.stdout.utf8)) as? [String: Any] else {
            return result.stdout.replacing(/E2E_VERSION=.*/, with: "")
        }
        reply["runFolder"] = nil
        return String(decoding: try JSONSerialization.data(withJSONObject: reply, options: .sortedKeys), as: UTF8.self)
    }

    @Test(arguments: commands)
    func `a project that is behind gets one line on stderr and the same stdout and exit code`(command: [String]) async throws {
        try e2e.write("E2E_VERSION=\(Version.current)\n", to: "e2e/project.env")
        let current = try await e2e.run(command)
        try e2e.write("E2E_VERSION=0.9.0\n", to: "e2e/project.env")
        let behind = try await e2e.run(command)

        #expect(!current.stderr.contains("project usages"))
        #expect(occurrences(of: Self.atOldRelease, in: behind.stderr) == 1)
        #expect(occurrences(of: "project usages", in: behind.stderr) == 1)
        #expect(try stableOutput(behind) == stableOutput(current))
        #expect(behind.exitCode == current.exitCode)
        #expect(behind.phases == current.phases)
    }

    @Test
    func `a structured ui refusal is the same JSON with and without the notice`() async throws {
        let command = ["ui", "--json-refusals", "status"]
        try e2e.write("E2E_VERSION=\(Version.current)\n", to: "e2e/project.env")
        let current = try await e2e.run(command, environment: Self.refusal)
        try e2e.write("E2E_VERSION=0.9.0\n", to: "e2e/project.env")
        let behind = try await e2e.run(command, environment: Self.refusal)

        let reply = try #require(JSONSerialization.jsonObject(with: Data(behind.stdout.utf8)) as? [String: Any])
        #expect((reply["refusal"] as? [String: String])?["code"] == "runner_ended")
        #expect((reply["actions"] as? [[String: Any]])?.count == 1)
        #expect(behind.stdout == current.stdout)
        #expect(behind.stderr == Self.atOldRelease)
        #expect(current.stderr == "")
        #expect([behind.exitCode, current.exitCode] == [1, 1])
    }

    @Test
    func `a confirmed JSON run replies the same with the notice`() async throws {
        let worker = e2e.home.appendingPathComponent("worker/out")
        try FileManager.default.createDirectory(at: worker, withIntermediateDirectories: true)
        try e2e.write("E2E_VERSION=0.9.0\n", to: "e2e/project.env")

        let result = try await e2e.run(["exec", "--json", "--", "sh", "-c", "exit 3"], environment: [
            "E2E_WORKER_ROOT": worker.deletingLastPathComponent().path, "E2E_WORKER_OUT": worker.path, "FAKE_EXEC_ON_HOST": "1",
        ])

        let reply = try #require(JSONSerialization.jsonObject(with: Data(result.stdout.utf8)) as? [String: Any])
        #expect(result.exitCode == 0)
        #expect(reply["projectExitCode"] as? Int == 3)
        #expect(result.stderr.hasPrefix(Self.atOldRelease))
    }

    @Test(arguments: ["", "E2E_VERSION=\n"])
    func `a project without an E2E_VERSION gets the notice too`(projectFile: String) async throws {
        try e2e.write(projectFile, to: "e2e/project.env")

        let result = try await e2e.run(["config", "E2E_SSH_HOST"])

        #expect(result.exitCode == 0)
        #expect(result.stderr == "[e2e] project usages have no E2E_VERSION, e2e is \(Version.current); run `e2e changelog`\n")
    }

    @Test
    func `a project that is ahead is told to update e2e`() async throws {
        try e2e.write("E2E_VERSION=99.0.0\n", to: "e2e/project.env")

        let result = try await e2e.run(["config", "E2E_SSH_HOST"])

        #expect(result.exitCode == 0)
        #expect(result.stderr == "[e2e] project usages are at 99.0.0, e2e is \(Version.current); update e2e\n")
    }

    @Test
    func `the notice also comes with a config error`() async throws {
        try e2e.write("E2E_VERSION=0.9.0\nE2E_GUEST_ROOT=/w\n", to: "e2e/project.env")

        let result = try await e2e.run(["exec", "--", "true"])

        #expect(result.exitCode == 1)
        #expect(result.stderr == Self.atOldRelease + "error: config: E2E_GUEST_ROOT was renamed to E2E_WORKER_ROOT in 0.8; "
            + "rename it in \(try e2e.workingDirectory())/e2e/project.env\n")
    }

    @Test(arguments: [["status"], ["type", "x"], ["stop"]])
    func `ui prints no notices for a call in a session, but still its config errors`(action: [String]) async throws {
        try e2e.write("E2E_VERSION=0.9.0\n", to: "e2e/project.env")
        try e2e.write("", to: ".e2e.env")

        let start = try await e2e.run(["ui", "start", "--bundle-id", "com.example.App"])
        let inSession = try await e2e.run(["ui", "--session", "0123456789abcdef0123456789abcdef"] + action)

        #expect(start.stderr.contains(Self.atOldRelease))
        #expect(start.stderr.contains(".e2e.env is still read"))
        #expect(inSession.exitCode == 0)
        #expect(inSession.stderr == "")

        try e2e.write("E2E_VERSION=0.9.0\nE2E_GUEST_ROOT=/w\n", to: "e2e/project.env")
        let invalid = try await e2e.run(["ui", "--session", "0123456789abcdef0123456789abcdef"] + action)
        #expect(invalid.exitCode == 1)
        #expect(invalid.stderr.hasPrefix("error: config: E2E_GUEST_ROOT was renamed"))
    }

    @Test
    func `there is no notice outside a project or from commands that do not load the config`() async throws {
        let outside = try await e2e.run(["config", "E2E_SSH_HOST"], environment: ["E2E_VERSION": "0.9.0"])
        try e2e.write("E2E_VERSION=0.9.0\n", to: "e2e/project.env")
        let set = try await e2e.run(["config", "set", "E2E_LOCK_WAIT", "1"])
        let changelog = try await e2e.run(["changelog"])
        let version = try await e2e.run(["--version"])

        #expect(changelog.exitCode == 0)
        #expect(!changelog.stderr.contains("project usages are at"))
        for result in [outside, set, version] {
            #expect(result.exitCode == 0)
            #expect(result.stderr == "")
        }
    }
}
