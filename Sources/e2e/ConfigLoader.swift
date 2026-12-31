import Foundation

enum ConfigLoaderError: Error, Equatable {
    /// `file` is the config file to offer for setting the key.
    case missingRequiredKey(ConfigKey, file: String? = nil)
    /// The key has a value in one source, but an empty one in a source above it.
    case hiddenRequiredKey(ConfigKey, by: HidingEmptyValue)
    case invalidInteger(key: ConfigKey, value: String)
    case invalidBoolean(key: ConfigKey, value: String)
    case outOfRange(key: ConfigKey, value: String, allowed: ClosedRange<Int>)
    /// Every retired key that is set, never empty.
    case retiredKeys([RetiredKeyUse])
    /// The committed project file sets these keys, never empty, which belong in the worker file.
    case connectionKeysInProjectFile([ConfigKey], projectFile: String, workerFile: String)
    /// `source`, a file or the environment, names a start command, which only the worker file may.
    case workerStartOutsideWorkerFile(source: String, workerFile: String)
    /// ssh or rsync could read the value as an option, a path or a command.
    case unsafeLogin(key: ConfigKey, value: String)
    /// Every source that still sets the removed ssh options, never empty.
    case removedSSHOptions(sources: [String])
    /// `file` may come with a repository, which must not choose rsync's options.
    case rsyncOptionsInProjectFiles(file: String, workerFile: String)
    /// The start command's first word is not an absolute path.
    case relativeStartCommand(value: String)
    /// The project file's `E2E_VERSION` is not a release's version.
    case invalidVersion(value: String, projectFile: String)
    case unreadableFile(path: String, reason: String)
    /// The history equals host out or one lies inside the other, so a pull would overwrite the history.
    case historyOverlapsHostOut(history: HostPath, hostOut: HostPath)
    /// `source`, a key or a file, holds the rsync rule '!', which clears every pattern given before it.
    case clearingExcludePattern(source: String)

    /// What to change so that the config loads, one entry per problem.
    var remedies: [String] {
        switch self {
        case let .missingRequiredKey(key, file?):
            ["set \(key.rawValue) in \(file), the environment or --env-file"]
        case let .missingRequiredKey(key, nil):
            ["set \(key.rawValue) in env or --env-file"]
        case let .hiddenRequiredKey(key, empty):
            ["set \(key.rawValue) in \(empty.source == ConfigSources.environmentName ? "the environment" : empty.source), "
                + "where it is empty and hides the value in \(empty.hiddenSource), or remove it there"]
        case let .invalidInteger(key, value):
            ["set \(key.rawValue) to a valid integer (current: '\(value)')"]
        case let .invalidBoolean(key, value):
            ["set \(key.rawValue) to 1/0 or true/false (current: '\(value)')"]
        case let .outOfRange(key, value, allowed):
            ["set \(key.rawValue) to \(allowed.integerDescription) (current: '\(value)')"]
        case let .retiredKeys(uses):
            uses.map(\.hint)
        case let .connectionKeysInProjectFile(keys, projectFile, workerFile):
            keys.map { "\($0.rawValue) belongs in \(workerFile), not in the committed \(projectFile); move it there" }
        case let .workerStartOutsideWorkerFile(source, workerFile):
            ["\(ConfigKey.workerStart.rawValue) names a command that runs on this host, so it belongs in \(workerFile); remove it from \(source)"]
        case let .unsafeLogin(key, value):
            ["set \(key.rawValue) to a plain \(key == .sshUser ? "user name" : "hostname or IP address") (current: '\(value)')"]
        case let .removedSSHOptions(sources):
            sources.map { "\(ConfigSources.removedSSHOptionsKey) was removed in 0.20; put the options for the worker's hostname in ~/.ssh/config, and remove it from \($0)" }
        case let .rsyncOptionsInProjectFiles(file, workerFile):
            ["\(ConfigKey.rsyncOpts.rawValue) can make rsync write any file on this host, so it belongs in \(workerFile); move it there from \(file)"]
        case let .relativeStartCommand(value):
            ["start \(ConfigKey.workerStart.rawValue) with an absolute path, without ~ or variables (current: '\(value)')"]
        case let .invalidVersion(value, projectFile):
            ["set \(ConfigKey.version.rawValue) in \(projectFile) to a release such as \(Version.current) (current: '\(value)')"]
        case let .unreadableFile(path, reason):
            ["check \(path), which cannot be read (\(reason))"]
        case let .historyOverlapsHostOut(history, hostOut):
            ["set E2E_HISTORY_DIR and E2E_HOST_OUT so that neither lies inside the other, since each pull overwrites host out (current: E2E_HISTORY_DIR '\(history.path)', E2E_HOST_OUT '\(hostOut.path)')"]
        case let .clearingExcludePattern(source):
            ["remove the pattern '!' from \(source): it would clear the patterns that keep e2e/local.env and the history off the worker"]
        }
    }
}

