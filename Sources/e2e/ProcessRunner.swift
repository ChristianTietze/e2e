import Foundation
import Subprocess

#if canImport(System)
import System
#else
import SystemPackage
#endif

enum ProcessRunner {
    struct CapturedResult: Equatable {
        let exitCode: Int32
        let stdout: String
        let stderr: String
    }

    static func run(_ command: [String]) async throws -> Int32 {
        try await run(command, platformOptions: PlatformOptions())
    }

    /// Runs `command` like `run(_:)`, in a process group of its own so a terminal's Ctrl-C reaches only e2e.
    /// When the calling task is cancelled, the command gets SIGTERM, then SIGKILL after 2 seconds.
    static func runInOwnProcessGroup(_ command: [String]) async throws -> Int32 {
        var options = PlatformOptions()
        options.processGroupID = 0
        options.teardownSequence = [.gracefulShutDown(allowedDurationToNextStep: .seconds(2))]
        return try await run(command, platformOptions: options)
    }

    private static func run(_ command: [String], platformOptions: PlatformOptions) async throws -> Int32 {
        guard !command.isEmpty else {
            throw NSError(domain: "e2e", code: 1, userInfo: [
                NSLocalizedDescriptionKey: "Cannot run an empty command"
            ])
        }

        let result = try await Subprocess.run(
            .path(FilePath("/usr/bin/env")),
            arguments: Arguments(command),
            environment: .inherit,
            platformOptions: platformOptions,
            input: .none,
            output: .standardOutput,
            error: .standardError
        )

        switch result.terminationStatus {
        case .exited(let code):
            return Int32(code)
        case .unhandledException(let code):
            return Int32(code)
        }
    }

    static func runCapturingOutput(_ command: [String]) async throws -> CapturedResult {
        guard !command.isEmpty else {
            throw NSError(domain: "e2e", code: 1, userInfo: [
                NSLocalizedDescriptionKey: "Cannot run an empty command"
            ])
        }

        let result = try await Subprocess.run(
            .path(FilePath("/usr/bin/env")),
            arguments: Arguments(command),
            environment: .inherit,
            input: .none,
            output: .string(limit: 4 * 1024 * 1024),
            error: .string(limit: 4 * 1024 * 1024)
        )

        let exitCode: Int32
        switch result.terminationStatus {
        case .exited(let code):
            exitCode = Int32(code)
        case .unhandledException(let code):
            exitCode = Int32(code)
        }

        return CapturedResult(
            exitCode: exitCode,
            stdout: result.standardOutput ?? "",
            stderr: result.standardError ?? ""
        )
    }
}
