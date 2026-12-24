import Foundation
import Testing

@Suite("Exec JSON End-to-End")
struct ExecJSONEndToEndTests {
    @Test(arguments: [0, 75, 130, 143, 255])
    func `each confirmed project status is reported independently of e2e success`(status: Int) async throws {
        let fixture = try Fixture()
        let project = "printf 'project stdout\\n'; printf 'project stderr\\n' >&2; printf 'from worker' > out/artifact.txt; exit \(status)"
        let result = try await fixture.run(
            ["--verbose", "--", "sh", "-c", project],
            extra: ["FAKE_PHASE_LOGS": "1", "FAKE_EXEC_SHELL": "/bin/zsh"]
        )
        let summary = try Self.summary(result)
        #expect(result.exitCode == 0)
        #expect(summary.projectExitCode == status)
        #expect(summary.error == nil)
        #expect(summary.phases == Self.phases(execute: status))
        #expect(summary.history == .init(status: "saved", message: nil))
        let runFolder = try #require(summary.runFolder)
        let artifact = URL(fileURLWithPath: runFolder).appendingPathComponent("artifact.txt")
        #expect(try String(contentsOf: artifact, encoding: .utf8) == "from worker")
        let lines = result.stderr.split(separator: "\n")
        for line in ["ssh preflight stdout", "rsync sync stdout", "rsync pull stdout", "project stdout", "project stderr"] {
            #expect(lines.contains(Substring(line)))
        }
        #expect(result.stderr.contains("[e2e] $ ssh"))
        #expect(result.stderr.contains("[e2e] $ rsync"))
    }

    @Test(arguments: ["symbolic link", "stdout device"])
    func `a trace aliased to stdout leaves exactly one JSON result`(alias: String) async throws {
        let fixture = try Fixture()
        let tracePath: String
        if alias == "symbolic link" {
            let link = fixture.harness.hostRoot.appendingPathComponent("trace-link")
            try FileManager.default.createSymbolicLink(at: link, withDestinationURL: fixture.harness.stdoutFile)
            tracePath = link.path
        } else {
            tracePath = "/dev/stdout"
        }

        let result = try await fixture.run(["--", "exit", "255"], extra: ["E2E_TRACE_FILE": tracePath])
        let summary = try Self.summary(result)
        #expect(result.exitCode == 0)
        #expect(summary.projectExitCode == 255)
        #expect(summary.error == nil)
        #expect(result.stderr.contains("skipping trace because E2E_TRACE_FILE points to stdout"))
    }

    @Test(arguments: ["invalid port", "missing host root"])
    func `a parsed run reports config errors before any phase`(problem: String) async throws {
        let fixture = try Fixture()
        let extra = problem == "invalid port"
            ? ["E2E_SSH_PORT": "word"]
            : ["E2E_HOST_ROOT": fixture.harness.hostRoot.appendingPathComponent("missing").path]
        let result = try await fixture.run(["--", "true"], extra: extra)
        let summary = try Self.summary(result)
        let missingRoot = fixture.harness.hostRoot.appendingPathComponent("missing").path
        let message = problem == "invalid port"
            ? "set E2E_SSH_PORT to a valid integer (current: 'word')"
            : "E2E_HOST_ROOT does not exist: \(missingRoot)"
        #expect(result.exitCode == 1)
        #expect(summary.error?.code == "configFailed")
        #expect(summary.error?.message == message)
        #expect(summary.projectExitCode == nil)
        #expect(summary.runFolder == nil)
        #expect(summary.phases == [])
        #expect(summary.history == .init(status: "notAttempted", message: nil))
        #expect(result.stderr == (problem == "invalid port" ? "error: config: \(message)\n" : "error: \(message)\n"))
    }

    @Test(arguments: ["preflight", "lock", "sync", "clear"])
    func `a failure before execute reports the attempted phases and subprocess status`(failed: String) async throws {
        let fixture = try Fixture()
        let result = try await fixture.run(["--", "true"], extra: ["FAKE_FAIL_PHASE": failed, "FAKE_FAIL_CODE": "71"])
        let summary = try Self.summary(result)
        #expect(result.exitCode == 1)
        #expect(summary.error?.code == (failed == "lock" ? "lockFailed" : "phaseFailed"))
        #expect(summary.error?.exitCode == 71)
        #expect(summary.error?.phase == (failed == "lock" ? nil : failed))
        let attempted = switch failed {
        case "preflight": ["preflight"]
        case "lock": ["preflight"]
        case "sync": ["preflight", "sync"]
        default: ["preflight", "sync", "clear"]
        }
        #expect(summary.phases.map(\.phase) == attempted)
        #expect(summary.phases.map(\.status) == attempted.map { $0 == failed ? "failed" : "succeeded" })
        #expect(summary.phases.map(\.exitCode) == attempted.map { $0 == failed ? 71 : 0 })
        #expect(summary.projectExitCode == nil)
        #expect(summary.runFolder == nil)
        #expect(summary.history == .init(status: "notAttempted", message: nil))
        #expect(result.stderr.contains(failed == "lock" ? "could not lock the screen (exit 71)" : "\(failed) failed (exit 71)"))
    }

