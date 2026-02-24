import Foundation

enum ProcessRunner {
    static func run(_ command: [String]) async throws -> Int32 {
        _ = command
        throw NSError(domain: "e2e", code: 1, userInfo: [
            NSLocalizedDescriptionKey: "Process execution not implemented yet"
        ])
    }
}
