import Foundation

enum ExecCommand {
    typealias Runner = @Sendable ([String]) async throws -> Int32
    typealias StatusWriter = @Sendable (String) -> Void

    /// A phase of a run; the raw value is its name in the trace, status lines and error messages.
    enum Phase: String, Codable {
        case preflight, sync, clear, execute, pull
    }

    /// The exit code ssh keeps for its own failures, such as a host it cannot reach.
    private static let sshConnectionFailed: Int32 = 255

    struct PhaseFailure: Error, Equatable, CustomStringConvertible {
        let phase: Phase
        let exitCode: Int32

        var description: String { "\(phase.rawValue) failed (exit \(exitCode))" }
    }

    enum PhaseOutcome {
        case succeeded(exitCode: Int32)
        case failed(any Error)
        case interrupted(Interrupted)
    }

    struct PhaseResult {
        let phase: Phase
        let outcome: PhaseOutcome
    }

    enum ExecuteOutcome {
        case exited(Int32)
        case failed(any Error, projectExitCode: Int32? = nil)

        var projectExitCode: Int32? {
            switch self {
            case let .exited(code): code
            case let .failed(_, code): code
            }
        }

        fileprivate var commandResult: Result<Int32, any Error> {
            switch self {
            case let .exited(code): .success(code)
            case let .failed(error, _): .failure(error)
            }
        }
    }

    struct ExecuteInvocation {
        let argv: [String]
        let run: @Sendable () async throws -> ExecuteOutcome
    }

    enum HistoryOutcome {
        case notAttempted
        case saved(HostPath)
        case failed(RunHistory.SaveFailure)
    }

    struct RunResult {
        fileprivate let startedAt: Date
        fileprivate(set) var execute: ExecuteOutcome?
        fileprivate(set) var phases: [PhaseResult] = []
        fileprivate(set) var history: HistoryOutcome = .notAttempted
        fileprivate(set) var lockError: (any Error)?
        fileprivate(set) var interruption: Interrupted?

        var projectExitCode: Int32? { execute?.projectExitCode }
    }