    @Test(arguments: [false, true])
    func `a held screen yields a retryable refusal, whatever the holder's worker root`(otherRoot: Bool) async throws {
        let fixture = try Fixture()
        let first = try EndToEndHarness()
        let release = fixture.workerRoot.appendingPathComponent("release-first")
        let lockBase = fixture.workerRoot.deletingLastPathComponent().path
        let holderRoot = otherRoot ? "/another/worker/root" : fixture.workerRoot.path
        let firstRun = try first.start(["exec", "--", "true"], environment: [
            "E2E_WORKER_ROOT": holderRoot, "FAKE_LOCK_BASE": lockBase, "FAKE_EXEC_WAIT_FILE": release.path,
        ])
        defer { try? Data().write(to: release) }
        try await Self.waitUntil { try first.fakeCallsSoFar().contains { $0.phase == "execute" } }

        let result = try await fixture.run(["--", "true"])
        let summary = try Self.summary(result)
        #expect(result.exitCode == 75)
        #expect(summary.error?.code == "workerBusy")
        #expect(summary.error?.kind == "temporary")
        #expect(summary.error?.held == "screen")
        #expect(summary.error?.holder?.hasPrefix("run on \(holderRoot) since 20") == true)
        #expect(summary.error?.holder?.contains(" from host ") == true)
        #expect(summary.projectExitCode == nil)
        #expect(summary.runFolder == nil)
        #expect(summary.phases == [.init(phase: "preflight", status: "succeeded", exitCode: 0)])
        #expect(summary.history == .init(status: "notAttempted", message: nil))
        #expect(result.stderr.contains("error: worker busy:"))
        try Data().write(to: release)
        #expect(try await firstRun.finish().exitCode == 0)
    }

    @Test(arguments: [SIGINT, SIGTERM])
    func `host interruption takes priority over a confirmed project status`(signal: Int32) async throws {
        let fixture = try Fixture()
        let started = fixture.workerRoot.appendingPathComponent("started")
        let running = try fixture.harness.start(
            ["exec", "--json", "--", "sh", "-c", "echo $$ > started; exec sleep 15"],
            environment: fixture.environment
        )
        try await Self.waitUntil {
            guard let text = try? String(contentsOf: started, encoding: .utf8) else { return false }
            return Int32(text.trimmingCharacters(in: .whitespacesAndNewlines)) != nil
        }
        running.send(signal, toProcessGroup: signal == SIGINT)
        let result = try await running.finish()
        let summary = try Self.summary(result)
        #expect(result.exitCode == 128 + signal)
        #expect(summary.error?.code == "interrupted")
        #expect(summary.error?.signal == Int(signal))
        #expect(summary.projectExitCode == 143)
        #expect(summary.runFolder == nil)
        #expect(summary.phases == Array(Self.phases(execute: 143).dropLast()))
        #expect(summary.history == .init(status: "notAttempted", message: nil))
        #expect(result.stderr.contains("error: interrupted by \(signal == SIGINT ? "SIGINT" : "SIGTERM")"))
    }

    @Test
    func `a signal during lock release keeps the confirmed status and saved history`() async throws {
        let fixture = try Fixture()
        let releaseGate = fixture.workerRoot.appendingPathComponent("closing-lock")
        let running = try fixture.harness.start(
            ["exec", "--json", "--", "sh", "-c", "printf 'saved artifact' > out/artifact.txt; exit 7"],
            environment: fixture.environment.merging(["FAKE_LOCK_RELEASE_GATE": releaseGate.path]) { _, new in new }
        )
        defer { try? FileManager.default.removeItem(at: releaseGate) }
        try await Self.waitUntil { FileManager.default.fileExists(atPath: releaseGate.path) }
        running.send(SIGTERM)
        // Give the host's dispatch source time to deliver the signal while SSH is still gated.
        try await Task.sleep(for: .milliseconds(100))
        try FileManager.default.removeItem(at: releaseGate)

        let result = try await running.finish()
        let summary = try Self.summary(result)
        #expect(result.exitCode == 143)
        #expect(summary.error?.code == "interrupted")
        #expect(summary.error?.signal == 15)
        #expect(summary.projectExitCode == 7)
        #expect(summary.phases == Self.phases(execute: 7))
        #expect(summary.history == .init(status: "saved", message: nil))
        let runFolder = try #require(summary.runFolder)
        let artifact = URL(fileURLWithPath: runFolder).appendingPathComponent("artifact.txt")
        #expect(try String(contentsOf: artifact, encoding: .utf8) == "saved artifact")
    }

