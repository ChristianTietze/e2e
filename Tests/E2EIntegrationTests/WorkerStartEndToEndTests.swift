import Foundation
import Testing
@testable import e2e

@Suite("Worker start End-to-End")
struct WorkerStartEndToEndTests {
    private static let session = String(repeating: "a", count: 32)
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
        #expect(result.stderr.contains("[e2e] ssh failed, running E2E_WORKER_START to start the worker\n"))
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
        #expect(result.stderr.contains("switched off on purpose\n"))
        #expect(result.stderr.hasSuffix("error: preflight failed (exit 255): E2E_WORKER_START failed (exit 3)\n"))
    }

    @Test
    func `a worker still unreachable after the start ends the run without a second start`() async throws {
        try useStartCommand("true")

        let result = try await run(["exec", "--", "make"])

        let ui = try await run(["ui", "start", "--bundle-id", "test"])

        #expect(result.exitCode == 255)
        #expect(result.phases == ["preflight", "preflight"])
        #expect(result.stderr.hasSuffix("error: preflight failed (exit 255): E2E_WORKER_START exited 0, but ssh still cannot connect\n"))
        #expect(ui.exitCode == 255)
        #expect(ui.stderr.hasSuffix("error: worker unreachable: E2E_WORKER_START exited 0, but ssh still cannot connect\n"))
        #expect(try startCalls() == ["called the vm", "called the vm"])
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

    @Test(arguments: ["e2e/project.env", "e2e/local.env", ".e2e.env", "the environment"])
    func `only the worker file can name a start command`(place: String) async throws {
        try useStartCommand(bringsWorkerUp)
        let line = "E2E_WORKER_START='\(script.path)'"
        if place != "the environment" { try e2e.write(line + "\n", to: place) }

        let result = try await run(["exec", "--", "make"], environment: place == "the environment" ? ["E2E_WORKER_START": script.path] : [:])

        #expect(result.exitCode == 1)
        #expect(result.phases == [])
        #expect(try startCalls() == [])
        #expect(result.stderr.contains("error: config: E2E_WORKER_START names a command that runs on this host, so it belongs in "))
        #expect(result.stderr.hasSuffix(place == "the environment" ? "remove it from environment\n" : "\(place)\n"))
    }

    @Test(arguments: [
        ("E2E_SSH_HOST=VM.local\nE2E_SSH_PORT=022\n", 0),
        ("", 255),
    ])
    func `the worker file's hostname and port are compared by value, and it must name a worker`(lines: String, exitCode: Int32) async throws {
        try useStartCommand(bringsWorkerUp)
        try e2e.write(lines + "E2E_WORKER_START=\"'\(script.path)'\"\n", to: "~/.config/e2e/worker.env")

        let result = try await run(["exec", "--", "make"], environment: ["E2E_SSH_HOST": "vm.local", "E2E_SSH_USER": "runner"])

        #expect(result.exitCode == exitCode)
        #expect(try startCalls().count == (exitCode == 0 ? 1 : 0))
    }

    @Test
    func `an env file named on the command line cannot name a start command`() async throws {
        try useStartCommand(bringsWorkerUp)
        try e2e.write("E2E_WORKER_START='\(script.path)'\n", to: "my.env")

        let result = try await run(["exec", "-e", "my.env", "--", "make"])

        #expect(result.exitCode == 1)
        #expect(try startCalls() == [])
    }

    @Test
    func `the worker file may be named as the env file`() async throws {
        try useStartCommand(bringsWorkerUp)

        let result = try await run(["exec", "-e", e2e.home.path + "/.config/e2e/worker.env", "--", "make"])

        #expect(result.exitCode == 0)
        #expect(try startCalls() == ["called the vm"])
    }

    @Test(arguments: ["bin/start", "start", "~/start", "NAME=value /bin/start"])
    func `a start command without an absolute path is refused`(command: String) async throws {
        let workerFile = e2e.home.appendingPathComponent(".config/e2e/worker.env").path
        try e2e.write("E2E_SSH_HOST=vm.local\nE2E_SSH_USER=runner\nE2E_WORKER_START=\(command)\n", to: "~/.config/e2e/worker.env")

        let exec = try await run(["exec", "--", "make"])
        let set = try await run(["config", "set", "-e", workerFile, "E2E_WORKER_START", command])

        #expect(exec.exitCode == 1)
        #expect(exec.stderr == "error: config: start E2E_WORKER_START with an absolute path, without ~ or variables (current: '\(command)')\n")
        #expect(set.exitCode == 1)
    }

    @Test(arguments: [
        (["exec", "--", "make"], ["E2E_SSH_HOST": "other.local"], "other.local port 22"),
        (["exec", "--", "make"], ["E2E_SSH_PORT": "2222"], "vm.local port 2222"),
        (["ui", "start", "--bundle-id", "test"], ["E2E_SSH_HOST": "other.local"], "other.local port 22"),
    ])
    func `another worker than the worker file's is not started`(
        arguments: [String], environment: [String: String], worker: String
    ) async throws {
        try useStartCommand(bringsWorkerUp)

        let result = try await run(arguments, environment: environment)

        #expect(result.exitCode == 255)
        #expect(result.phases == ["preflight"])
        #expect(try startCalls() == [])
        #expect(result.stderr.contains(
            "[e2e] ssh failed; E2E_WORKER_START was not run, since it starts vm.local port 22, not \(worker)\n"
        ))
    }

    @Test
    func `the start command's output stays out of exec's stdout`() async throws {
        try useStartCommand("echo starting; " + bringsWorkerUp)

        let result = try await run(["exec", "--", "make"])

        #expect(!result.stdout.contains("starting"))
        #expect(result.stderr.contains("starting\n"))
    }

    @Test
    func `a missing start command is named in the error`() async throws {
        try useStartCommand("true")
        try FileManager.default.removeItem(at: script)

        let result = try await run(["exec", "--", "make"])

        #expect(result.exitCode == 255)
        #expect(result.stderr.contains("error: preflight failed (exit 255): E2E_WORKER_START could not run: "))
    }

    @Test
    func `exec --json exits 1 after a failed start and names it in the error`() async throws {
        try useStartCommand("exit 3")

        let result = try await run(["exec", "--json", "--", "make"])

        #expect(result.exitCode == 1)
        let json = try #require(try JSONSerialization.jsonObject(with: Data(result.stdout.utf8)) as? [String: Any])
        let error = try #require(json["error"] as? [String: Any])
        #expect(error["exitCode"] as? Int == 255)
        #expect(error["message"] as? String == "preflight failed (exit 255): E2E_WORKER_START failed (exit 3)")
    }

    @Test
    func `a connection lost after preflight starts nothing`() async throws {
        try useStartCommand(bringsWorkerUp)
        try Data().write(to: workerUp)

        let result = try await run(["exec", "--", "make"], environment: ["FAKE_FAIL_PHASE": "execute", "FAKE_FAIL_CODE": "255"])

        #expect(result.exitCode == 255)
        #expect(try startCalls() == [])
    }

    @Test
    func `a dry run lists the start command and runs nothing`() async throws {
        try useStartCommand(bringsWorkerUp)

        let result = try await run(["exec", "--dry-run", "--", "make"])

        #expect(result.stderr.contains("[preflight, only if ssh fails] '\(script.path)' 'the vm'\n"))
        #expect(try startCalls() == [])
    }

    @Test(arguments: [["--bogus"], ["--idle", "5"], ["--bundle-id"], ["--bundle-id", "test", "extra"], ["--", "--bundle-id", "test"],
                      ["--bundle-id", "--bogus"], ["--bundle-id", "test", "--app", "/A.app"], ["--idle", "abc", "--bundle-id", "test"],
                      ["--idle", "0", "--bundle-id", "test"], ["--request-id", "", "--bundle-id", "test"],
                      ["--request-id", "a", "--request-id", "b", "--bundle-id", "test"]])
    func `a malformed ui start starts nothing`(operands: [String]) async throws {
        try useStartCommand(bringsWorkerUp)

        let result = try await run(["ui", "start"] + operands)

        #expect(result.exitCode == 2)
        #expect(result.phases == [])
        #expect(try startCalls() == [])
    }

    @Test
    func `ui start starts an unreachable worker once and keeps stdout to its reply`() async throws {
        try useStartCommand("echo starting; " + bringsWorkerUp)

        let result = try await run(["ui", "start", "--bundle-id", "test"], environment: ["FAKE_UI_REPLY": #"{"session": "abc"}"#])

        #expect(result.exitCode == 0)
        #expect(try startCalls() == ["called the vm"])
        #expect(result.phases == ["preflight", "preflight", "ui"])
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
        #expect(result.phases == ["preflight"])
        #expect(result.stdout == "")
        #expect(result.stderr.hasSuffix("error: worker unreachable: E2E_WORKER_START failed (exit 3)\n"))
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

    @Test(arguments: [
        (["ui", "--session", session, "observe"], 255),
        (["ui", "--session", session, "status"], 255),
        (["lock", "status"], 255),
        (["lock", "hold", "--", "true"], 255),
        (["doctor"], 1),
    ] as [([String], Int32)])
    func `calls in a session, lock and doctor start nothing`(arguments: [String], exitCode: Int32) async throws {
        try useStartCommand(bringsWorkerUp)

        let result = try await run(arguments)

        #expect(result.exitCode == exitCode)
        #expect(try startCalls() == [])
        #expect(result.stderr.contains("`e2e ui start` start") == (arguments == ["doctor"]))
    }

    @Test(arguments: ["'/Users/me/My Scripts/start' 'the vm'", "/bin/start 'a \"b\" \\c' #d", "/bin/start"])
    func `config set stores a start command that reads back the same`(command: String) async throws {
        let workerFile = e2e.home.appendingPathComponent(".config/e2e/worker.env").path
        try e2e.write("E2E_SSH_HOST=vm.local\nE2E_SSH_USER=runner\n", to: "~/.config/e2e/worker.env")

        let set = try await e2e.run(["config", "set", "-e", workerFile, "E2E_WORKER_START", command])
        let config = try await e2e.run(["config", "E2E_WORKER_START"])

        #expect(set.exitCode == 0)
        let shown = config.stdout.replacingOccurrences(of: " (from \(workerFile))\n", with: "")
        #expect(ShellWords(parsing: shown).words == ShellWords(parsing: command).words)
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

    @Test(arguments: [["exec", "--", "make"], ["ui", "start", "--bundle-id", "test"]], [SIGINT, SIGTERM])
    func `an interrupt during the start ends e2e and everything the start command runs`(arguments: [String], signal: Int32) async throws {
        let child = e2e.home.appendingPathComponent("child")
        try useStartCommand("(trap '' TERM INT; sleep 60; sleep 60) &\necho $! > '\(child.path)'\nwait")

        let running = try e2e.start(arguments, environment: ["FAKE_WORKER_UP_FILE": workerUp.path])
        let deadline = Date().addingTimeInterval(20)
        var pid: pid_t?
        while pid == nil, Date() < deadline {
            try await Task.sleep(for: .milliseconds(20))
            pid = (try? String(contentsOf: child, encoding: .utf8)).flatMap { pid_t($0.trimmingCharacters(in: .newlines)) }
        }
        running.send(signal)
        let result = try await running.finish()

        #expect(result.exitCode == 128 + signal)
        #expect(result.phases == ["preflight"])
        #expect(!EndToEndHarness.isRunning(try #require(pid)))
    }
}
