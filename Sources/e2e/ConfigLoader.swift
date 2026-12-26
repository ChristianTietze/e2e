import Foundation

enum ConfigLoaderError: Error, Equatable {
    /// `workerFile` is the path to offer for setting the key, for a key that file is meant to hold.
    case missingRequiredKey(ConfigKey, workerFile: String? = nil)
    case invalidInteger(key: ConfigKey, value: String)
    case invalidBoolean(key: ConfigKey, value: String)
    case outOfRange(key: ConfigKey, value: String, allowed: ClosedRange<Int>)
    /// Every retired key that is set, never empty.
    case retiredKeys([RetiredKeyUse])
    /// The history equals host out or one lies inside the other, so a pull would overwrite the history.
    case historyOverlapsHostOut(history: HostPath, hostOut: HostPath)

    /// What to change so that the config loads, one entry per problem.
    var remedies: [String] {
        switch self {
        case let .missingRequiredKey(key, workerFile?):
            ["set \(key.rawValue) in \(workerFile), the environment or --env-file"]
        case let .missingRequiredKey(key, nil):
            ["set \(key.rawValue) in env or --env-file"]
        case let .invalidInteger(key, value):
            ["set \(key.rawValue) to a valid integer (current: '\(value)')"]
        case let .invalidBoolean(key, value):
            ["set \(key.rawValue) to 1/0 or true/false (current: '\(value)')"]
        case let .outOfRange(key, value, allowed):
            ["set \(key.rawValue) to \(allowed.integerDescription) (current: '\(value)')"]
        case let .retiredKeys(uses):
            uses.map(\.hint)
        case let .historyOverlapsHostOut(history, hostOut):
            ["set E2E_HISTORY_DIR and E2E_HOST_OUT so that neither lies inside the other, since each pull overwrites host out (current: E2E_HISTORY_DIR '\(history.path)', E2E_HOST_OUT '\(hostOut.path)')"]
        }
    }
}

/// The values a file of config keys sets, with the path that messages name it by.
struct ConfigFile {
    let path: String
    let values: [String: String]
}

struct ConfigSources {
    /// `~/.config/e2e/worker.env`, without values when there is no such file; nil without a home.
    let workerFile: ConfigFile?
    let envFile: ConfigFile
    let environment: [String: String]

    /// Lowest precedence first; the environment overrides them all.
    var files: [ConfigFile] {
        [workerFile, envFile].compactMap { $0 }
    }

    var retiredKeys: [RetiredKeyUse] {
        RetiredKeyUse.find(files: files, environment: environment)
    }
}

enum ConfigLoader {
    static func load(
        envFilePath: String = ".e2e.env",
        workingDirectory: String = FileManager.default.currentDirectoryPath
    ) throws -> E2EConfig {
        try load(from: ProcessInfo.processInfo.environment, envFilePath: envFilePath, workingDirectory: workingDirectory)
    }

    static func load(
        from env: [String: String],
        envFilePath: String,
        workingDirectory: String = FileManager.default.currentDirectoryPath
    ) throws -> E2EConfig {
        let envFileValues = loadEnvFile(at: envFilePath, workingDirectory: workingDirectory)
        return try load(from: env, envFile: envFileValues, envFilePath: envFilePath, workingDirectory: workingDirectory)
    }

    private static func sources(
        environment: [String: String],
        envFile: ConfigFile,
        workingDirectory: String
    ) -> ConfigSources {
        let workerFile = environment["HOME"].flatMap { home -> ConfigFile? in
            guard !home.isEmpty else { return nil }
            let path = (home as NSString).appendingPathComponent(".config/e2e/worker.env")
            return ConfigFile(path: path, values: loadEnvFile(at: path, workingDirectory: workingDirectory))
        }
        return ConfigSources(workerFile: workerFile, envFile: envFile, environment: environment)
    }

    /// Resolves the current keys even when retired ones are set; `ConfigSources.retiredKeys` lists those.
    static func resolveWithSources(
        envFilePath: String,
        from env: [String: String] = ProcessInfo.processInfo.environment,
        workingDirectory: String = FileManager.default.currentDirectoryPath
    ) -> (config: Result<E2EConfig, ConfigLoaderError>, sources: ConfigSources) {
        let envFileValues = loadEnvFile(at: envFilePath, workingDirectory: workingDirectory)
        let envFile = ConfigFile(path: envFilePath, values: envFileValues)
        let sources = sources(environment: env, envFile: envFile, workingDirectory: workingDirectory)
        let config = Result { () throws(ConfigLoaderError) in
            try resolve(sources, workingDirectory: workingDirectory)
        }
        return (config, sources)
    }

