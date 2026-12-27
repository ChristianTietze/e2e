import Foundation
import Testing
@testable import e2e

@Suite("Confirmed Execute")
struct ConfirmedExecuteTests {
    private let fixture: Fixture

    init() throws {
        fixture = try Fixture()
    }

    @Test(arguments: [
        (["exit", "0"], Int32(0)),
        (["exit", "75"], 75),
        (["exit", "130"], 130),
        (["exit", "143"], 143),
        (["exec", "sh", "-c", "exit 255"], 255),
    ] as [([String], Int32)])
    func `exit and exec in the project shell leave the wrapper able to confirm the status`(
        project: [String], status: Int32
    ) async throws {
        let invocation = fixture.invocation(project)
        #expect(Array(invocation.argv.dropLast().suffix(3)) == ["-tt", "-T", "runner@vm.local"])

        guard case let .exited(confirmed) = try await invocation.run() else {
            Issue.record("Expected the worker to confirm the project shell's status")
            return
        }
        #expect(confirmed == status)
    }

    @Test(arguments: ["/bin/sh", "/bin/zsh"], [false, true])
    func `the project shell stops on error and the wrapper confirms its status`(shell: String, inheritedErrexit: Bool) async throws {
        let enableErrexit = inheritedErrexit ? "" : "set -e; "
        let invocation = fixture.invocation(
            ["eval", enableErrexit + "printf 'started\\n'; false; printf 'unexpected\\n'"],
            shell: shell, errexit: inheritedErrexit
        )

        let outcome = try await invocation.run()
        let log = try String(contentsOf: fixture.projectLog, encoding: .utf8)
        #expect(log == "started\n")
        guard case let .exited(status) = outcome else {
            Issue.record("Expected the wrapper to confirm the project shell's failure")
            return
        }
        #expect(status == 1)
    }

    @Test
    func `a failed worker root setup leaves the project status unknown`() async throws {
        try FileManager.default.removeItem(at: fixture.workerRoot)
        let invocation = fixture.invocation(["printf", "project started"])

        guard case let .failed(error, status) = try await invocation.run() else {
            Issue.record("Expected a setup failure")
            return
        }
        #expect(error as? ExecCommand.PhaseFailure == .init(phase: .execute, exitCode: 1))
        #expect(status == nil)
        let log = try String(contentsOf: fixture.projectLog, encoding: .utf8)
        #expect(log.contains("cd:"))
        #expect(!log.contains("project started"))
    }

    @Test
    func `both project streams remain live without contaminating the completion record`() async throws {
        let release = fixture.workerRoot.appendingPathComponent("finish")
        let project = """
            printf '%s' "$FAKE_EXEC_COMPLETION_RECORD"
            printf '%s' "$FAKE_EXEC_COMPLETION_RECORD" >&2
            head -c 4194305 /dev/zero | tr '\\000' x
            printf '\\nstdout live\\n'
            printf 'stderr live\\n' >&2
            attempts=0
            while [ ! -e finish ] && [ "$attempts" -lt 2000 ]; do
                sleep 0.02
                attempts=$((attempts+1))
            done
            printf 'unterminated'
            exec sh -c 'exit 7'
            """
        let invocation = fixture.invocation(["sh", "-c", project])
        let running = Task { try await invocation.run() }
        defer { try? Data().write(to: release) }
        let liveLog: Data = try await waitFor {
            guard let data = try? Data(contentsOf: fixture.projectLog),
                  data.range(of: Data("stdout live\nstderr live\n".utf8)) != nil
            else { return nil }
            return data
        }
        #expect(liveLog.count > 4 * 1024 * 1024)
        let forgedLines = String(decoding: liveLog.prefix(180), as: UTF8.self).split(separator: "\n")
        let first = try #require(forgedLines.first)
        #expect(first.hasPrefix("e2e-exec-v1 project "))
        #expect(first.hasSuffix(" 255"))
        #expect(Array(forgedLines.prefix(2)) == [first, first])
        try Data().write(to: release)

        guard case let .exited(status) = try await running.value else {
            Issue.record("Expected a confirmed status despite both log streams printing fake completion records")
            return
        }
        #expect(status == 7)
        let finalLog = try String(contentsOf: fixture.projectLog, encoding: .utf8)
        #expect(finalLog.hasSuffix("stderr live\nunterminated"))
    }

    @Test
    func `the relay can disconnect before completion while the project is still running`() async throws {
        let invocation = fixture.invocation(
            ["sh", "-c", "printf '%s\\n' $$ > project.pid; echo started >&2; exec sleep 30"],
            control: "before"
        )

        let outcome = try await invocation.run()
        let pid = try await projectPID()
        defer { kill(pid, SIGKILL) }
        #expect(EndToEndHarness.isRunning(pid))
        guard case let .failed(error, status) = outcome else {
            Issue.record("Expected a transport failure")
            return
        }
        #expect(error as? SSHRsync.ConfirmedExecuteError == .transportLost)
        #expect(status == nil)
    }

    @Test(arguments: [("midway", nil), ("after", Int32(75)), ("overflow-disconnect", nil)])
    func `a disconnect preserves status only after one complete record`(mode: String, expected: Int32?) async throws {
        let invocation = fixture.invocation(["exit", "75"], control: mode)

        guard case let .failed(error, status) = try await invocation.run() else {
            Issue.record("Expected a transport failure")
            return
        }
        #expect(error as? SSHRsync.ConfirmedExecuteError == .transportLost)
        #expect(status == expected)
    }

