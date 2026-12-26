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

    /// The argument lists that took a flag before it was retired.
    enum FlagParser {
        case exec, provision, doctor, uiOptions, uiSelector
    }

    static let flags: [(flag: RetiredName, parsers: Set<FlagParser>)] = [
        (RetiredName(name: "--timeout-ssh", replacement: "--connect-timeout", release: "0.8"), [.exec, .provision, .doctor, .uiOptions]),
        (RetiredName(name: "--label", replacement: "--text", release: "0.8"), [.uiSelector]),
    ]

    static func key(_ name: String) -> RetiredName? {
        keys.first { $0.name == name }
    }

    /// A usage error naming the replacement when `argument` is a flag that `parser` took before it was retired.
    static func refuseFlag(_ argument: String, in parser: FlagParser) throws(CLI.UsageError) {
        if let retired = flags.first(where: { $0.flag.name == argument && $0.parsers.contains(parser) }) {
            throw CLI.UsageError(message: retired.flag.renamed)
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
        case file(path: String)
        case environment
    }

    let key: RetiredName
    let origin: Origin

    /// For example "E2E_GUEST_ROOT was renamed to E2E_WORKER_ROOT in 0.8; rename it in .e2e.env".
    var hint: String {
        switch origin {
        case let .file(path): "\(key.renamed); rename it in \(path)"
        case .environment: "\(key.renamed); unset it, and rename it where it is exported (shell profile, CI)"
        }
    }

    /// Every retired key set in one of `files` or in the environment, in the retired-names table's order.
    static func find(files: [ConfigFile], environment: [String: String]) -> [RetiredKeyUse] {
        RetiredName.keys.flatMap { key in
            let fromFiles = files.filter { $0.values[key.name] != nil }
                .map { RetiredKeyUse(key: key, origin: .file(path: $0.path)) }
            let fromEnvironment = environment[key.name] == nil ? [] : [RetiredKeyUse(key: key, origin: .environment)]
            return fromFiles + fromEnvironment
        }
    }
}