    static func load(
        from env: [String: String],
        workingDirectory: String = FileManager.default.currentDirectoryPath
    ) throws -> E2EConfig {
        try load(from: env, envFile: [:], workingDirectory: workingDirectory)
    }

    /// Relative paths in the values, and the default exclude file lookup, resolve against `workingDirectory`.
    /// The worker file in `env`'s `HOME` is read below `envFile`.
    /// Throws for any retired key set in either file or in `env`, naming the file it came from.
    static func load(
        from env: [String: String],
        envFile: [String: String],
        envFilePath: String = ".e2e.env",
        workingDirectory: String = FileManager.default.currentDirectoryPath
    ) throws -> E2EConfig {
        let envFile = ConfigFile(path: envFilePath, values: envFile)
        let sources = sources(environment: env, envFile: envFile, workingDirectory: workingDirectory)
        let retired = sources.retiredKeys
        guard retired.isEmpty else {
            throw ConfigLoaderError.retiredKeys(retired)
        }
        return try resolve(sources, workingDirectory: workingDirectory)
    }

    private static func resolve(
        _ sources: ConfigSources,
        workingDirectory: String
    ) throws(ConfigLoaderError) -> E2EConfig {
        let merged = (sources.files.map(\.values) + [sources.environment]).reduce(into: [String: String]()) { merged, values in
            merged.merge(values) { _, higher in higher }
        }
        let values = ConfiguredValues(values: merged, workingDirectory: workingDirectory, workerFilePath: sources.workerFile?.path)

        let sshHost = try values.string(.sshHost)
        let sshUser = try values.string(.sshUser)
        let hostRoot = try values.string(.hostRoot)
        let workerRoot = values.configured(.workerRoot).map { WorkerPath(path: $0) }
        let hostOutPath = HostPath(try values.string(.hostOut), relativeTo: workingDirectory)
        let historyDir = values.hostPath(.historyDir, hostRoot: HostPath(hostRoot, relativeTo: workingDirectory))
        if historyDir.contains(hostOutPath) || hostOutPath.contains(historyDir) {
            throw ConfigLoaderError.historyOverlapsHostOut(history: historyDir, hostOut: hostOutPath)
        }

        return E2EConfig(
            ssh: WorkerConnection(
                user: sshUser,
                hostname: sshHost,
                port: try values.integer(.sshPort),
                connectTimeout: try values.integer(.connectTimeout)
            ),
            sshOpts: ShellWords(parsing: try values.string(.sshOpts)),
            hostRoot: HostPath(hostRoot, relativeTo: workingDirectory),
            workerRoot: workerRoot,
            workerOut: values.workerPath(.workerOut, workerRoot: workerRoot),
            lockWait: try values.integer(.lockWait),
            hostOut: hostOutPath,
            historyDir: historyDir,
            rsyncOpts: ShellWords(parsing: try values.string(.rsyncOpts)),
            rsyncExcludes: excludePatterns(values.configured(.rsyncExcludes) ?? ""),
            rsyncExcludeFile: values.hostPath(.rsyncExcludeFile),
            clearWorkerOut: try values.boolean(.clearWorkerOut),
            printCommand: try values.boolean(.printCommand),
            traceFile: values.hostPath(.traceFile)
        )
    }

    /// The merged file and environment values, read by key with each key's default.
    private struct ConfiguredValues {
        let values: [String: String]
        let workingDirectory: String
        let workerFilePath: String?

        /// The value set for `key`, unless it is empty and not a word list.
        func configured(_ key: ConfigKey) -> String? {
            guard let value = values[key.rawValue], !value.isEmpty || key.valueKind == .words else {
                return nil
            }
            return value
        }

        /// The configured value, else the default value; throws for a required key without one.
        func string(_ key: ConfigKey) throws(ConfigLoaderError) -> String {
            if let value = configured(key) {
                return value
            }
            guard case let .value(defaultValue) = key.defaultValue else {
                // Only the worker's login is required, and the worker file is its place.
                throw .missingRequiredKey(key, workerFile: workerFilePath)
            }
            return defaultValue
        }

        func integer<Value: BoundedInteger>(_ key: ConfigKey) throws(ConfigLoaderError) -> Value {
            let raw = try string(key)
            guard let value = Value(try key.integer(raw)) else {
                throw .outOfRange(key: key, value: raw, allowed: Value.allowed)
            }
            return value
        }

        func boolean(_ key: ConfigKey) throws(ConfigLoaderError) -> Bool {
            try key.boolean(string(key))
        }

