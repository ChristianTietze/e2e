import Foundation

enum ExecCommand {
    static func run(_ guestCommand: [String]) async throws -> Int32 {
        _ = guestCommand
        throw NSError(domain: "e2e", code: 1, userInfo: [
            NSLocalizedDescriptionKey: "exec command not implemented yet"
        ])
    }
}
