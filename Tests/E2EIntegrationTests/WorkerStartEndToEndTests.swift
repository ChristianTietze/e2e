import Foundation
import Testing

@Suite("Worker start End-to-End")
struct WorkerStartEndToEndTests {
    private static let runPhases = ["lock", "sync", "clear", "execute", "pull"]

    private let e2e: EndToEndHarness
    private let workerUp: URL
    private let starts: URL
    private let script: URL

    init() throws {
        e2e = try EndToEndHarness(includeDefaultWorkerLogin: false)
        workerUp = e2e.home.appendingPathComponent("worker-up")
        starts = e2e.home.appendingPathComponent("starts")
        script = e2e.home.appendingPathComponent("start worker")
    }

    /// Sets the start command in the worker file: a script that notes its arguments and then runs `body`.
    private func useStartCommand(_ body: String) throws {
        try e2e.write("#!/bin/sh\necho \"called $*\" >> '\(starts.path)'\n\(body)\n", to: "~/start worker")
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
        try e2e.write(
            "E2E_SSH_HOST=vm.local\nE2E_SSH_USER=runner\nE2E_WORKER_START=\"'\(script.path)' 'the vm'\"\n",
            to: "~/.config/e2e/worker.env"
        )
    }

    private var bringsWorkerUp: String { "touch '\(workerUp.path)'" }

    private func startCalls() throws -> [String] {
        guard FileManager.default.fileExists(atPath: starts.path) else { return [] }
        return try String(contentsOf: starts, encoding: .utf8).split(separator: "\n").map(String.init)
    }

    private func run(_ arguments: [String], environment: [String: String] = [:]) async throws -> EndToEndHarness.Result {
        try await e2e.run(arguments, environment: environment.merging(["FAKE_WORKER_UP_FILE": workerUp.path]) { given, _ in given })
    }

    @Test
    func `exec starts an unreachable worker once and then runs`() async throws {
        try useStartCommand(bringsWorkerUp)

        let result = try await run(["exec", "--", "make"])

        #expect(result.exitCode == 0)
        #expect(try startCalls() == ["called the vm"])
        #expect(result.phases == ["preflight", "preflight"] + Self.runPhases)
        #expect(result.stderr.contains("[e2e] worker unreachable, running E2E_WORKER_START\n"))
    }

    @Test
    func `provision starts an unreachable worker once and then runs`() async throws {
        try useStartCommand(bringsWorkerUp)
        try e2e.write("true\n", to: "setup.sh")

        let result = try await run(["provision", "--script", "setup.sh"])

        #expect(result.exitCode == 0)
        #expect(try startCalls() == ["called the vm"])
    }

    @Test
    func `a reachable worker is not started`() async throws {
        try useStartCommand(bringsWorkerUp)
        try Data().write(to: workerUp)

        let result = try await run(["exec", "--", "make"])

        #expect(result.exitCode == 0)
        #expect(try startCalls() == [])
        #expect(result.phases == ["preflight"] + Self.runPhases)
    }

    @Test
    func `a failed start ends the run before sync with ssh's exit code`() async throws {
        try useStartCommand("echo 'switched off on purpose' >&2; exit 3")

        let result = try await run(["exec", "--", "make"])

        #expect(result.exitCode == 255)
        #expect(result.phases == ["preflight"])
        #expect(try startCalls() == ["called the vm"])
        #expect(result.stderr.contains("switched off on purpose\n[e2e] E2E_WORKER_START failed (exit 3)\n"))
    }

    @Test
    func `a worker still unreachable after the start ends the run without a second start`() async throws {
        try useStartCommand("true")

        let result = try await run(["exec", "--", "make"])

        #expect(result.exitCode == 255)
        #expect(result.phases == ["preflight", "preflight"])
        #expect(try startCalls() == ["called the vm"])
    }

