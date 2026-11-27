/// A config key or flag that a release renamed. Using it fails with its replacement instead of being ignored.
struct RetiredName: Equatable {
    let name: String
    let replacement: String
    let release: String

    static let keys = [
        RetiredName(name: "E2E_GUEST_ROOT", replacement: ConfigKey.workerRoot.rawValue, release: "0.8"),
        RetiredName(name: "E2E_GUEST_OUT", replacement: ConfigKey.workerOut.rawValue, release: "0.8"),
        RetiredName(name: "E2E_CLEAR_GUEST_OUT", replacement: ConfigKey.clearWorkerOut.rawValue, release: "0.8"),
        RetiredName(name: "E2E_TIMEOUT_SSH", replacement: ConfigKey.connectTimeout.rawValue, release: "0.8"),
    ]

    static let flags = [
        RetiredName(name: "--timeout-ssh", replacement: "--connect-timeout", release: "0.8"),
        RetiredName(name: "--label", replacement: "--text", release: "0.8"),
    ]

    static func key(_ name: String) -> RetiredName? {
        keys.first { $0.name == name }
    }

    static func flag(_ name: String) -> RetiredName? {
        flags.first { $0.name == name }
    }

    /// A usage error naming the replacement when `argument` is a retired flag.
    static func refuseFlag(_ argument: String) throws(CLI.UsageError) {
        if let retired = flag(argument) {
            throw CLI.UsageError(message: retired.renamed)
        }
    }

    /// For example "E2E_GUEST_ROOT was renamed to E2E_WORKER_ROOT in 0.8".
    var renamed: String {
        "\(name) was renamed to \(replacement) in \(release)"
    }
}

/// A retired key found while loading, with where it was set.
struct RetiredKeyUse: Equatable {
    enum Origin: Equatable {
        case envFile(path: String)
        case environment
    }

    let key: RetiredName
    let origin: Origin

    /// For example "E2E_GUEST_ROOT was renamed to E2E_WORKER_ROOT in 0.8; rename it in .e2e.env".
    var hint: String {
        switch origin {
        case let .envFile(path): "\(key.renamed); rename it in \(path)"
        case .environment: "\(key.renamed); rename it in the environment"
        }
    }

    /// Every retired key set in the env file at `envFilePath` or in the environment, in the retired-names table's order.
    static func find(envFile: [String: String], envFilePath: String, environment: [String: String]) -> [RetiredKeyUse] {
        RetiredName.keys.flatMap { key in
            [
                envFile[key.name].map { _ in RetiredKeyUse(key: key, origin: .envFile(path: envFilePath)) },
                environment[key.name].map { _ in RetiredKeyUse(key: key, origin: .environment) },
            ].compactMap { $0 }
        }
    }
}