    @Test
    func `clear can be skipped and flags after the separator reach the project`() async throws {
        let fixture = try Fixture()
        let result = try await fixture.run(["--no-clear-out", "--", "printf", "%s\\n", "--help", "--json"])
        let summary = try Self.summary(result)
        #expect(result.exitCode == 0)
        #expect(summary.projectExitCode == 0)
        #expect(summary.phases == Self.phases(execute: 0).filter { $0.phase != "clear" })
        #expect(result.stderr.contains("\n--help\n--json\n"))

        let ordinary = try await fixture.harness.run(
            ["exec", "--", "printf", "%s\\n", "--json", "--help"], environment: fixture.environment
        )
        #expect(ordinary.exitCode == 0)
        #expect(ordinary.stdout == "--json\n--help\n")
    }

    @Test(arguments: [
        (["--json", "--help"], 0, "usage: e2e exec"),
        (["--json", "--dry-run", "--", "true"], 2, "--json and --dry-run"),
        (["-n", "--json", "--", "true"], 2, "--json and --dry-run"),
        (["--json", "--"], 2, "missing project command"),
        (["--json", "true"], 2, "missing '--' separator"),
    ])
    func `help and argument errors keep their usual streams`(arguments: [String], status: Int32, diagnostic: String) async throws {
        let fixture = try Fixture()
        let result = try await fixture.harness.run(["exec"] + arguments, environment: fixture.environment)
        #expect(result.exitCode == status)
        #expect(result.stdout.isEmpty)
        #expect(result.stderr.contains(diagnostic))
    }