        /// The configured path as written, else the default below `workerRoot`, if there is one.
        func workerPath(_ key: ConfigKey, workerRoot: WorkerPath?) -> WorkerPath? {
            if let path = configured(key) {
                return WorkerPath(path: path)
            }
            guard case let .inWorkerRoot(name) = key.defaultValue else {
                preconditionFailure("\(key.rawValue) has no default inside the worker root")
            }
            return workerRoot?.appending(name)
        }

        /// The configured path trimmed of surrounding whitespace, else the default inside `hostRoot`.
        func hostPath(_ key: ConfigKey, hostRoot: HostPath) -> HostPath {
            if let path = configured(key)?.trimmingCharacters(in: .whitespacesAndNewlines), !path.isEmpty {
                return HostPath(path, relativeTo: workingDirectory)
            }
            guard case let .inHostRoot(path) = key.defaultValue else {
                preconditionFailure("\(key.rawValue) has no default inside the host root")
            }
            return HostPath(path, relativeTo: hostRoot.path)
        }

        /// The configured path trimmed of surrounding whitespace, else the default file when it exists.
        func hostPath(_ key: ConfigKey) -> HostPath? {
            if let path = configured(key)?.trimmingCharacters(in: .whitespacesAndNewlines), !path.isEmpty {
                return HostPath(path, relativeTo: workingDirectory)
            }
            guard case let .fileIfExists(path) = key.defaultValue else {
                return nil
            }
            let defaultFile = HostPath(path, relativeTo: workingDirectory)
            return FileManager.default.fileExists(atPath: defaultFile.path) ? defaultFile : nil
        }
    }

    private static func loadEnvFile(at path: String, workingDirectory: String) -> [String: String] {
        let path = URL(fileURLWithPath: path, relativeTo: URL(fileURLWithPath: workingDirectory, isDirectory: true)).path
        guard FileManager.default.fileExists(atPath: path),
              let content = try? String(contentsOfFile: path, encoding: .utf8)
        else {
            return [:]
        }

        var result: [String: String] = [:]
        for rawLine in content.split(whereSeparator: \.isNewline) {
            let trimmed = rawLine.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty || trimmed.hasPrefix("#") {
                continue
            }

            let normalizedLine = trimmed.hasPrefix("export ") ? String(trimmed.dropFirst(7)) : String(trimmed)
            guard let separatorIndex = normalizedLine.firstIndex(of: "=") else {
                continue
            }

            let key = String(normalizedLine[..<separatorIndex]).trimmingCharacters(in: .whitespaces)
            let valueStart = normalizedLine.index(after: separatorIndex)
            let value = parseEnvFileValue(String(normalizedLine[valueStart...]))
            guard !key.isEmpty else {
                continue
            }
            result[key] = value
        }

        return result
    }

    private static func parseEnvFileValue(_ rawValue: String) -> String {
        let trimmed = rawValue.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else {
            return ""
        }

        if trimmed.first == "'" {
            return parseSingleQuoted(trimmed)
        }
        if trimmed.first == "\"" {
            return parseDoubleQuoted(trimmed)
        }
        return parseUnquoted(trimmed)
    }

    private static func parseSingleQuoted(_ value: String) -> String {
        let start = value.index(after: value.startIndex)
        guard let end = value[start...].firstIndex(of: "'") else {
            return parseUnquoted(value)
        }
        return String(value[start..<end])
    }

    private static func parseDoubleQuoted(_ value: String) -> String {
        var result = ""
        var index = value.index(after: value.startIndex)
        var escaping = false

        while index < value.endIndex {
            let char = value[index]
            if escaping {
                switch char {
                case "n":
                    result.append("\n")
                case "r":
                    result.append("\r")
                case "t":
                    result.append("\t")
                case "\"":
                    result.append("\"")
                case "\\":
                    result.append("\\")
                default:
                    result.append(char)
                }
                escaping = false
                index = value.index(after: index)
                continue
            }

            if char == "\\" {
                escaping = true
                index = value.index(after: index)
                continue
            }

            if char == "\"" {
                return result
            }

            result.append(char)
            index = value.index(after: index)
        }

        return parseUnquoted(value)
    }

    private static func parseUnquoted(_ value: String) -> String {
        var result = ""
        var previousWasWhitespace = false

        for char in value {
            if char == "#" && previousWasWhitespace {
                break
            }
            result.append(char)
            previousWasWhitespace = char.isWhitespace
        }

        return result.trimmingCharacters(in: .whitespaces)
    }

    private static func excludePatterns(_ list: String) -> [String] {
        list.split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }
}
