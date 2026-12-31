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

    struct ControlResult {
        let exitCode: Int32
        /// Nil if stdout exceeded its control-stream byte limit.
        let bytes: [UInt8]?
    }

    static func run(_ command: [String]) async throws -> Int32 {
        try await run(command, platformOptions: PlatformOptions())
    }

    /// Runs `command` like `run(_:)`, in a process group of its own so a terminal's Ctrl-C reaches only e2e.
    /// When the calling task is cancelled, the command gets SIGTERM, then SIGKILL after 2 seconds.
    static func runInOwnProcessGroup(_ command: [String]) async throws -> Int32 {
        try await run(command, platformOptions: isolatedProcessOptions)
    }

    static func runInOwnProcessGroupToStderr(_ command: [String]) async throws -> Int32 {
        try await run(
            command,
            platformOptions: isolatedProcessOptions,
            output: .fileDescriptor(.standardError, closeAfterSpawningProcess: false)
        )
    }

    /// Runs `command`, whose first word is an absolute path, in a process group of its own with its stdout on stderr.
    /// When the calling task is cancelled, the whole group gets SIGTERM, then SIGKILL after 2 seconds, and none of it is left on return.
    static func runEndingGroupOnCancelToStderr(_ command: [String]) async throws -> Int32 {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: command[0])
        process.arguments = Array(command.dropFirst())
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.standardError
        let (exited, exit) = AsyncStream<Void>.makeStream()
        process.terminationHandler = { _ in exit.finish() }
        try process.run()
        let group = process.processIdentifier
        // Scheduled and cancelled from different threads, which DispatchWorkItem allows.
        nonisolated(unsafe) let kill = DispatchWorkItem { killpg(group, SIGKILL) }
        defer { kill.cancel() }
        await withTaskCancellationHandler {
            // The task's own cancellation must not end the wait, only the group's end.
            await Task.detached { for await _ in exited {} }.value
        } onCancel: {
            killpg(group, SIGTERM)
            DispatchQueue.global().asyncAfter(deadline: .now() + 2, execute: kill)
        }
        while Task.isCancelled, killpg(group, 0) == 0 {
            await Task.detached { try? await Task.sleep(for: .milliseconds(20)) }.value
        }
        return process.terminationReason == .uncaughtSignal ? 128 + process.terminationStatus : process.terminationStatus
    }

    private static var isolatedProcessOptions: PlatformOptions {
        var options = PlatformOptions()
        options.processGroupID = 0
        options.teardownSequence = [.gracefulShutDown(allowedDurationToNextStep: .seconds(2))]
        return options
    }

    private static func run(
        _ command: [String],
        platformOptions: PlatformOptions,
        output: FileDescriptorOutput = .standardOutput
    ) async throws -> Int32 {
        let result = try await Subprocess.run(
            .path(FilePath("/usr/bin/env")),
            arguments: arguments(for: command),
            environment: .inherit,
            platformOptions: platformOptions,
            input: .none,
            output: output,
            error: .standardError
        )

        return exitCode(for: result.terminationStatus)
    }

    /// SSH stdout carries a small control record. Drain through EOF even on overflow so the SSH exit status survives.
    static func runCapturingControl(_ command: [String]) async throws -> ControlResult {
        let result = try await Subprocess.run(
            .path(FilePath("/usr/bin/env")),
            arguments: arguments(for: command),
            environment: .inherit,
            platformOptions: isolatedProcessOptions,
            input: .none,
            error: .standardError
        ) { _, stdout in
            let limit = 128
            var bytes: [UInt8]? = []
            for try await chunk in stdout {
                guard let count = bytes?.count else { continue }
                if chunk.count > limit - count {
                    bytes = nil
                } else {
                    chunk.withUnsafeBytes { bytes?.append(contentsOf: $0) }
                }
            }
            return bytes
        }
        return ControlResult(exitCode: exitCode(for: result.terminationStatus), bytes: result.value)
    }

    static func runCapturingOutput(_ command: [String]) async throws -> CapturedResult {
        let result = try await Subprocess.run(
            .path(FilePath("/usr/bin/env")),
            arguments: arguments(for: command),
            environment: .inherit,
            input: .none,
            output: .string(limit: 4 * 1024 * 1024),
            error: .string(limit: 4 * 1024 * 1024)
        )

        return CapturedResult(
            exitCode: exitCode(for: result.terminationStatus),
            stdout: result.standardOutput ?? "",
            stderr: result.standardError ?? ""
        )
    }

    private static func arguments(for command: [String]) throws -> Arguments {
        guard !command.isEmpty else {
            throw NSError(domain: "e2e", code: 1, userInfo: [
                NSLocalizedDescriptionKey: "Cannot run an empty command"
            ])
        }
        return Arguments(command)
    }

    private static func exitCode(for status: TerminationStatus) -> Int32 {
        switch status {
        case .exited(let code), .unhandledException(let code): Int32(code)
        }
    }
}
