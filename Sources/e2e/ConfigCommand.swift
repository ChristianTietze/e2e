enum ConfigCommand {
    static let fields: [(key: String, value: @Sendable (E2EConfig) -> String)] = [
        ("E2E_SSH_HOST", { $0.sshHost }),
        ("E2E_SSH_USER", { $0.sshUser }),
        ("E2E_SSH_PORT", { String($0.sshPort) }),
        ("E2E_SSH_OPTS", { $0.sshOpts.line }),
        ("E2E_HOST_ROOT", { $0.hostRoot.path }),
        ("E2E_GUEST_ROOT", { $0.guestRoot.path }),
        ("E2E_GUEST_OUT", { $0.guestOut.path }),
        ("E2E_HOST_OUT", { $0.hostOut.path }),
        ("E2E_RSYNC_OPTS", { $0.rsyncOpts.line }),
        ("E2E_RSYNC_EXCLUDES", { $0.rsyncExcludes.joined(separator: ",") }),
        ("E2E_RSYNC_EXCLUDE_FILE", { $0.rsyncExcludeFile?.path ?? "" }),
        ("E2E_CLEAR_GUEST_OUT", { $0.clearGuestOut ? "1" : "0" }),
        ("E2E_TIMEOUT_SSH", { String($0.timeoutSSH) }),
        ("E2E_PRINT_COMMAND", { $0.printCommand ? "1" : "0" }),
        ("E2E_TRACE_FILE", { $0.traceFile?.path ?? "" }),
    ]

    static func run(
        config: E2EConfig,
        keyName: String?,
        sources: ConfigSources? = nil,
        writer: (String) -> Void = { print($0) }
    ) -> Int32? {
        if let keyName {
            guard let field = fields.first(where: { $0.key == keyName }) else {
                return nil
            }
            let value = field.value(config)
            if let sources {
                writer("\(value) \(sourceAnnotation(key: field.key, sources: sources))")
            } else {
                writer(value)
            }
            return 0
        }

        for field in fields {
            let value = field.value(config)
            if let sources {
                writer("\(field.key)=\(value) \(sourceAnnotation(key: field.key, sources: sources))")
            } else {
                writer("\(field.key)=\(value)")
            }
        }
        return 0
    }

    private static func sourceAnnotation(key: String, sources: ConfigSources) -> String {
        if sources.environment[key] != nil {
            return "(from environment)"
        }
        if sources.dotenv[key] != nil {
            return "(from \(sources.dotenvPath))"
        }
        return "(default)"
    }
}
