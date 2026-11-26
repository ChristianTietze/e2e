import Foundation

enum ConfigLoaderError: Error, Equatable {
    case missingRequiredKey(String)
    case invalidInteger(key: String, value: String)
    case invalidBoolean(key: String, value: String)
}

struct ConfigSources {
    let dotenv: [String: String]
    let environment: [String: String]
    let dotenvPath: String
}

enum ConfigLoader {
    static func load(
        dotenvPath: String = ".e2e.env",
        workingDirectory: String = FileManager.default.currentDirectoryPath
    ) throws -> E2EConfig {
        try load(from: ProcessInfo.processInfo.environment, dotenvPath: dotenvPath, workingDirectory: workingDirectory)
    }

    static func load(
        from env: [String: String],
        dotenvPath: String,
        workingDirectory: String = FileManager.default.currentDirectoryPath
    ) throws -> E2EConfig {
        let dotenvValues = loadDotenvFile(at: dotenvPath, workingDirectory: workingDirectory)
        return try load(from: env, dotenv: dotenvValues, workingDirectory: workingDirectory)
    }

    static func loadWithSources(
        dotenvPath: String = ".e2e.env",
        workingDirectory: String = FileManager.default.currentDirectoryPath
    ) throws -> (E2EConfig, ConfigSources) {
        try loadWithSources(
            from: ProcessInfo.processInfo.environment,
            dotenvPath: dotenvPath,
            workingDirectory: workingDirectory
        )
    }

    static func loadWithSources(
        from env: [String: String],
        dotenvPath: String,
        workingDirectory: String = FileManager.default.currentDirectoryPath
    ) throws -> (E2EConfig, ConfigSources) {
        let dotenvValues = loadDotenvFile(at: dotenvPath, workingDirectory: workingDirectory)
        let config = try load(from: env, dotenv: dotenvValues, workingDirectory: workingDirectory)
        let sources = ConfigSources(dotenv: dotenvValues, environment: env, dotenvPath: dotenvPath)
        return (config, sources)
    }

    static func load(
        from env: [String: String],
        workingDirectory: String = FileManager.default.currentDirectoryPath
    ) throws -> E2EConfig {
        try load(from: env, dotenv: [:], workingDirectory: workingDirectory)
    }

    /// Relative paths in the values, and the default exclude file lookup, resolve against `workingDirectory`.
    static func load(
        from env: [String: String],
        dotenv: [String: String],
        workingDirectory: String = FileManager.default.currentDirectoryPath
    ) throws -> E2EConfig {
        let workingDirectoryURL = URL(fileURLWithPath: workingDirectory, isDirectory: true)
        var merged = dotenv
        for (key, value) in env {
            merged[key] = value
        }

        let sshHost = try required("E2E_SSH_HOST", from: merged)
        let sshUser = try required("E2E_SSH_USER", from: merged)
        let hostRoot = try required("E2E_HOST_ROOT", from: merged)
        let guestRoot = try required("E2E_GUEST_ROOT", from: merged)
        let guestOut = try required("E2E_GUEST_OUT", from: merged)
        let hostOut = try required("E2E_HOST_OUT", from: merged)

        return E2EConfig(
            sshHost: sshHost,
            sshUser: sshUser,
            sshPort: try intValue("E2E_SSH_PORT", defaultValue: 22, from: merged),
            sshOpts: ShellWords(parsing: merged["E2E_SSH_OPTS"] ?? "-o BatchMode=yes -o StrictHostKeyChecking=accept-new"),
            hostRoot: normalizeHostPath(hostRoot, workingDirectory: workingDirectoryURL),
            guestRoot: guestRoot,
            guestOut: guestOut,
            hostOut: normalizeHostPath(hostOut, workingDirectory: workingDirectoryURL),
            rsyncOpts: ShellWords(parsing: merged["E2E_RSYNC_OPTS"] ?? "-az --delete --mkpath"),
            rsyncExcludes: excludePatterns(merged["E2E_RSYNC_EXCLUDES"] ?? ""),
            rsyncExcludeFile: rsyncExcludeFileValue(from: merged, workingDirectory: workingDirectoryURL),
            clearGuestOut: try boolValue("E2E_CLEAR_GUEST_OUT", defaultValue: true, from: merged),
            timeoutSSH: try intValue("E2E_TIMEOUT_SSH", defaultValue: 5, from: merged),
            printCommand: try boolValue("E2E_PRINT_COMMAND", defaultValue: false, from: merged),
            traceFile: nonEmpty("E2E_TRACE_FILE", from: merged)
        )
    }

    private static func required(_ key: String, from values: [String: String]) throws -> String {
        guard let value = values[key], !value.isEmpty else {
            throw ConfigLoaderError.missingRequiredKey(key)
        }
        return value
    }

    private static func nonEmpty(_ key: String, from values: [String: String]) -> String? {
        guard let value = values[key], !value.isEmpty else {
            return nil
        }
        return value
    }

    private static func intValue(_ key: String, defaultValue: Int, from values: [String: String]) throws -> Int {
        guard let rawValue = values[key], !rawValue.isEmpty else {
            return defaultValue
        }
        guard let parsed = Int(rawValue) else {
            throw ConfigLoaderError.invalidInteger(key: key, value: rawValue)
        }
        return parsed
    }

    private static func boolValue(_ key: String, defaultValue: Bool, from values: [String: String]) throws -> Bool {
        guard let rawValue = values[key], !rawValue.isEmpty else {
            return defaultValue
        }

        switch rawValue.lowercased() {
        case "1", "true":
            return true
        case "0", "false":
            return false
        default:
            throw ConfigLoaderError.invalidBoolean(key: key, value: rawValue)
        }
    }

    private static func loadDotenvFile(at path: String, workingDirectory: String) -> [String: String] {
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
            let value = parseDotenvValue(String(normalizedLine[valueStart...]))
            guard !key.isEmpty else {
                continue
            }
            result[key] = value
        }

        return result
    }

    private static func parseDotenvValue(_ rawValue: String) -> String {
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

    private static func rsyncExcludeFileValue(from values: [String: String], workingDirectory: URL) -> String? {
        if let configuredExcludeFile = values["E2E_RSYNC_EXCLUDE_FILE"]?.trimmingCharacters(in: .whitespacesAndNewlines),
           !configuredExcludeFile.isEmpty {
            return configuredExcludeFile
        }

        let defaultExcludeFile = "e2e/excludes.rsync"
        let defaultExcludeFileExists = FileManager.default.fileExists(
            atPath: workingDirectory.appendingPathComponent(defaultExcludeFile).path
        )
        return defaultExcludeFileExists ? defaultExcludeFile : nil
    }

    /// Makes the path absolute and removes `.` and `..` lexically, so the result never depends on what exists on disk.
    private static func normalizeHostPath(_ path: String, workingDirectory: URL) -> String {
        let expandedPath = NSString(string: path).expandingTildeInPath
        return URL(fileURLWithPath: expandedPath, relativeTo: workingDirectory).absoluteURL.standardized.path
    }
}
