import Foundation
import Testing
@testable import e2e

/// Runner outcomes the compiled-binary tests cannot produce: a runner that throws, two failing phases in one run,
/// and a signal at a chosen moment.
/// Phase order and single-phase exit codes are covered end to end in `EndToEndTests`.
@Suite("Exec Command")
struct ExecCommandSuite {
    private struct SpawnError: Error, CustomStringConvertible {
        var description: String { "spawn failed" }
    }

    private final class Recorder: TraceSink, @unchecked Sendable {
        private let lock = NSLock()
        private var recordedEvents: [TraceEvent] = []
        private var recordedStatus: [String] = []
        private var recordedArguments: [String] = []

        var events: [TraceEvent] { lock.withLock { recordedEvents } }
        var status: [String] { lock.withLock { recordedStatus } }
        var lastArguments: [String] { lock.withLock { recordedArguments } }

        func emit(event: TraceEvent) {
            lock.withLock { recordedEvents.append(event) }
        }

        func write(status line: String) {
            lock.withLock { recordedStatus.append(line) }
        }

        func record(arguments: [String]) {
            lock.withLock { recordedArguments.append(arguments.last ?? "") }
        }

        /// Trace events as `kind phase exitCode note`, with `-` for absent values.
        var trace: [String] {
            events.map { event in
                [event.kind.rawValue, event.phase?.rawValue ?? "-", event.exitCode.map(String.init) ?? "-", event.note?.wireValue ?? "-"]
                    .joined(separator: " ")
            }
        }

        /// Status lines with durations replaced by `N`.
        var statusShape: [String] {
            status.map { $0.replacingOccurrences(of: #"\d+\.\d\ds"#, with: "Ns", options: .regularExpression) }
        }
    }

    private let ssh = "ssh -p 22 -o ConnectTimeout=5 -o BatchMode=yes -o StrictHostKeyChecking=accept-new"

    private static let execute = "cd '/worker/project' && { echo 'r1' $$ > \"/tmp/e2e-lock-$(id -u)/db69646f0ab2741e.execute\" || :; } 2>/dev/null && 'run-tests'"
    private static let endTerm = "{ read r p < \"/tmp/e2e-lock-$(id -u)/db69646f0ab2741e.execute\" && [ \"$r\" = 'r1' ] && kill -s TERM -- -\"$p\"; } 2>/dev/null"

    /// Runs `run-tests` where every command exits 0 except execute and pull, which answer `project` and `pull`.
    /// A nil outcome makes the runner throw `SpawnError`. A command whose last argument is `interruptAt` delivers
    /// SIGINT while it runs; an interrupted execute then exits 143 once it is ended with TERM.
    private func runExec(
        project: Int32?,
        pull: Int32?,
        printCommand: Bool = false,
        interruptAt: String? = nil,
        executeOutcome: ExecCommand.ExecuteOutcome? = nil
    ) async throws -> (exitCode: Result<Int32, any Error>, result: ExecCommand.RunResult, recorder: Recorder) {
        let config = try loadedRunConfig(["E2E_PRINT_COMMAND": printCommand ? "1" : "0"])
        let recorder = Recorder()
        let interruption = Interruption()
        let ended = AsyncStream<Void>.makeStream()
        let runner: ExecCommand.Runner = { argv in
            recorder.record(arguments: argv)
            if argv.last == interruptAt {
                interruption.receive(SIGINT)
                if argv.last == Self.execute {
                    for await _ in ended.stream {}
                    return 143
                }
            }
            if argv.last == Self.endTerm {
                ended.continuation.finish()
            }
            let outcome: Int32?
            switch argv.last {
            case Self.execute: outcome = project
            case "/host/out/": outcome = pull
            default: outcome = 0
            }
            guard let outcome else { throw SpawnError() }
            return outcome
        }
        let execute = executeOutcome.map { outcome in
            ExecCommand.ExecuteInvocation(argv: ["confirmed-command"]) {
                if interruptAt == "confirmed-command" { interruption.receive(SIGINT) }
                return outcome
            }
        }
        let result = await ExecCommand.run(
            ["run-tests"],
            config: config,
            runID: "r1",
            runner: runner,
            execute: execute,
            interruption: interruption,
            traceSink: recorder,
            statusWriter: { recorder.write(status: $0) }
        )
        do {
            let exitCode = try CLI.finishOrdinaryExec(
                result,
                interruption: interruption,
                traceSink: recorder,
                statusWriter: { recorder.write(status: $0) }
            )
            return (.success(exitCode), result, recorder)
        } catch {
            return (.failure(error), result, recorder)
        }
    }

    @Test
    func `execute can report a project status alongside a transport error`() async throws {
        let (_, result, _) = try await runExec(project: nil, pull: 31, executeOutcome: .failed(SpawnError(), projectExitCode: 255))

        #expect(result.projectExitCode == 255)
        let failures = result.phases.compactMap { phase -> String? in
            guard case let .failed(error) = phase.outcome else { return nil }
            return "\(phase.phase.rawValue): \(error)"
        }
        #expect(failures == ["execute: spawn failed", "pull: pull failed (exit 31)"])
    }

    @Test
    func `an observed signal preserves a completed execute outcome`() async throws {
        let (exitCode, result, _) = try await runExec(
            project: nil, pull: 31, interruptAt: "confirmed-command", executeOutcome: .exited(23)
        )

        #expect(throws: Interrupted(signal: SIGINT)) { try exitCode.get() }
        #expect(result.projectExitCode == 23)
        #expect(result.phases.map(\.phase) == [.preflight, .sync, .clear, .execute])
        guard case let .succeeded(code) = try #require(result.phases.last).outcome else {
            Issue.record("Expected execute to complete before the run ended")
            return
        }
        #expect(code == 23)
    }

