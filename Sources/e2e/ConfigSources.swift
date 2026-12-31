import Foundation

/// The values a file of config keys sets, with the path that messages name it by.
struct ConfigFile {
    let path: String
    let values: [String: String]
    /// Why the file could not be read, in which case `values` is empty; loading the config reports it.
    let readFailure: String?

    init(path: String, values: [String: String], readFailure: String? = nil) {
        self.path = path
        self.values = values
        self.readFailure = readFailure
    }

    /// Reads the file at `path`; one that does not exist sets nothing, and is a read failure only when `isRequired`.
    init(path: String, relativeTo workingDirectory: String, isRequired: Bool = false) {
        let file = URL(fileURLWithPath: path, relativeTo: URL(fileURLWithPath: workingDirectory, isDirectory: true)).path
        do {
            let content = try String.configFileContents(file)
            self.init(
                path: path, values: content.map(Self.values(in:)) ?? [:],
                readFailure: content == nil && isRequired ? "No such file or directory" : nil
            )
        } catch {
            self.init(path: path, values: [:], readFailure: error.localizedDescription)
        }
    }

    /// The project's `e2e/project.env`, when there is one.
    static func projectFile(of project: ProjectDirectory) -> ConfigFile? {
        project.hasProjectFile ? ConfigFile(path: project.named(ProjectDirectory.projectFile), relativeTo: project.path) : nil
    }

    /// The release this file, a project file, says the project's usages were last checked against.
    func usagesVersion() throws(ConfigLoaderError) -> Version? {
        if let readFailure {
            throw .unreadableFile(path: path, reason: readFailure)
        }
        guard let value = values[ConfigKey.version.rawValue], !value.isEmpty else { return nil }
        guard let version = Version(value) else {
            throw .invalidVersion(value: value, projectFile: path)
        }
        return version
    }

    /// `value` as a line of a config file takes it after `KEY=`: unchanged when it reads back the same, else in double quotes.
    static func written(_ value: String) -> String {
        guard values(in: "K=\(value)") != ["K": value] else { return value }
        let escapes = [("\\", "\\\\"), ("\"", "\\\""), ("\n", "\\n"), ("\r", "\\r")]
        return "\"" + escapes.reduce(value) { $0.replacingOccurrences(of: $1.0, with: $1.1) } + "\""
    }

    private static func values(in content: String) -> [String: String] {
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
            let value = parseValue(String(normalizedLine[valueStart...]))
            guard !key.isEmpty else {
                continue
            }
            result[key] = value
        }

        return result
    }

    private static func parseValue(_ rawValue: String) -> String {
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
}

/// An empty value in `source` that overrides the one in `hiddenSource`.
struct HidingEmptyValue: Equatable {
    let source: String
    let hiddenSource: String
}

/// Everything a config is resolved from.
struct ConfigSources {
    /// What relative paths in the values resolve against, and where the project's config files are.
    let project: ProjectDirectory
    /// `~/.config/e2e/worker.env`, whether it exists or not; nil without a home.
    var workerFilePath: String?
    /// The file at `workerFilePath`; the same value as the last of `files` when that is named as the env file.
    var workerFile: ConfigFile?
    /// The project's `e2e/project.env`, when there is one.
    var projectFile: ConfigFile?
    /// The env file, when e2e found it by itself instead of the command line naming it.
    var foundEnvFile: ConfigFile?
    /// Each file once, lowest precedence first; the environment overrides them all.
    var files: [ConfigFile] = []
    let environment: [String: String]

    /// `envFilePath` is relative to `workingDirectory`, also inside a project; the file may be missing unless `requiresEnvFile`.
    static func read(
        environment: [String: String], envFilePath: String, requiresEnvFile: Bool = false, workingDirectory: String
    ) -> ConfigSources {
        let workerFilePath = workerFilePath(environment: environment)
        let project = ProjectDirectory(containing: workingDirectory)
        let projectFile = ConfigFile.projectFile(of: project)
        let envFile = ConfigFile(path: envFilePath, relativeTo: workingDirectory, isRequired: requiresEnvFile)
        let isEnvFile = { (path: String) in
            HostPath(path, relativeTo: workingDirectory).resolved == HostPath(envFilePath, relativeTo: workingDirectory).resolved
        }
        let workerFile = workerFilePath.map { isEnvFile($0) ? envFile : ConfigFile(path: $0, relativeTo: workingDirectory) }
        let sharedFiles = [workerFile, projectFile].compactMap { $0 }.filter { !isEnvFile($0.path) }
        return ConfigSources(
            project: project,
            workerFilePath: workerFilePath,
            workerFile: workerFile,
            projectFile: projectFile,
            foundEnvFile: requiresEnvFile ? nil : envFile,
            files: sharedFiles + [envFile],
            environment: environment
        )
    }

