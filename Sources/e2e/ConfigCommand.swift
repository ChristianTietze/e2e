enum ConfigCommand {
    static func run(
        config: E2EConfig,
        keyName: String?,
        sources: ConfigSources? = nil,
        writer: (String) -> Void = { print($0) }
    ) -> Int32? {
        if let keyName {
            guard let key = ConfigKey(rawValue: keyName) else {
                return nil
            }
            let value = value(of: key, in: config)
            if let sources {
                writer("\(value) \(sourceAnnotation(key: key, value: value, sources: sources))")
            } else {
                writer(value)
            }
            return 0
        }

        for key in ConfigKey.allCases {
            let value = value(of: key, in: config)
            if let sources {
                writer("\(key.rawValue)=\(value) \(sourceAnnotation(key: key, value: value, sources: sources))")
            } else {
                writer("\(key.rawValue)=\(value)")
            }
        }
        return 0
    }

    /// The value `config` holds for `key`, written as `e2e config set` takes it; empty when absent.
    private static func value(of key: ConfigKey, in config: E2EConfig) -> String {
        switch key {
        case .sshHost: config.ssh.hostname
        case .sshUser: config.ssh.user
        case .sshPort: String(config.ssh.port.number)
        case .sshOpts: config.sshOpts.line
        case .hostRoot: config.hostRoot.path
        case .workerRoot: config.workerRoot?.path ?? ""
        case .workerOut: config.workerOut?.path ?? ""
        case .lockWait: String(config.lockWait.seconds)
        case .hostOut: config.hostOut.path
        case .historyDir: config.historyDir.path
        case .rsyncOpts: config.rsyncOpts.line
        case .rsyncExcludes: config.rsyncExcludes.joined(separator: ",")
        case .rsyncExcludeFile: config.rsyncExcludeFile?.path ?? ""
        case .clearWorkerOut: config.clearWorkerOut ? "1" : "0"
        case .connectTimeout: String(config.ssh.connectTimeout.seconds)
        case .printCommand: config.printCommand ? "1" : "0"
        case .traceFile: config.traceFile?.path ?? ""
        }
    }

    /// Where `value` came from, judged as the loader does: the environment wins over the env file, that over the worker file, and an empty value other than empty words counts as unset.
    private static func sourceAnnotation(key: ConfigKey, value: String, sources: ConfigSources) -> String {
        let fromEnvironment = sources.environment[key.rawValue].map { (raw: $0, name: "environment") }
        let fromFile = sources.files.reversed().lazy.compactMap { file in
            file.values[key.rawValue].map { (raw: $0, name: file.path) }
        }.first
        if let source = fromEnvironment ?? fromFile, !source.raw.isEmpty || key.valueKind == .words {
            return "(from \(source.name))"
        }
        return value.isEmpty ? "(not set)" : "(default)"
    }
}