    @Test(arguments: ["before", "midway", "after", "wrong-token"])
    func `execute reports a transport loss or unconfirmed status and still pulls`(control: String) async throws {
        let fixture = try Fixture()
        let result = try await fixture.run(
            ["--", "sh", "-c", "printf 'execute output\\n' >&2; exit 75"],
            extra: ["FAKE_EXEC_CONTROL": control]
        )
        let summary = try Self.summary(result)
        let unconfirmed = control == "wrong-token"
        #expect(result.exitCode == 1)
        #expect(summary.error?.code == (unconfirmed ? "executeUnconfirmed" : "transportLost"))
        #expect(summary.error?.phase == "execute")
        #expect(summary.error?.exitCode == (unconfirmed ? nil : 255))
        #expect(summary.projectExitCode == (control == "after" ? 75 : nil))
        if control != "after" {
            #expect(summary.error?.message.contains("verify the project command's state") == true
                || summary.error?.message.contains("Verify the project command's state") == true)
        }
        #expect(summary.phases.map(\.phase) == ["preflight", "sync", "clear", "execute", "pull"])
        #expect(summary.phases.map(\.status) == ["succeeded", "succeeded", "succeeded", "failed", "succeeded"])
        #expect(summary.history == .init(status: "saved", message: nil))
    }

    @Test(arguments: [0, 9])
    func `pull failure keeps the confirmed project status and saves the host out snapshot`(status: Int) async throws {
        let fixture = try Fixture()
        try FileManager.default.createDirectory(at: fixture.hostOut, withIntermediateDirectories: false)
        let oldArtifact = fixture.hostOut.appendingPathComponent("previous.txt")
        try "from previous pull".write(to: oldArtifact, atomically: true, encoding: .utf8)

        let result = try await fixture.run(["--", "exit", String(status)], extra: ["FAKE_FAIL_PHASE": "pull", "FAKE_FAIL_CODE": "23"])
        let summary = try Self.summary(result)
        #expect(result.exitCode == 1)
        #expect(summary.projectExitCode == status)
        #expect(summary.error?.code == "phaseFailed")
        #expect(summary.error?.phase == "pull")
        #expect(summary.error?.exitCode == 23)
        #expect(summary.phases.last == .init(phase: "pull", status: "failed", exitCode: 23))
        #expect(summary.history == .init(status: "saved", message: nil))
        let runFolder = try #require(summary.runFolder)
        let snapshot = URL(fileURLWithPath: runFolder).appendingPathComponent("previous.txt")
        #expect(try String(contentsOf: snapshot, encoding: .utf8) == "from previous pull")
    }

    @Test(arguments: ["history", "pull", "execute"])
    func `history failure preserves the earlier outcomes and names host out after successful pull`(firstFailure: String) async throws {
        let fixture = try Fixture()
        let blocked = fixture.harness.hostRoot.appendingPathComponent("history-file")
        try Data().write(to: blocked)
        var overrides = ["E2E_HISTORY_DIR": blocked.path]
        if firstFailure != "history" { overrides["FAKE_FAIL_PHASE"] = "pull" }
        if firstFailure == "execute" { overrides["FAKE_EXEC_CONTROL"] = "after" }

        let result = try await fixture.run(
            ["--", "sh", "-c", "printf 'retrieved artifact' > out/artifact.txt; exit 9"],
            extra: overrides
        )
        let summary = try Self.summary(result)
        #expect(result.exitCode == 1)
        #expect(summary.projectExitCode == 9)
        let code = switch firstFailure {
        case "execute": "transportLost"
        case "pull": "phaseFailed"
        default: "historyFailed"
        }
        #expect(summary.error?.code == code)
        #expect(summary.runFolder == nil)
        #expect(summary.history.status == "failed")
        #expect(summary.history.message?.contains("run folder") == true)
        if firstFailure != "history" {
            #expect(summary.phases.last == .init(phase: "pull", status: "failed", exitCode: 1))
            #expect(summary.history.message?.contains("Host out still holds the pulled files") == false)
        } else {
            #expect(summary.history.message?.contains(fixture.hostOut.path) == true)
            #expect(summary.error?.message.contains(fixture.hostOut.path) == true)
            #expect(result.stderr.contains(fixture.hostOut.path))
            let artifact = fixture.hostOut.appendingPathComponent("artifact.txt")
            #expect(try String(contentsOf: artifact, encoding: .utf8) == "retrieved artifact")
        }
    }

    private static func waitUntil(_ ready: () throws -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(30)
        while ContinuousClock.now < deadline {
            if try ready() { return }
            try await Task.sleep(for: .milliseconds(20))
        }
        try #require(try ready(), "The fixture project did not reach its gate")
    }

    private static func summary(_ result: EndToEndHarness.Result) throws -> Summary {
        try #require(result.stdout.hasSuffix("\n"))
        try #require(result.stdout.utf8.filter { $0 == 0x0A }.count == 1)
        let bytes = Data(result.stdout.utf8)
        let fields = try #require(JSONSerialization.jsonObject(with: bytes) as? [String: Any])
        #expect(Set(fields.keys) == ["resultVersion", "projectExitCode", "runFolder", "phases", "history", "error"])
        let summary = try JSONDecoder().decode(Summary.self, from: bytes)
        #expect(summary.resultVersion == 1)
        return summary
    }

    private static func phases(execute: Int) -> [Summary.Phase] {
        [
            .init(phase: "preflight", status: "succeeded", exitCode: 0),
            .init(phase: "sync", status: "succeeded", exitCode: 0),
            .init(phase: "clear", status: "succeeded", exitCode: 0),
            .init(phase: "execute", status: "succeeded", exitCode: execute),
            .init(phase: "pull", status: "succeeded", exitCode: 0),
        ]
    }

    private struct Fixture {
        let harness: EndToEndHarness
        let workerRoot: URL
        let hostOut: URL
        let environment: [String: String]

        init() throws {
            harness = try EndToEndHarness()
            let sandbox = harness.hostRoot.deletingLastPathComponent()
            workerRoot = sandbox.appendingPathComponent("worker-root")
            let workerOut = workerRoot.appendingPathComponent("out")
            hostOut = sandbox.appendingPathComponent("host-out")
            try FileManager.default.createDirectory(at: workerOut, withIntermediateDirectories: true)
            environment = [
                "E2E_WORKER_ROOT": workerRoot.path, "E2E_WORKER_OUT": workerOut.path, "E2E_HOST_OUT": hostOut.path,
                "FAKE_EXEC_ON_HOST": "1", "FAKE_PULL_ON_HOST": "1",
            ]
        }

        func run(_ arguments: [String], extra: [String: String] = [:]) async throws -> EndToEndHarness.Result {
            try await harness.run(["exec", "--json"] + arguments, environment: environment.merging(extra) { _, new in new })
        }
    }

    private struct Summary: Decodable {
        struct Phase: Decodable, Equatable {
            let phase: String
            let status: String
            let exitCode: Int?
        }

        struct History: Decodable, Equatable {
            let status: String
            let message: String?
        }

        struct Failure: Decodable {
            let code: String
            let kind: String?
            let held: String?
            let holder: String?
            let phase: String?
            let exitCode: Int?
            let signal: Int?
            let message: String
        }

        let resultVersion: Int
        let projectExitCode: Int?
        let runFolder: String?
        let phases: [Phase]
        let history: History
        let error: Failure?
    }
}