    @Test(arguments: [Int32(31), nil])
    func `a failed pull remains visible when the project command failed`(pull: Int32?) async throws {
        let (exitCode, result, recorder) = try await runExec(project: 11, pull: pull)

        #expect(try exitCode.get() == 11)
        #expect(result.projectExitCode == 11)
        #expect(result.phases.map(\.phase) == [.preflight, .sync, .clear, .execute, .pull])
        guard case let .failed(error) = try #require(result.phases.last).outcome else {
            Issue.record("Expected a failed pull")
            return
        }
        #expect(String(describing: error) == (pull == nil ? "spawn failed" : "pull failed (exit 31)"))
        #expect(recorder.trace.last == "process_exit - 11 -")
        #expect(recorder.trace.dropLast().last == "phase_end pull \(pull.map(String.init) ?? "-") ignored_due_to_project_command_failure")
    }

    @Test
    func `a execute that throws still pulls, then exits one`() async throws {
        let (exitCode, _, recorder) = try await runExec(project: nil, pull: 0)

        #expect(throws: SpawnError.self) { try exitCode.get() }
        #expect(recorder.lastArguments.suffix(2) == [Self.execute, "/host/out/"])
        #expect(recorder.trace.suffix(9) == [
            "phase_start execute - -",
            "command_start execute - -",
            "command_error execute - spawn failed",
            "phase_end execute - error",
            "phase_start pull - -",
            "command_start pull - -",
            "command_exit pull 0 -",
            "phase_end pull 0 -",
            "process_exit - 1 -",
        ])
    }

    @Test
    func `a pull that throws after project command success fails the run`() async throws {
        let (exitCode, _, recorder) = try await runExec(project: 0, pull: nil)

        #expect(throws: SpawnError.self) { try exitCode.get() }
        #expect(recorder.trace.suffix(3) == [
            "command_error pull - spawn failed",
            "phase_end pull - error",
            "process_exit - 1 -",
        ])
    }

    @Test
    func `status lines name each phase and report execute as completed whatever its exit code`() async throws {
        let (exitCode, result, recorder) = try await runExec(project: 23, pull: 0)

        #expect(try exitCode.get() == 23)
        guard case let .succeeded(code) = try #require(result.phases.first { $0.phase == .execute }).outcome else {
            Issue.record("Expected execute to complete")
            return
        }
        #expect(code == 23)
        #expect(recorder.statusShape == [
            "[e2e] preflight...",
            "[e2e] preflight completed in Ns",
            "[e2e] sync...",
            "[e2e] sync completed in Ns",
            "[e2e] clear...",
            "[e2e] clear completed in Ns",
            "[e2e] execute...",
            "[e2e] execute completed in Ns",
            "[e2e] pull...",
            "[e2e] pull completed in Ns",
            "[e2e] total runtime Ns",
        ])
    }

    @Test
    func `print command shows each command after its phase starts`() async throws {
        let (_, _, recorder) = try await runExec(project: 0, pull: 0, printCommand: true)

        #expect(recorder.statusShape.filter { !$0.contains(" in Ns") && !$0.contains("runtime") } == [
            "[e2e] preflight...",
            "[e2e] $ \(ssh) builder@vm.local 'echo ok'",
            "[e2e] sync...",
            "[e2e] $ rsync --exclude /e2e-history/ --exclude /out/ -az --delete --mkpath --exclude /e2e-history/ --exclude /out/ -e '\(ssh)' /host/project/ builder@vm.local:/worker/project/",
            "[e2e] clear...",
            "[e2e] $ \(ssh) builder@vm.local \"rm -rf '/worker/project/out' && mkdir -p '/worker/project/out'\"",
            "[e2e] execute...",
            "[e2e] $ \(ssh) builder@vm.local 'cd '\\''/worker/project'\\'' && { echo '\\''r1'\\'' $$ > \"/tmp/e2e-lock-$(id -u)/db69646f0ab2741e.execute\" || :; } 2>/dev/null && '\\''run-tests'\\'''",
            "[e2e] pull...",
            "[e2e] $ rsync -az --delete --mkpath -e '\(ssh)' builder@vm.local:/worker/project/out/ /host/out/",
        ])
    }

    @Test
    func `a signal during sync ends the run before the next phase with 128 plus the signal`() async throws {
        let (exitCode, result, recorder) = try await runExec(project: 0, pull: 0, interruptAt: "builder@vm.local:/worker/project/")

        #expect(throws: Interrupted(signal: SIGINT)) { try exitCode.get() }
        #expect(result.phases.map(\.phase) == [.preflight, .sync])
        guard case let .interrupted(error) = try #require(result.phases.last).outcome else {
            Issue.record("Expected interrupted sync")
            return
        }
        #expect(error.signal == SIGINT)
        #expect(recorder.trace.suffix(3) == [
            "command_exit sync 0 -",
            "phase_end sync 0 -",
            "process_exit - 130 -",
        ])
    }

    @Test
    func `a signal during execute ends the project command on the worker and skips pull`() async throws {
        let (exitCode, _, recorder) = try await runExec(project: 0, pull: 0, interruptAt: Self.execute)

        #expect(throws: Interrupted(signal: SIGINT)) { try exitCode.get() }
        #expect(recorder.lastArguments.suffix(2) == [Self.execute, Self.endTerm])
        #expect(recorder.trace.suffix(5) == [
            "phase_start execute - -",
            "command_start execute - -",
            "command_exit execute 143 -",
            "phase_end execute 143 failed",
            "process_exit - 130 -",
        ])
        #expect(recorder.statusShape.suffix(5) == [
            "[e2e] execute...",
            "[e2e] SIGINT received, ending the project command on the worker...",
            "[e2e] project command ended",
            "[e2e] execute completed in Ns",
            "[e2e] total runtime Ns",
        ])
    }
}
