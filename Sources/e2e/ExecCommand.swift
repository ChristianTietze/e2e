import Foundation

enum ExecCommand {
    typealias Runner = ([String]) async throws -> Int32
    typealias StatusWriter = (String) -> Void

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
        _ guestCommand: [String],
        config: E2EConfig,
        clearGuestOut: Bool = true,
        runner: Runner = ProcessRunner.run,
        lock: (() throws -> WorkerLock.Holder)? = nil,
        history: RunHistory? = nil,
        traceSink: any TraceSink = NoopTraceSink(),
        statusWriter: StatusWriter = defaultStatusWriter
    ) async throws -> Int32 {
        let runStartedAt = Date()
        do {
            try await runRequired(
                SSHRsync.preflightArgs(config: config),
                phase: .preflight,
                printCommand: config.printCommand,
                runner: runner,
                traceSink: traceSink,
                statusWriter: statusWriter
            )

            let lockHolder = try lock?()
            defer { lockHolder?.release() }

            try await runRequired(
                SSHRsync.rsyncHostToGuestArgs(config: config),
                phase: .sync,
                printCommand: config.printCommand,
                runner: runner,
                traceSink: traceSink,
                statusWriter: statusWriter
            )

            if clearGuestOut {
                try await runRequired(
                    SSHRsync.clearGuestOutArgs(config: config),
                    phase: .clear,
                    printCommand: config.printCommand,
                    runner: runner,
                    traceSink: traceSink,
                    statusWriter: statusWriter
                )
            }

            let guestExecCommand = SSHRsync.guestExecArgs(config: config, guestCommand: guestCommand)
            let guestPhaseStartedAt = Date()
            emit(.phaseStart, phase: .execute, traceSink: traceSink)
            statusWriter("[e2e] \(Phase.execute.rawValue)...")
            if config.printCommand {
                statusWriter("[e2e] $ \(ShellWords(guestExecCommand).line)")
            }
            emit(.commandStart, phase: .execute, argv: guestExecCommand, traceSink: traceSink)

            let guestExitCode: Int32?
            let guestExecError: Error?
            do {
                let exitCode = try await runner(guestExecCommand)
                guestExitCode = exitCode
                guestExecError = nil
                emit(.commandExit, phase: .execute, argv: guestExecCommand, exitCode: exitCode, traceSink: traceSink)
                let phaseDurationMs = durationMs(since: guestPhaseStartedAt)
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
                guestExitCode = nil
                guestExecError = error
                emit(.commandError, phase: .execute, argv: guestExecCommand, note: .errorText("\(error)"), traceSink: traceSink)
                let phaseDurationMs = durationMs(since: guestPhaseStartedAt)
                emit(.phaseEnd, phase: .execute, durationMs: phaseDurationMs, note: .error, traceSink: traceSink)
                statusWriter("[e2e] execute errored after \(formatDuration(ms: phaseDurationMs))")
            }

            let pullCommand = SSHRsync.rsyncGuestToHostArgs(config: config)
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
                if guestExitCode == 0 && pullExitCode != 0 {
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
                if guestExitCode == 0 {
                    emit(.phaseEnd, phase: .pull, durationMs: pullPhaseDurationMs, note: .error, traceSink: traceSink)
                    statusWriter("[e2e] pull errored after \(formatDuration(ms: pullPhaseDurationMs))")
                    pullFailure = error
                } else {
                    emit(.phaseEnd, phase: .pull, durationMs: pullPhaseDurationMs, note: .ignoredDueToProjectCommandFailure, traceSink: traceSink)
                    statusWriter("[e2e] pull error ignored after \(formatDuration(ms: pullPhaseDurationMs))")
                }
            }
            var saveFailure: Error?
            if let history {
                do {
                    statusWriter("[e2e] run folder: \(try history.save(startedAt: runStartedAt).path)")
                } catch {
                    statusWriter("[e2e] run folder not saved: \(error.localizedDescription)")
                    saveFailure = error
                }
            }
            if let pullFailure {
                throw pullFailure
            }

            if let guestExecError {
                throw guestExecError
            }
            if let saveFailure, guestExitCode == 0 {
                throw saveFailure
            }
            let processExitCode = guestExitCode ?? 1
            let totalDurationMs = durationMs(since: runStartedAt)
            emit(.processExit, exitCode: processExitCode, durationMs: totalDurationMs, traceSink: traceSink)
            statusWriter("[e2e] total runtime \(formatDuration(ms: totalDurationMs))")
            return processExitCode
        } catch {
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
        return 1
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
