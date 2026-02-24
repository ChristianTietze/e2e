import Foundation

enum ConfigLoader {
    static func load() throws -> E2EConfig {
        throw NSError(domain: "e2e", code: 1, userInfo: [
            NSLocalizedDescriptionKey: "Config loading not implemented yet"
        ])
    }
}
