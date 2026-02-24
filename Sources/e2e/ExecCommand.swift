import Foundation

enum ExecCommand {
    typealias Runner = ([String]) async throws -> Int32

    enum Phase: Equatable {
        case preflight
        case syncHostToGuest
        case clearGuestOut
        case guestExec
        case pullGuestToHost
    }

    struct PhaseFailure: Error, Equatable {
        let phase: Phase
        let exitCode: Int32
    }

    static func run(
        _ guestCommand: [String],
        config: E2EConfig,
        clearGuestOut: Bool = true,
        runner: Runner = ProcessRunner.run,
        traceSink: any TraceSink = NoopTraceSink()
    ) async throws -> Int32 {
        do {
            try await runRequired(
                SSHRsync.preflightArgs(config: config),
                phase: .preflight,
                runner: runner,
                traceSink: traceSink
            )

            try await runRequired(
                SSHRsync.rsyncHostToGuestArgs(config: config),
                phase: .syncHostToGuest,
                runner: runner,
                traceSink: traceSink
            )

            if clearGuestOut {
                try await runRequired(
                    SSHRsync.clearGuestOutArgs(config: config),
                    phase: .clearGuestOut,
                    runner: runner,
                    traceSink: traceSink
                )
            }

            let guestExecCommand = SSHRsync.guestExecArgs(config: config, guestCommand: guestCommand)
            emit(.phaseStart, phase: .guestExec, traceSink: traceSink)
            emit(.commandStart, phase: .guestExec, argv: guestExecCommand, traceSink: traceSink)

            let guestExitCode: Int32?
            let guestExecError: Error?
            do {
                let exitCode = try await runner(guestExecCommand)
                guestExitCode = exitCode
                guestExecError = nil
                emit(.commandExit, phase: .guestExec, argv: guestExecCommand, exitCode: exitCode, traceSink: traceSink)
                emit(.phaseEnd, phase: .guestExec, exitCode: exitCode, note: exitCode == 0 ? nil : "failed", traceSink: traceSink)
            } catch {
                guestExitCode = nil
                guestExecError = error
                emit(.commandError, phase: .guestExec, argv: guestExecCommand, note: "\(error)", traceSink: traceSink)
                emit(.phaseEnd, phase: .guestExec, note: "error", traceSink: traceSink)
            }

            let pullCommand = SSHRsync.rsyncGuestToHostArgs(config: config)
            emit(.phaseStart, phase: .pullGuestToHost, traceSink: traceSink)
            emit(.commandStart, phase: .pullGuestToHost, argv: pullCommand, traceSink: traceSink)
            do {
                let pullExitCode = try await runner(pullCommand)
                emit(.commandExit, phase: .pullGuestToHost, argv: pullCommand, exitCode: pullExitCode, traceSink: traceSink)
                if guestExitCode == 0 && pullExitCode != 0 {
                    emit(.phaseEnd, phase: .pullGuestToHost, exitCode: pullExitCode, note: "failed", traceSink: traceSink)
                    throw PhaseFailure(phase: .pullGuestToHost, exitCode: pullExitCode)
                }
                let note = (pullExitCode != 0 && guestExitCode != 0) ? "ignored_due_to_guest_failure" : nil
                emit(.phaseEnd, phase: .pullGuestToHost, exitCode: pullExitCode, note: note, traceSink: traceSink)
            } catch {
                emit(.commandError, phase: .pullGuestToHost, argv: pullCommand, note: "\(error)", traceSink: traceSink)
                if guestExitCode == 0 {
                    emit(.phaseEnd, phase: .pullGuestToHost, note: "error", traceSink: traceSink)
                    throw error
                }
                emit(.phaseEnd, phase: .pullGuestToHost, note: "ignored_due_to_guest_failure", traceSink: traceSink)
            }

            if let guestExecError {
                throw guestExecError
            }
            let processExitCode = guestExitCode ?? 1
            emit(.processExit, exitCode: processExitCode, traceSink: traceSink)
            return processExitCode
        } catch {
            emit(.processExit, exitCode: processExitCode(for: error), traceSink: traceSink)
            throw error
        }
    }

    private static func runRequired(
        _ command: [String],
        phase: Phase,
        runner: Runner,
        traceSink: any TraceSink
    ) async throws {
        emit(.phaseStart, phase: phase, traceSink: traceSink)
        emit(.commandStart, phase: phase, argv: command, traceSink: traceSink)
        let exitCode: Int32
        do {
            exitCode = try await runner(command)
        } catch {
            emit(.commandError, phase: phase, argv: command, note: "\(error)", traceSink: traceSink)
            emit(.phaseEnd, phase: phase, note: "error", traceSink: traceSink)
            throw error
        }
        emit(.commandExit, phase: phase, argv: command, exitCode: exitCode, traceSink: traceSink)
        guard exitCode == 0 else {
            emit(.phaseEnd, phase: phase, exitCode: exitCode, note: "failed", traceSink: traceSink)
            throw PhaseFailure(phase: phase, exitCode: exitCode)
        }
        emit(.phaseEnd, phase: phase, exitCode: exitCode, traceSink: traceSink)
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
        note: String? = nil,
        traceSink: any TraceSink
    ) {
        traceSink.emit(event: TraceEvent(
            kind: kind,
            phase: phase.map(phaseName),
            argv: argv,
            exitCode: exitCode,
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
}