    static func run(
        _ projectCommand: [String],
        config: RunConfig,
        clearWorkerOut: Bool = true,
        runID: String = RunHistory.newRunID(),
        keepTmp: Bool,
        runner: @escaping Runner = ProcessRunner.runInOwnProcessGroup,
        execute: ExecuteInvocation? = nil,
        lock: ((Interruption) throws -> WorkerLock.Holder)? = nil,
        history: RunHistory? = nil,
        interruption: Interruption = Interruption(),
        traceSink: any TraceSink = NoopTraceSink(),
        statusWriter: @escaping StatusWriter = defaultStatusWriter,
        beforeUnlock: (RunResult) -> Void = { _ in }
    ) async -> RunResult {
        var result = RunResult(startedAt: Date())

        func record(_ phase: Phase, _ command: Result<Int32, any Error>) -> PhaseOutcome {
            let outcome: PhaseOutcome
            switch (command, interruption.signal) {
            case let (.success(code), _) where phase == .execute:
                outcome = .succeeded(exitCode: code)
            case let (_, signal?):
                outcome = .interrupted(Interrupted(signal: signal))
            case (.success(0), nil):
                outcome = .succeeded(exitCode: 0)
            case let (.success(code), nil):
                outcome = .failed(PhaseFailure(phase: phase, exitCode: code))
            case let (.failure(error), nil):
                outcome = .failed(error)
            }
            result.phases.append(PhaseResult(phase: phase, outcome: outcome))
            return outcome
        }

        func runSubprocess(
            _ phase: Phase, _ argv: [String], ignoringFailure: Bool = false
        ) async -> PhaseOutcome {
            let progress = PhaseProgress(phase, verbose: config.printCommand, traceSink: traceSink, statusWriter: statusWriter)
            let command = await progress.run(argv, with: runner)
            let outcome = record(phase, command)
            progress.finish(command, ignoringFailure: ignoringFailure)
            return outcome
        }

        /// Connects to the worker; when ssh cannot, runs the worker's start command once and connects once more.
        func preflight() async throws {
            try interruption.check()
            let progress = PhaseProgress(.preflight, verbose: config.printCommand, traceSink: traceSink, statusWriter: statusWriter)
            let connect = SSHRsync.preflightArgs(config: config.base)
            var command = await progress.run(connect, with: runner)
            if case .success(sshConnectionFailed) = command, interruption.signal == nil, let start = config.workerStart,
               await startWorker(start, progress: progress) {
                command = await progress.run(connect, with: runner)
            }
            let outcome = record(.preflight, command)
            progress.finish(command)
            switch outcome {
            case .succeeded: return
            case let .interrupted(error): throw error
            case let .failed(error): throw error
            }
        }

        /// Whether the start command says the worker is ready.
        func startWorker(_ start: WorkerStart, progress: PhaseProgress) async -> Bool {
            guard start.hostname == config.ssh.hostname else {
                statusWriter("[e2e] worker unreachable; \(ConfigKey.workerStart.rawValue) starts \(start.hostname ?? "no named worker"), "
                    + "not \(config.ssh.hostname), so it was not run")
                return false
            }
            statusWriter("[e2e] worker unreachable, running \(ConfigKey.workerStart.rawValue)")
            let result = await progress.run(start.command.words, with: runner)
            guard interruption.signal == nil else { return false }
            switch result {
            case .success(0):
                return true
            case let .success(code):
                statusWriter("[e2e] \(ConfigKey.workerStart.rawValue) failed (exit \(code))")
            case let .failure(error):
                statusWriter("[e2e] \(ConfigKey.workerStart.rawValue) could not run: \(error)")
            }
            return false
        }

        func requirePhase(_ phase: Phase, _ argv: [String]) async throws {
            try interruption.check()
            switch await runSubprocess(phase, argv) {
            case .succeeded: return
            case let .interrupted(error): throw error
            case let .failed(error): throw error
            }
        }

        do {
            try await preflight()

            try interruption.check()
            let lockHolder: WorkerLock.Holder?
            do {
                lockHolder = try lock?(interruption)
            } catch {
                result.lockError = error
                throw error
            }
            defer { lockHolder?.release(onForcedEnd: statusWriter) }

            try await requirePhase(.sync, SSHRsync.syncArgs(config: config))
            if clearWorkerOut {
                try await requirePhase(.clear, SSHRsync.clearArgs(config: config))
            }

            try interruption.check()
            let invocation: ExecuteInvocation
            if let execute {
                invocation = execute
            } else {
                let argv = SSHRsync.executeArgs(config: config, projectCommand: projectCommand, runID: runID, keepTmp: keepTmp)
                invocation = ExecuteInvocation(argv: argv) { .exited(try await runner(argv)) }
            }
            let progress = PhaseProgress(.execute, verbose: config.printCommand, traceSink: traceSink, statusWriter: statusWriter)
            progress.commandStarted(invocation.argv)
            let executeOutcome: ExecuteOutcome
            do {
                executeOutcome = try await runExecute(
                    invocation.run,
                    endArgs: { ProjectCommandGroup.endArgs(config: config, runID: runID, signal: $0, keepTmp: keepTmp) },
                    runner: runner,
                    interruption: interruption,
                    statusWriter: statusWriter
                )
            } catch {
                executeOutcome = .failed(error)
            }
            result.execute = executeOutcome
            let commandResult = executeOutcome.commandResult
            _ = record(.execute, commandResult)
            progress.commandEnded(invocation.argv, commandResult)
            progress.finish(commandResult)

            try interruption.check()
            _ = await runSubprocess(.pull, SSHRsync.pullArgs(config: config), ignoringFailure: execute == nil && result.projectExitCode != 0)

            try interruption.check()
            if let history {
                do {
                    let folder = try history.save(startedAt: result.startedAt, id: runID)
                    result.history = .saved(folder)
                    statusWriter("[e2e] run folder: \(folder.path)")
                } catch {
                    result.history = .failed(error)
                }
            }
            // Ordinary exec reports completion here when the CLI can forward the project status.
            beforeUnlock(result)
        } catch {
            // The phase or lock already recorded its failure. An observed signal takes precedence.
            result.interruption = interruption.signal.map { Interrupted(signal: $0) } ?? (error as? Interrupted)
        }
        return result
    }

    static func reportCompletion(
        of result: RunResult, exitCode: Int32, traceSink: any TraceSink, statusWriter: StatusWriter
    ) {
        let elapsed = durationMs(since: result.startedAt)
        let note: TraceEvent.Note? = switch result.lockError {
        case nil, is Interrupted: nil
        case is WorkerLock.Busy: .workerBusy
        default: .lockFailed
        }
        emit(.processExit, exitCode: exitCode, durationMs: elapsed, note: note, traceSink: traceSink)
        statusWriter("[e2e] total runtime \(formatDuration(ms: elapsed))")
    }

    /// Reports a phase, and each command it runs, to the trace and the status lines.
    private struct PhaseProgress {
        let phase: Phase
        let startedAt: Date
        let verbose: Bool
        let traceSink: any TraceSink
        let statusWriter: StatusWriter

        init(_ phase: Phase, verbose: Bool, traceSink: any TraceSink, statusWriter: @escaping StatusWriter) {
            self.phase = phase
            self.startedAt = Date()
            self.verbose = verbose
            self.traceSink = traceSink
            self.statusWriter = statusWriter
            emit(.phaseStart, phase: phase, traceSink: traceSink)
            statusWriter("[e2e] \(phase.rawValue)...")
        }