enum ConfigLoader {
    /// Throws for any retired key set in a file or in the environment, naming where it is set.
    static func load(_ sources: ConfigSources) throws(ConfigLoaderError) -> E2EConfig {
        let retired = sources.retiredKeys
        guard retired.isEmpty else {
            throw .retiredKeys(retired)
        }
        return try resolve(sources)
    }

    /// Resolves the current keys even when retired ones are set; `ConfigSources.retiredKeys` lists those.
    static func resolve(_ sources: ConfigSources) throws(ConfigLoaderError) -> E2EConfig {
        for file in sources.files {
            if let reason = file.readFailure {
                throw .unreadableFile(path: file.path, reason: reason)
            }
        }
        let misplaced = sources.connectionKeysInProjectFile
        if let projectFile = sources.projectFile, !misplaced.isEmpty {
            throw .connectionKeysInProjectFile(
                misplaced, projectFile: projectFile.path, workerFile: sources.workerFilePath ?? "~/.config/e2e/worker.env"
            )
        }

        let workerFile = sources.workerFilePath ?? "~/.config/e2e/worker.env"
        let settingSSHOptions = sources.settingRemovedSSHOptions
        if !settingSSHOptions.isEmpty {
            throw .removedSSHOptions(sources: settingSSHOptions)
        }
        if let source = sources.misplacedWorkerStart {
            throw .workerStartOutsideWorkerFile(source: source, workerFile: workerFile)
        }
        if let file = sources.misplacedRsyncOptions {
            throw .rsyncOptionsInProjectFiles(file: file, workerFile: workerFile)
        }

        let version = try sources.projectFile?.usagesVersion()
        let projectDirectory = sources.project.path
        let values = ConfiguredValues(sources: sources)

        let hostname = try values.checked(.sshHost)
        let ssh = WorkerConnection(
            user: try values.checked(.sshUser),
            hostname: hostname,
            port: try values.integer(.sshPort),
            connectTimeout: try values.integer(.connectTimeout)
        )
        let hostRoot = try values.string(.hostRoot)
        let workerRoot = values.configured(.workerRoot).map { WorkerPath(path: $0) }
        let hostOutPath = HostPath(try values.string(.hostOut), relativeTo: projectDirectory)
        let historyDir = values.hostPath(.historyDir, hostRoot: HostPath(hostRoot, relativeTo: projectDirectory))
        if historyDir.overlaps(hostOutPath) || historyDir.resolved.overlaps(hostOutPath.resolved) {
            throw ConfigLoaderError.historyOverlapsHostOut(history: historyDir, hostOut: hostOutPath)
        }

        let rsyncExcludes = excludePatterns(values.configured(.rsyncExcludes) ?? "")
        if rsyncExcludes.contains(clearingPattern) {
            throw .clearingExcludePattern(source: ConfigKey.rsyncExcludes.rawValue)
        }
        let rsyncExcludeFile = values.hostPath(.rsyncExcludeFile)
        if let rsyncExcludeFile, excludeFileLines(rsyncExcludeFile).contains(clearingPattern) {
            throw .clearingExcludePattern(source: rsyncExcludeFile.path)
        }

        return E2EConfig(
            project: sources.project,
            ssh: ssh,
            workerStart: try values.workerStart(for: ssh),
            hostRoot: HostPath(hostRoot, relativeTo: projectDirectory),
            workerRoot: workerRoot,
            emptyValueHidingWorkerRoot: sources.hidingEmptyValue(.workerRoot),
            workerOut: values.workerPath(.workerOut, workerRoot: workerRoot),
            lockWait: try values.integer(.lockWait),
            hostOut: hostOutPath,
            historyDir: historyDir,
            rsyncOpts: ShellWords(parsing: try values.string(.rsyncOpts)),
            rsyncExcludes: rsyncExcludes,
            rsyncExcludeFile: rsyncExcludeFile,
            clearWorkerOut: try values.boolean(.clearWorkerOut),
            printCommand: try values.boolean(.printCommand),
            traceFile: values.hostPath(.traceFile),
            version: version
        )
    }

