import Foundation

enum SSHRsync {
    static func preflight(config: E2EConfig) async throws {
        _ = config
        throw NSError(domain: "e2e", code: 1, userInfo: [
            NSLocalizedDescriptionKey: "SSH/rsync helpers not implemented yet"
        ])
    }
}