        func run(_ argv: [String], with runner: Runner) async -> Result<Int32, any Error> {
            commandStarted(argv)
            let result: Result<Int32, any Error>
            do {
                result = .success(try await runner(argv))
            } catch {
                result = .failure(error)
            }
            commandEnded(argv, result)
            return result
        }

        func commandStarted(_ argv: [String]) {
            if verbose {
                statusWriter("[e2e] $ \(ShellWords(argv).line)")
            }
            emit(.commandStart, phase: phase, argv: argv, traceSink: traceSink)
        }

        func commandEnded(_ argv: [String], _ result: Result<Int32, any Error>) {
            switch result {
            case let .success(exitCode):
                emit(.commandExit, phase: phase, argv: argv, exitCode: exitCode, traceSink: traceSink)
            case let .failure(error):
                emit(.commandError, phase: phase, argv: argv, note: .errorText("\(error)"), traceSink: traceSink)
            }
        }

        func finish(_ result: Result<Int32, any Error>, ignoringFailure: Bool = false) {
            let duration = durationMs(since: startedAt)
            let action: String
            switch result {
            case let .success(exitCode):
                let note: TraceEvent.Note? = exitCode == 0 ? nil : ignoringFailure ? .ignoredDueToProjectCommandFailure : .failed
                emit(.phaseEnd, phase: phase, exitCode: exitCode, durationMs: duration, note: note, traceSink: traceSink)
                action = exitCode == 0 || phase == .execute || ignoringFailure ? "completed in" : "failed after"
            case .failure:
                let note: TraceEvent.Note = ignoringFailure ? .ignoredDueToProjectCommandFailure : .error
                emit(.phaseEnd, phase: phase, durationMs: duration, note: note, traceSink: traceSink)
                action = ignoringFailure ? "error ignored after" : "errored after"
            }
            statusWriter("[e2e] \(phase.rawValue) \(action) \(formatDuration(ms: duration))")
        }
    }

    /// Runs the execute command where cancelling the run cannot reach it, and returns its exit code.
    /// On an interrupt it ends the project command's process group on the worker, with SIGTERM and then SIGKILL,
    /// and returns once the execute command exits; when it does not, it cancels the execute command.
    private static func runExecute(
        _ execute: @escaping @Sendable () async throws -> ExecuteOutcome,
        endArgs: @escaping @Sendable (String) -> [String],
        runner: @escaping Runner,
        interruption: Interruption,
        statusWriter: @escaping StatusWriter
    ) async throws -> ExecuteOutcome {
        let finished = Latch()
        let execution = Task {
            defer { finished.set() }
            return try await execute()
        }
        while !finished.isSet {
            if let signal = interruption.signal {
                await Task {
                    statusWriter("[e2e] \(Interrupted.name(signal)) received, ending the project command on the worker...")
                    for (endSignal, grace) in [("TERM", 10.0), ("KILL", 5.0)] {
                        _ = try? await runner(endArgs(endSignal))
                        if await finished.waitUntilSet(seconds: grace) {
                            statusWriter("[e2e] project command ended")
                            return
                        }
                    }
                    execution.cancel()
                    statusWriter("[e2e] project command did not end and may still run on the worker")
                }.value
                break
            }
            try? await Task.sleep(for: .milliseconds(20))
        }
        return try await execution.value
    }

    private static func emit(
        _ kind: TraceEvent.Kind,
        phase: Phase? = nil,
        argv: [String]? = nil,
        exitCode: Int32? = nil,
        durationMs: Int64? = nil,
        note: TraceEvent.Note? = nil,
        traceSink: any TraceSink
    ) {
        traceSink.emit(event: TraceEvent(
            kind: kind,
            phase: phase,
            argv: argv,
            exitCode: exitCode,
            durationMs: durationMs,
            note: note
        ))
    }

    private static func durationMs(since start: Date, until end: Date = Date()) -> Int64 {
        let milliseconds = (end.timeIntervalSince(start) * 1000.0).rounded()
        return max(0, Int64(milliseconds))
    }

    private static func formatDuration(ms: Int64) -> String {
        String(format: "%.2fs", Double(ms) / 1000.0)
    }

    static func defaultStatusWriter(_ line: String) {
        fputs("\(line)\n", stderr)
    }
}

/// A flag that is set once and polled.
private final class Latch: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false

    var isSet: Bool { lock.withLock { value } }

    func set() { lock.withLock { value = true } }

    /// Whether the flag is set within `seconds`.
    func waitUntilSet(seconds: Double) async -> Bool {
        let deadline = Date().addingTimeInterval(seconds)
        while !isSet && Date() < deadline {
            try? await Task.sleep(for: .milliseconds(20))
        }
        return isSet
    }
}
