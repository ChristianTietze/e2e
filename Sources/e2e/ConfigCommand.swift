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
        case .workerStart: config.workerStart?.command.line ?? ""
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
        case .version: config.version?.description ?? ""
        }
    }

    /// Where `value` came from.
    private static func sourceAnnotation(key: ConfigKey, value: String, sources: ConfigSources) -> String {
        if let setting = sources.setting(key) {
            return "(from \(setting.source))"
        }
        return value.isEmpty ? "(not set)" : "(default)"
    }
}