    /// The values the sources set, read by key with each key's default.
    private struct ConfiguredValues {
        let sources: ConfigSources

        private var projectDirectory: String { sources.project.path }

        func configured(_ key: ConfigKey) -> String? {
            sources.setting(key)?.value
        }

        /// The configured value, else the default value; throws for a required key without one.
        func string(_ key: ConfigKey) throws(ConfigLoaderError) -> String {
            if let value = configured(key) {
                return value
            }
            guard case let .value(defaultValue) = key.defaultValue else {
                if let empty = sources.hidingEmptyValue(key) {
                    throw .hiddenRequiredKey(key, by: empty)
                }
                // Only the worker's login is required, and the worker file is its place.
                throw .missingRequiredKey(key, file: sources.workerFilePath)
            }
            return defaultValue
        }

        /// `string(key)`, refused when it is not valid for the key.
        func checked(_ key: ConfigKey) throws(ConfigLoaderError) -> String {
            let value = try string(key)
            if let error = key.validationError(for: value) { throw error }
            return value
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

        /// Nil without a start command, or with an empty one, which turns the start off.
        func workerStart(for worker: WorkerConnection) throws(ConfigLoaderError) -> WorkerStart? {
            guard let value = configured(.workerStart) else { return nil }
            if let error = ConfigKey.workerStart.validationError(for: value) { throw error }
            let command = ShellWords(parsing: value)
            guard !command.words.isEmpty else { return nil }
            return WorkerStart(command: command, otherWorker: workerFileWorker(ifNot: worker))
        }

        private func workerFileWorker(ifNot worker: WorkerConnection) -> String? {
            let named = sources.workerFile?.values ?? [:]
            guard let hostname = named[ConfigKey.sshHost.rawValue], !hostname.isEmpty else { return "a worker that the worker file does not name" }
            let port = named[ConfigKey.sshPort.rawValue].flatMap { $0.isEmpty ? nil : $0 } ?? "22"
            let isSame = hostname.lowercased() == worker.hostname.lowercased() && Int(port) == worker.port.number
            return isSame ? nil : "\(hostname) port \(port)"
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

        /// The configured path trimmed of surrounding whitespace, else the default inside the project directory or `hostRoot`.
        func hostPath(_ key: ConfigKey, hostRoot: HostPath) -> HostPath {
            if let path = configured(key)?.trimmingCharacters(in: .whitespacesAndNewlines), !path.isEmpty {
                return HostPath(path, relativeTo: projectDirectory)
            }
            guard case let .inProject(path, pathInHostRoot) = key.defaultValue else {
                preconditionFailure("\(key.rawValue) has no default inside the project")
            }
            return sources.project.hasProjectFile
                ? HostPath(path, relativeTo: projectDirectory)
                : HostPath(pathInHostRoot, relativeTo: hostRoot.path)
        }

        /// The configured path trimmed of surrounding whitespace, else the default file when it exists.
        func hostPath(_ key: ConfigKey) -> HostPath? {
            if let path = configured(key)?.trimmingCharacters(in: .whitespacesAndNewlines), !path.isEmpty {
                return HostPath(path, relativeTo: projectDirectory)
            }
            guard case let .fileIfExists(path) = key.defaultValue else {
                return nil
            }
            let defaultFile = HostPath(path, relativeTo: projectDirectory)
            return FileManager.default.fileExists(atPath: defaultFile.path) ? defaultFile : nil
        }
    }

    /// What rsync reads as "clear the list" instead of a pattern, when it is all of a line or argument.
    private static let clearingPattern = "!"

    /// Empty for a file that cannot be read, which rsync reports.
    private static func excludeFileLines(_ file: HostPath) -> [String] {
        guard let data = FileManager.default.contents(atPath: file.path) else {
            return []
        }
        return String(decoding: data, as: UTF8.self).split(whereSeparator: \.isNewline).map(String.init)
    }

    private static func excludePatterns(_ list: String) -> [String] {
        list.split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }
}
