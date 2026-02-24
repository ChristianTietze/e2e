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
        runner: Runner = ProcessRunner.run
    ) async throws -> Int32 {
        try await runRequired(
            SSHRsync.preflightArgs(config: config),
            phase: .preflight,
            runner: runner
        )

        try await runRequired(
            SSHRsync.rsyncHostToGuestArgs(config: config),
            phase: .syncHostToGuest,
            runner: runner
        )

        if clearGuestOut {
            try await runRequired(
                SSHRsync.clearGuestOutArgs(config: config),
                phase: .clearGuestOut,
                runner: runner
            )
        }

        let guestExecCommand = SSHRsync.guestExecArgs(config: config, guestCommand: guestCommand)
        let guestExitCode: Int32?
        let guestExecError: Error?
        do {
            guestExitCode = try await runner(guestExecCommand)
            guestExecError = nil
        } catch {
            guestExitCode = nil
            guestExecError = error
        }

        do {
            let pullExitCode = try await runner(SSHRsync.rsyncGuestToHostArgs(config: config))
            if guestExitCode == 0 && pullExitCode != 0 {
                throw PhaseFailure(phase: .pullGuestToHost, exitCode: pullExitCode)
            }
        } catch {
            if guestExitCode == 0 {
                throw error
            }
        }

        if let guestExecError {
            throw guestExecError
        }
        return guestExitCode ?? 1
    }

    private static func runRequired(
        _ command: [String],
        phase: Phase,
        runner: Runner
    ) async throws {
        let exitCode = try await runner(command)
        guard exitCode == 0 else {
            throw PhaseFailure(phase: phase, exitCode: exitCode)
        }
    }
}
