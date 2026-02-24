import Foundation

enum ProcessRunner {
    static func run(_ command: [String]) async throws -> Int32 {
        guard !command.isEmpty else {
            throw NSError(domain: "e2e", code: 1, userInfo: [
                NSLocalizedDescriptionKey: "Cannot run an empty command"
            ])
        }

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        process.arguments = command
        process.standardOutput = FileHandle.standardOutput
        process.standardError = FileHandle.standardError

        try process.run()
        process.waitUntilExit()
        return process.terminationStatus
    }
}
