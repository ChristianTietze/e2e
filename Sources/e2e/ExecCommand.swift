import Foundation

enum ExecCommand {
    typealias Runner = @Sendable ([String]) async throws -> Int32
    typealias StatusWriter = @Sendable (String) -> Void

    /// A phase of a run; the raw value is its name in the trace, status lines and error messages.
    enum Phase: String, Codable {
        case preflight, sync, clear, execute, pull
    }

    struct PhaseFailure: Error, Equatable, CustomStringConvertible {
        let phase: Phase
        let exitCode: Int32

        var description: String { "\(phase.rawValue) failed (exit \(exitCode))" }
    }

    static func run(
        _ projectCommand: [String],
        config: E2EConfig,
        clearWorkerOut: Bool = true,
        runID: String = RunHistory.newRunID(),
        runner: @escaping Runner = ProcessRunner.runInOwnProcessGroup,
        lock: ((Interruption) throws -> WorkerLock.Holder)? = nil,
        history: RunHistory? = nil,
        interruption: Interruption = Interruption(),
        traceSink: any TraceSink = NoopTraceSink(),
        statusWriter: @escaping StatusWriter = defaultStatusWriter
    ) async throws -> Int32 {
        let runStartedAt = Date()
        do {
            try interruption.check()
            try await runRequired(
                SSHRsync.preflightArgs(config: config),
                phase: .preflight,
                printCommand: config.printCommand,
                runner: runner,
                traceSink: traceSink,
                statusWriter: statusWriter
            )

            try interruption.check()
            let lockHolder = try lock?(interruption)
            defer { lockHolder?.release() }

            try interruption.check()
            try await runRequired(
                SSHRsync.syncArgs(config: config),
                phase: .sync,
                printCommand: config.printCommand,
                runner: runner,
                traceSink: traceSink,
                statusWriter: statusWriter
            )

            if clearWorkerOut {
                try interruption.check()
                try await runRequired(
                    SSHRsync.clearArgs(config: config),
                    phase: .clear,
                    printCommand: config.printCommand,
                    runner: runner,
                    traceSink: traceSink,
                    statusWriter: statusWriter
                )
            }

            try interruption.check()
            let executeCommand = SSHRsync.executeArgs(config: config, projectCommand: projectCommand, runID: runID)
            let executeStartedAt = Date()
            emit(.phaseStart, phase: .execute, traceSink: traceSink)
            statusWriter("[e2e] \(Phase.execute.rawValue)...")
            if config.printCommand {
                statusWriter("[e2e] $ \(ShellWords(executeCommand).line)")
            }
            emit(.commandStart, phase: .execute, argv: executeCommand, traceSink: traceSink)

            let projectExitCode: Int32?
            let executeError: Error?
            do {
                let exitCode = try await runExecute(
                    executeCommand,
                    endArgs: { ProjectCommandGroup.endArgs(config: config, runID: runID, signal: $0) },
                    runner: runner,
                    interruption: interruption,
                    statusWriter: statusWriter
                )
                projectExitCode = exitCode
                executeError = nil
                emit(.commandExit, phase: .execute, argv: executeCommand, exitCode: exitCode, traceSink: traceSink)
                let phaseDurationMs = durationMs(since: executeStartedAt)
                emit(
                    .phaseEnd,
                    phase: .execute,
                    exitCode: exitCode,
                    durationMs: phaseDurationMs,
                    note: exitCode == 0 ? nil : .failed,
                    traceSink: traceSink
                )
                statusWriter("[e2e] execute completed in \(formatDuration(ms: phaseDurationMs))")
            } catch {
                projectExitCode = nil
                executeError = error
                emit(.commandError, phase: .execute, argv: executeCommand, note: .errorText("\(error)"), traceSink: traceSink)
                let phaseDurationMs = durationMs(since: executeStartedAt)
                emit(.phaseEnd, phase: .execute, durationMs: phaseDurationMs, note: .error, traceSink: traceSink)
                statusWriter("[e2e] execute errored after \(formatDuration(ms: phaseDurationMs))")
            }

            try interruption.check()
            let pullCommand = SSHRsync.pullArgs(config: config)
            let pullPhaseStartedAt = Date()
            emit(.phaseStart, phase: .pull, traceSink: traceSink)
            statusWriter("[e2e] \(Phase.pull.rawValue)...")
            if config.printCommand {
                statusWriter("[e2e] $ \(ShellWords(pullCommand).line)")
            }
            emit(.commandStart, phase: .pull, argv: pullCommand, traceSink: traceSink)
            var pullFailure: Error?
            do {
                let pullExitCode = try await runner(pullCommand)
                emit(.commandExit, phase: .pull, argv: pullCommand, exitCode: pullExitCode, traceSink: traceSink)
                let pullPhaseDurationMs = durationMs(since: pullPhaseStartedAt)
                if projectExitCode == 0 && pullExitCode != 0 {
                    emit(.phaseEnd, phase: .pull, exitCode: pullExitCode, durationMs: pullPhaseDurationMs, note: .failed, traceSink: traceSink)
                    statusWriter("[e2e] pull failed after \(formatDuration(ms: pullPhaseDurationMs))")
                    pullFailure = PhaseFailure(phase: .pull, exitCode: pullExitCode)
                } else {
                    let note: TraceEvent.Note? = pullExitCode != 0 ? .ignoredDueToProjectCommandFailure : nil
                    emit(.phaseEnd, phase: .pull, exitCode: pullExitCode, durationMs: pullPhaseDurationMs, note: note, traceSink: traceSink)
                    statusWriter("[e2e] pull completed in \(formatDuration(ms: pullPhaseDurationMs))")
                }
            } catch {
                emit(.commandError, phase: .pull, argv: pullCommand, note: .errorText("\(error)"), traceSink: traceSink)
                let pullPhaseDurationMs = durationMs(since: pullPhaseStartedAt)
                if projectExitCode == 0 {
                    emit(.phaseEnd, phase: .pull, durationMs: pullPhaseDurationMs, note: .error, traceSink: traceSink)
                    statusWriter("[e2e] pull errored after \(formatDuration(ms: pullPhaseDurationMs))")
                    pullFailure = error
                } else {
                    emit(.phaseEnd, phase: .pull, durationMs: pullPhaseDurationMs, note: .ignoredDueToProjectCommandFailure, traceSink: traceSink)
                    statusWriter("[e2e] pull error ignored after \(formatDuration(ms: pullPhaseDurationMs))")
                }
            }
            try interruption.check()
            if let history {
                do {
                    statusWriter("[e2e] run folder: \(try history.save(startedAt: runStartedAt, id: runID).path)")
                } catch {
                    if pullFailure == nil && executeError == nil && projectExitCode == 0 {
                        throw error
                    }
                    statusWriter("[e2e] \(error)")
                }
            }
            if let pullFailure {
                throw pullFailure
            }

            if let executeError {
                throw executeError
            }
            let processExitCode = projectExitCode ?? 1
            let totalDurationMs = durationMs(since: runStartedAt)
            emit(.processExit, exitCode: processExitCode, durationMs: totalDurationMs, traceSink: traceSink)
            statusWriter("[e2e] total runtime \(formatDuration(ms: totalDurationMs))")
            return processExitCode
        } catch {
            let error: any Error = interruption.signal.map { Interrupted(signal: $0) } ?? error
            let totalDurationMs = durationMs(since: runStartedAt)
            emit(.processExit, exitCode: processExitCode(for: error), durationMs: totalDurationMs, traceSink: traceSink)
            statusWriter("[e2e] total runtime \(formatDuration(ms: totalDurationMs))")
            throw error
        }
    }

