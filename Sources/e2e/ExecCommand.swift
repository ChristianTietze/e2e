import Foundation

enum ExecCommand {
    typealias Runner = ([String]) async throws -> Int32
    typealias StatusWriter = (String) -> Void

    enum Phase: Equatable {
        case preflight
        case syncHostToGuest
        case clearGuestOut
        case guestExec
        case pullGuestToHost
    }

    struct PhaseFailure: Error, Equatable, CustomStringConvertible {
        let phase: Phase
        let exitCode: Int32

        var description: String { "\(phaseDisplayName(phase)) failed (exit \(exitCode))" }
    }

    static func run(
        _ guestCommand: [String],
        config: E2EConfig,
        clearGuestOut: Bool = true,
        runner: Runner = ProcessRunner.run,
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

            try await runRequired(
                SSHRsync.rsyncHostToGuestArgs(config: config),
                phase: .syncHostToGuest,
                printCommand: config.printCommand,
                runner: runner,
                traceSink: traceSink,
                statusWriter: statusWriter
            )

            if clearGuestOut {
                try await runRequired(
                    SSHRsync.clearGuestOutArgs(config: config),
                    phase: .clearGuestOut,
                    printCommand: config.printCommand,
                    runner: runner,
                    traceSink: traceSink,
                    statusWriter: statusWriter
                )
            }

            let guestExecCommand = SSHRsync.guestExecArgs(config: config, guestCommand: guestCommand)
            let guestPhaseStartedAt = Date()
            emit(.phaseStart, phase: .guestExec, traceSink: traceSink)
            statusWriter("[e2e] \(phaseDisplayName(.guestExec))...")
            if config.printCommand {
                statusWriter("[e2e] $ \(guestExecCommand.joined(separator: " "))")
            }
            emit(.commandStart, phase: .guestExec, argv: guestExecCommand, traceSink: traceSink)

            let guestExitCode: Int32?
            let guestExecError: Error?
            do {
                let exitCode = try await runner(guestExecCommand)
                guestExitCode = exitCode
                guestExecError = nil
                emit(.commandExit, phase: .guestExec, argv: guestExecCommand, exitCode: exitCode, traceSink: traceSink)
                let phaseDurationMs = durationMs(since: guestPhaseStartedAt)
                emit(
                    .phaseEnd,
                    phase: .guestExec,
                    exitCode: exitCode,
                    durationMs: phaseDurationMs,
                    note: exitCode == 0 ? nil : "failed",
                    traceSink: traceSink
                )
                statusWriter("[e2e] guest exec completed in \(formatDuration(ms: phaseDurationMs))")
            } catch {
                guestExitCode = nil
                guestExecError = error
                emit(.commandError, phase: .guestExec, argv: guestExecCommand, note: "\(error)", traceSink: traceSink)
                let phaseDurationMs = durationMs(since: guestPhaseStartedAt)
                emit(.phaseEnd, phase: .guestExec, durationMs: phaseDurationMs, note: "error", traceSink: traceSink)
                statusWriter("[e2e] guest exec errored after \(formatDuration(ms: phaseDurationMs))")
            }

            let pullCommand = SSHRsync.rsyncGuestToHostArgs(config: config)
            let pullPhaseStartedAt = Date()
            emit(.phaseStart, phase: .pullGuestToHost, traceSink: traceSink)
            statusWriter("[e2e] \(phaseDisplayName(.pullGuestToHost))...")
            if config.printCommand {
                statusWriter("[e2e] $ \(pullCommand.joined(separator: " "))")
            }
            emit(.commandStart, phase: .pullGuestToHost, argv: pullCommand, traceSink: traceSink)
            do {
                let pullExitCode = try await runner(pullCommand)
                emit(.commandExit, phase: .pullGuestToHost, argv: pullCommand, exitCode: pullExitCode, traceSink: traceSink)
                let pullPhaseDurationMs = durationMs(since: pullPhaseStartedAt)
                if guestExitCode == 0 && pullExitCode != 0 {
                    emit(
                        .phaseEnd,
                        phase: .pullGuestToHost,
                        exitCode: pullExitCode,
                        durationMs: pullPhaseDurationMs,
                        note: "failed",
                        traceSink: traceSink
                    )
                    statusWriter("[e2e] pull artifacts failed after \(formatDuration(ms: pullPhaseDurationMs))")
                    throw PhaseFailure(phase: .pullGuestToHost, exitCode: pullExitCode)
                }
                let note = (pullExitCode != 0 && guestExitCode != 0) ? "ignored_due_to_guest_failure" : nil
                emit(
                    .phaseEnd,
                    phase: .pullGuestToHost,
                    exitCode: pullExitCode,
                    durationMs: pullPhaseDurationMs,
                    note: note,
                    traceSink: traceSink
                )
                statusWriter("[e2e] pull artifacts completed in \(formatDuration(ms: pullPhaseDurationMs))")
            } catch {
                emit(.commandError, phase: .pullGuestToHost, argv: pullCommand, note: "\(error)", traceSink: traceSink)
                let pullPhaseDurationMs = durationMs(since: pullPhaseStartedAt)
                if guestExitCode == 0 {
                    emit(.phaseEnd, phase: .pullGuestToHost, durationMs: pullPhaseDurationMs, note: "error", traceSink: traceSink)
                    statusWriter("[e2e] pull artifacts errored after \(formatDuration(ms: pullPhaseDurationMs))")
                    throw error
                }
                emit(
                    .phaseEnd,
                    phase: .pullGuestToHost,
                    durationMs: pullPhaseDurationMs,
                    note: "ignored_due_to_guest_failure",
                    traceSink: traceSink
                )
                statusWriter("[e2e] pull artifacts error ignored after \(formatDuration(ms: pullPhaseDurationMs))")
            }

            if let guestExecError {
                throw guestExecError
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
        statusWriter("[e2e] \(phaseDisplayName(phase))...")
        if printCommand {
            statusWriter("[e2e] $ \(command.joined(separator: " "))")
        }
        emit(.commandStart, phase: phase, argv: command, traceSink: traceSink)
        let exitCode: Int32
        do {
            exitCode = try await runner(command)
        } catch {
            emit(.commandError, phase: phase, argv: command, note: "\(error)", traceSink: traceSink)
            let phaseDurationMs = durationMs(since: phaseStartedAt)
            emit(.phaseEnd, phase: phase, durationMs: phaseDurationMs, note: "error", traceSink: traceSink)
            statusWriter("[e2e] \(phaseDisplayName(phase)) errored after \(formatDuration(ms: phaseDurationMs))")
            throw error
        }
        emit(.commandExit, phase: phase, argv: command, exitCode: exitCode, traceSink: traceSink)
        let phaseDurationMs = durationMs(since: phaseStartedAt)
        guard exitCode == 0 else {
            emit(.phaseEnd, phase: phase, exitCode: exitCode, durationMs: phaseDurationMs, note: "failed", traceSink: traceSink)
            statusWriter("[e2e] \(phaseDisplayName(phase)) failed after \(formatDuration(ms: phaseDurationMs))")
            throw PhaseFailure(phase: phase, exitCode: exitCode)
        }
        emit(.phaseEnd, phase: phase, exitCode: exitCode, durationMs: phaseDurationMs, traceSink: traceSink)
        statusWriter("[e2e] \(phaseDisplayName(phase)) completed in \(formatDuration(ms: phaseDurationMs))")
    }

    private static func processExitCode(for error: Error) -> Int32 {
        if let phaseFailure = error as? PhaseFailure {
            return phaseFailure.exitCode
        }
        return 1
    }

    private static func emit(
        _ kind: TraceEvent.Kind,
        phase: Phase? = nil,
        argv: [String]? = nil,
        exitCode: Int32? = nil,
        durationMs: Int64? = nil,
        note: String? = nil,
        traceSink: any TraceSink
    ) {
        traceSink.emit(event: TraceEvent(
            kind: kind,
            phase: phase.map(phaseName),
            argv: argv,
            exitCode: exitCode,
            durationMs: durationMs,
            note: note
        ))
    }

    private static func phaseName(_ phase: Phase) -> String {
        switch phase {
        case .preflight:
            return "preflight"
        case .syncHostToGuest:
            return "sync_host_to_guest"
        case .clearGuestOut:
            return "clear_guest_out"
        case .guestExec:
            return "guest_exec"
        case .pullGuestToHost:
            return "pull_guest_to_host"
        }
    }

    private static func phaseDisplayName(_ phase: Phase) -> String {
        switch phase {
        case .preflight:
            return "preflight"
        case .syncHostToGuest:
            return "sync host->guest"
        case .clearGuestOut:
            return "clear guest out"
        case .guestExec:
            return "guest exec"
        case .pullGuestToHost:
            return "pull artifacts"
        }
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