    @Test(arguments: ["missing", "duplicate", "wrong-token", "wrong-kind", "out-of-range", "setup-zero", "no-final-newline", "extra", "overflow"])
    func `a clean SSH exit cannot confirm a malformed control stream`(mode: String) async throws {
        let invocation = fixture.invocation(["exit", "75"], control: mode)

        guard case let .failed(error, status) = try await invocation.run() else {
            Issue.record("Expected an unconfirmed execute")
            return
        }
        #expect(error as? SSHRsync.ConfirmedExecuteError == .unconfirmed)
        #expect(status == nil)
    }

    @Test(arguments: ["/bin/sh", "/bin/zsh"])
    func `the worker lock becomes available after a project ignoring TERM has stopped`(shell: String) async throws {
        let project = ["eval", #"sh -c 'trap "" TERM; exec >/dev/null 2>&1; echo $$ > project.pid; exec sleep 30'"#]
        let runID = "confirmed-run"
        let interruption = Interruption()
        let invocation = fixture.invocation(project, runID: runID, shell: shell)
        let config = fixture.config
        let lockArgs = fixture.command(WorkerLock.args(config: config.base, claim: .run(config.workerRoot), holder: "fixture"))
        let runner = fixture.runner
        let running = Task {
            await ExecCommand.run(
                project, config: config, runID: runID, keepTmp: false, runner: runner, execute: invocation,
                lock: { try WorkerLock.acquire(lockArgs, interruption: $0) },
                interruption: interruption, statusWriter: { _ in }
            )
        }
        let pid = try await projectPID()
        defer { if EndToEndHarness.isRunning(pid) { kill(pid, SIGKILL) } }
        let path = fixture.lockPath
        let lockStatus = try await ProcessRunner.runInOwnProcessGroup(["/usr/bin/lockf", "-ks", "-t", "0", path, "true"])
        #expect(lockStatus == 75)
        #expect(EndToEndHarness.isRunning(pid))
        let observer = Task {
            try await ProcessRunner.runInOwnProcessGroup([
                "/usr/bin/lockf", "-ks", "-t", "22", path, "sh", "-c",
                "case $(/bin/ps -o stat= -p \"$1\") in ''|Z*) exit 0;; *) exit 13;; esac", "check", String(pid),
            ])
        }
        interruption.receive(SIGTERM)

        let observedStatus = try await observer.value
        #expect(observedStatus == 0)
        let result = await running.value
        #expect(result.interruption?.signal == SIGTERM)
        #expect(result.projectExitCode == nil)
        #expect(result.phases.map(\.phase) == [.preflight, .sync, .clear, .execute])
    }

    private func projectPID() async throws -> pid_t {
        let path = fixture.workerRoot.appendingPathComponent("project.pid")
        return try await waitFor {
            let text = try? String(contentsOf: path, encoding: .utf8)
            return text.flatMap { pid_t($0.trimmingCharacters(in: .whitespacesAndNewlines)) }
        }
    }

    private func waitFor<Value>(_ read: () -> Value?) async throws -> Value {
        let deadline = ContinuousClock.now + .seconds(30)
        while ContinuousClock.now < deadline {
            if let value = read() { return value }
            try await Task.sleep(for: .milliseconds(20))
        }
        return try #require(read(), "The project did not publish its output in time")
    }

    private struct Fixture {
        private let harness: EndToEndHarness
        let workerRoot: URL
        let projectLog: URL
        let config: RunConfig
        private let environment: [String]

        init() throws {
            harness = try EndToEndHarness()
            let scratch = harness.hostRoot.deletingLastPathComponent()
            workerRoot = scratch.appendingPathComponent("worker's root")
            projectLog = scratch.appendingPathComponent("project.log")
            try FileManager.default.createDirectory(at: workerRoot, withIntermediateDirectories: false)
            config = try RunConfig(ConfigLoader.load(ConfigSources(project: ProjectDirectory(containing: harness.hostRoot.path), environment: [
                "E2E_SSH_HOST": "vm.local", "E2E_SSH_USER": "runner", "E2E_SSH_OPTS": "-tt",
                "E2E_WORKER_ROOT": workerRoot.path, "E2E_WORKER_OUT": workerRoot.appendingPathComponent("out").path,
                "E2E_HOST_ROOT": harness.hostRoot.path, "E2E_HOST_OUT": scratch.appendingPathComponent("host-out").path,
            ])))
            environment = [
                "/usr/bin/env", "-i",
                "PATH=\(EndToEndHarness.fixturesDirectory.path):\(ProcessInfo.processInfo.environment["PATH"] ?? "")",
                "FAKE_LOCK_BASE=\(scratch.path)", "FAKE_EXEC_ON_HOST=1", "FAKE_EXEC_LOG=\(projectLog.path)",
            ]
        }

        var lockPath: String {
            let scratch = harness.hostRoot.deletingLastPathComponent()
            return scratch.appendingPathComponent("e2e-lock-\(getuid())/\(WorkerLock.screenFileName).lock").path
        }

        func command(_ argv: [String]) -> [String] { environment + argv }

        var runner: ExecCommand.Runner {
            let environment = environment
            return { try await ProcessRunner.runInOwnProcessGroupToStderr(environment + $0) }
        }

        func invocation(
            _ project: [String], control: String = "", runID: String = "confirmed-run",
            shell: String = "sh", errexit: Bool = false
        ) -> ExecCommand.ExecuteInvocation {
            let prefix = environment + [
                "FAKE_EXEC_CONTROL=\(control)", "FAKE_EXEC_SHELL=\(shell)", "FAKE_EXEC_ERREXIT=\(errexit ? 1 : 0)",
                "sh", "-c", "exec \"$@\" 2>\"$FAKE_EXEC_LOG\"", "capture-project-log",
            ]
            return SSHRsync.confirmedExecute(config: config, projectCommand: project, runID: runID, keepTmp: false) {
                try await ProcessRunner.runCapturingControl(prefix + $0)
            }
        }
    }
}