    private static func runRequired(
        _ command: [String],
        phase: Phase,
        printCommand: Bool = false,
        runner: Runner,
        traceSink: any TraceSink,
        statusWriter: StatusWriter
    ) async throws {
        let phaseStartedAt = Date()
        emit(.phaseStart, phase: phase, traceSink: traceSink)
        statusWriter("[e2e] \(phase.rawValue)...")
        if printCommand {
            statusWriter("[e2e] $ \(ShellWords(command).line)")
        }
        emit(.commandStart, phase: phase, argv: command, traceSink: traceSink)
        let exitCode: Int32
        do {
            exitCode = try await runner(command)
        } catch {
            emit(.commandError, phase: phase, argv: command, note: .errorText("\(error)"), traceSink: traceSink)
            let phaseDurationMs = durationMs(since: phaseStartedAt)
            emit(.phaseEnd, phase: phase, durationMs: phaseDurationMs, note: .error, traceSink: traceSink)
            statusWriter("[e2e] \(phase.rawValue) errored after \(formatDuration(ms: phaseDurationMs))")
            throw error
        }
        emit(.commandExit, phase: phase, argv: command, exitCode: exitCode, traceSink: traceSink)
        let phaseDurationMs = durationMs(since: phaseStartedAt)
        guard exitCode == 0 else {
            emit(.phaseEnd, phase: phase, exitCode: exitCode, durationMs: phaseDurationMs, note: .failed, traceSink: traceSink)
            statusWriter("[e2e] \(phase.rawValue) failed after \(formatDuration(ms: phaseDurationMs))")
            throw PhaseFailure(phase: phase, exitCode: exitCode)
        }
        emit(.phaseEnd, phase: phase, exitCode: exitCode, durationMs: phaseDurationMs, traceSink: traceSink)
        statusWriter("[e2e] \(phase.rawValue) completed in \(formatDuration(ms: phaseDurationMs))")
    }

    private static func processExitCode(for error: Error) -> Int32 {
        if let phaseFailure = error as? PhaseFailure {
            return phaseFailure.exitCode
        }
        if error is WorkerLock.Busy {
            return WorkerLock.busyExitCode
        }
        if let lockFailure = error as? WorkerLock.Failure {
            return lockFailure.exitCode
        }
        if let interrupted = error as? Interrupted {
            return interrupted.exitCode
        }
        return 1
    }

    /// Runs the execute command where cancelling the run cannot reach it, and returns its exit code.
    /// On an interrupt it ends the project command's process group on the worker, with SIGTERM and then SIGKILL,
    /// and returns once the execute command exits; when it does not, it cancels the execute command.
    private static func runExecute(
        _ command: [String],
        endArgs: @escaping @Sendable (String) -> [String],
        runner: @escaping Runner,
        interruption: Interruption,
        statusWriter: @escaping StatusWriter
    ) async throws -> Int32 {
        let finished = Latch()
        let execution = Task {
            defer { finished.set() }
            return try await runner(command)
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

    private static func defaultStatusWriter(_ line: String) {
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