    @Test
    func `the start belongs to the one preflight phase in the trace and the JSON result`() async throws {
        try useStartCommand("echo starting; " + bringsWorkerUp)

        let result = try await run(["exec", "--json", "--", "make"], environment: ["FAKE_EXEC_ON_HOST": "1", "E2E_WORKER_ROOT": e2e.hostRoot.path, "E2E_WORKER_OUT": e2e.hostRoot.path + "/out"])

        let preflight = result.normalizedTrace.prefix { $0.phase == "preflight" }
        #expect(preflight.map(\.kind) == [
            "phase_start", "command_start", "command_exit", "command_start", "command_exit", "command_start", "command_exit", "phase_end",
        ])
        #expect(preflight.compactMap(\.exitCode) == [255, 0, 0, 0])
        let json = try #require(try JSONSerialization.jsonObject(with: Data(result.stdout.utf8)) as? [String: Any])
        let phases = try #require(json["phases"] as? [[String: Any]])
        #expect(phases.compactMap { $0["phase"] as? String }.filter { $0 == "preflight" } == ["preflight"])
    }

    @Test
    func `a preflight that failed for another reason than ssh starts nothing`() async throws {
        try useStartCommand(bringsWorkerUp)

        let result = try await e2e.run(["exec", "--", "make"], environment: ["FAKE_FAIL_PHASE": "preflight", "FAKE_FAIL_CODE": "1"])

        #expect(result.exitCode == 1)
        #expect(try startCalls() == [])
    }

    @Test
    func `an empty value in the environment turns the start off`() async throws {
        try useStartCommand(bringsWorkerUp)

        let result = try await run(["exec", "--", "make"], environment: ["E2E_WORKER_START": ""])

        #expect(result.exitCode == 255)
        #expect(try startCalls() == [])
    }

    @Test(arguments: ["e2e/project.env", "e2e/local.env", ".e2e.env", "environment"])
    func `only the worker file can name a start command`(place: String) async throws {
        try useStartCommand(bringsWorkerUp)
        try e2e.write("E2E_SSH_HOST=vm.local\nE2E_SSH_USER=runner\n", to: "~/.config/e2e/worker.env")
        let line = "E2E_WORKER_START='\(script.path)'"
        if place != "environment" { try e2e.write(line + "\n", to: place) }

        let result = try await run(["exec", "--", "make"], environment: place == "environment" ? ["E2E_WORKER_START": "'\(script.path)'"] : [:])

        #expect(result.exitCode == 255)
        #expect(try startCalls() == [])
    }

    @Test
    func `another worker than the worker file's is not started`() async throws {
        try useStartCommand(bringsWorkerUp)

        let result = try await run(["exec", "--", "make"], environment: ["E2E_SSH_HOST": "other.local"])

        #expect(result.exitCode == 255)
        #expect(result.phases == ["preflight"])
        #expect(try startCalls() == [])
        #expect(result.stderr.contains(
            "[e2e] worker unreachable; E2E_WORKER_START starts vm.local, not other.local, so it was not run\n"
        ))
    }

    @Test
    func `ui start starts an unreachable worker once and keeps stdout to its reply`() async throws {
        try useStartCommand("echo starting; " + bringsWorkerUp)

        let result = try await run(["ui", "start", "--bundle-id", "test"], environment: ["FAKE_UI_REPLY": #"{"session": "abc"}"#])

        #expect(result.exitCode == 0)
        #expect(try startCalls() == ["called the vm"])
        #expect(result.phases == ["probe", "ui"])
        #expect(result.stdout == "{\"session\": \"abc\"}\n")
    }

    @Test
    func `ui start does not start a reachable worker`() async throws {
        try useStartCommand(bringsWorkerUp)
        try Data().write(to: workerUp)

        let result = try await run(["ui", "start", "--bundle-id", "test"])

        #expect(result.exitCode == 0)
        #expect(try startCalls() == [])
    }

    @Test
    func `ui start without a start command connects only once`() async throws {
        try useStartCommand(bringsWorkerUp)

        let result = try await run(["ui", "start", "--bundle-id", "test"], environment: ["E2E_WORKER_START": ""])

        #expect(result.exitCode == 255)
        #expect(result.phases == ["ui"])
    }

    @Test
    func `a failed start ends ui start with ssh's exit code before a session begins`() async throws {
        try useStartCommand("exit 3")

        let result = try await run(["ui", "start", "--bundle-id", "test"])

        #expect(result.exitCode == 255)
        #expect(result.phases == ["probe"])
        #expect(result.stdout == "")
        #expect(result.stderr.contains("[e2e] E2E_WORKER_START failed (exit 3)\n"))
        #expect(!result.stderr.contains("Starting worker session"))
    }

    @Test(arguments: [["check"], ["status"]])
    func `ui check and status start nothing and name ui start`(action: [String]) async throws {
        try useStartCommand(bringsWorkerUp)

        let result = try await run(["ui"] + action)

        #expect(result.exitCode == 255)
        #expect(try startCalls() == [])
        #expect(result.stderr.hasSuffix("[e2e] `e2e ui start` starts the worker\n"))
    }

    @Test
    func `calls in a session, lock status and doctor start nothing`() async throws {
        try useStartCommand(bringsWorkerUp)
        let session = String(repeating: "a", count: 32)

        for arguments in [["ui", "--session", session, "observe"], ["lock", "status"], ["doctor"]] {
            _ = try await run(arguments)
        }

        #expect(try startCalls() == [])
    }

    @Test
    func `an interrupt during the start ends ui start`() async throws {
        try useStartCommand("sleep 30")

        let running = try e2e.start(["ui", "start", "--bundle-id", "test"], environment: ["FAKE_WORKER_UP_FILE": workerUp.path])
        let deadline = Date().addingTimeInterval(20)
        while try startCalls().isEmpty, Date() < deadline { try await Task.sleep(for: .milliseconds(20)) }
        running.send(SIGTERM)
        let result = try await running.finish()

        #expect(result.exitCode == 143)
        #expect(result.phases == ["probe"])
    }

    @Test
    func `config set writes the start command to the worker file only`() async throws {
        let workerFile = e2e.home.appendingPathComponent(".config/e2e/worker.env")

        let local = try await e2e.run(["config", "set", "E2E_WORKER_START", "/bin/start"])
        let worker = try await e2e.run(["config", "set", "--env-file", workerFile.path, "E2E_WORKER_START", "/bin/start"])

        #expect(local.exitCode == 1)
        #expect(local.stderr.contains("'E2E_WORKER_START' belongs in ~/.config/e2e/worker.env"))
        #expect(worker.exitCode == 0)
        #expect(try String(contentsOf: workerFile, encoding: .utf8) == "E2E_WORKER_START=/bin/start\n")
    }

    @Test
    func `an interrupt during the start ends the run`() async throws {
        try useStartCommand("sleep 30")

        let running = try e2e.start(["exec", "--", "make"], environment: ["FAKE_WORKER_UP_FILE": workerUp.path])
        let deadline = Date().addingTimeInterval(20)
        while try startCalls().isEmpty, Date() < deadline { try await Task.sleep(for: .milliseconds(20)) }
        running.send(SIGTERM)
        let result = try await running.finish()

        #expect(result.exitCode == 143)
        #expect(result.phases == ["preflight"])
    }
}