    /// `~/.config/e2e/worker.env`, whether it exists or not; nil without a home.
    static func workerFilePath(environment: [String: String]) -> String? {
        environment["HOME"].flatMap { home in
            home.isEmpty ? nil : (home as NSString).appendingPathComponent(".config/e2e/worker.env")
        }
    }

    /// The value the highest source that sets `key` gives it, and that source's name; nil when no source sets it, or when that value is empty and not a word list.
    func setting(_ key: ConfigKey) -> (value: String, source: String)? {
        guard let setting = settings(key).first, !setting.value.isEmpty || key.valueKind == .words else {
            return nil
        }
        return setting
    }

    /// The empty value that keeps `key` unset although a lower source gives it a value, if there is one.
    func hidingEmptyValue(_ key: ConfigKey) -> HidingEmptyValue? {
        let settings = settings(key)
        guard let highest = settings.first, highest.value.isEmpty, let hidden = settings.first(where: { !$0.value.isEmpty }) else {
            return nil
        }
        return HidingEmptyValue(source: highest.source, hiddenSource: hidden.source)
    }

    /// What each source that sets `key` gives it, empty values included, highest precedence first.
    private func settings(_ key: ConfigKey) -> [(value: String, source: String)] {
        let inEnvironment = environment[key.rawValue]
        let (environmentValue, files): (String?, [ConfigFile]) = switch key.place {
        case .anywhere, .outsideProjectFile, .outsideProjectFiles: (inEnvironment, files)
        case .projectFileOnly: (nil, [projectFile].compactMap { $0 })
        case .workerFileOnly: (inEnvironment.map(isBlank) == true ? "" : nil, [workerFile].compactMap { $0 })
        }
        let fromEnvironment = environmentValue.map { (value: $0, source: Self.environmentName) }
        return [fromEnvironment].compactMap { $0 } + files.reversed().compactMap { file in
            file.values[key.rawValue].map { (value: $0, source: file.path) }
        }
    }

    /// What `setting` calls the environment as a source.
    static let environmentName = "environment"

    /// The first source other than the worker file that names a start command; an empty one in the environment is no command.
    var misplacedWorkerStart: String? {
        let key = ConfigKey.workerStart.rawValue
        if let value = environment[key], !isBlank(value) { return Self.environmentName }
        return files.first { $0.path != workerFile?.path && $0.values[key] != nil }?.path
    }

    /// The file that a repository may bring and that sets rsync's options.
    var misplacedRsyncOptions: String? {
        [projectFile, foundEnvFile].compactMap { $0 }
            .first { $0.path != workerFile?.path && $0.values[ConfigKey.rsyncOpts.rawValue] != nil }?.path
    }

    static let removedSSHOptionsKey = "E2E_SSH_OPTS"

    /// Every source that sets the removed ssh options, even to an empty value.
    var settingRemovedSSHOptions: [String] {
        files.filter { $0.values[Self.removedSSHOptionsKey] != nil }.map(\.path)
            + (environment[Self.removedSSHOptionsKey] == nil ? [] : [Self.environmentName])
    }

    private func isBlank(_ value: String) -> Bool { value.allSatisfy(\.isWhitespace) }

    /// The connection keys that the project file sets, which is no place for them.
    var connectionKeysInProjectFile: [ConfigKey] {
        ConfigKey.allCases.filter { $0.place == .outsideProjectFile && projectFile?.values[$0.rawValue] != nil }
    }

    var retiredKeys: [RetiredKeyUse] {
        RetiredKeyUse.find(files: files, environment: environment)
    }
}
