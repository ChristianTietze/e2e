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
    static func load(dotenvPath: String = ".e2e.env") throws -> E2EConfig {
        let dotenvValues = loadDotenvFile(at: dotenvPath)
        return try load(from: ProcessInfo.processInfo.environment, dotenv: dotenvValues)
    }

    static func load(from env: [String: String], dotenvPath: String) throws -> E2EConfig {
        let dotenvValues = loadDotenvFile(at: dotenvPath)
        return try load(from: env, dotenv: dotenvValues)
    }

    static func loadWithSources(dotenvPath: String = ".e2e.env") throws -> (E2EConfig, ConfigSources) {
        let env = ProcessInfo.processInfo.environment
        let dotenvValues = loadDotenvFile(at: dotenvPath)
        let config = try load(from: env, dotenv: dotenvValues)
        let sources = ConfigSources(dotenv: dotenvValues, environment: env, dotenvPath: dotenvPath)
        return (config, sources)
    }

    static func loadWithSources(from env: [String: String], dotenvPath: String) throws -> (E2EConfig, ConfigSources) {
        let dotenvValues = loadDotenvFile(at: dotenvPath)
        let config = try load(from: env, dotenv: dotenvValues)
        let sources = ConfigSources(dotenv: dotenvValues, environment: env, dotenvPath: dotenvPath)
        return (config, sources)
    }

    static func load(from env: [String: String]) throws -> E2EConfig {
        try load(from: env, dotenv: [:])
    }

    static func load(from env: [String: String], dotenv: [String: String]) throws -> E2EConfig {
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

        let normalizedHostRoot = normalizeHostPath(hostRoot)

        return E2EConfig(
            sshHost: sshHost,
            sshUser: sshUser,
            sshPort: try intValue("E2E_SSH_PORT", defaultValue: 22, from: merged),
            sshOpts: ShellWords(parsing: merged["E2E_SSH_OPTS"] ?? "-o BatchMode=yes -o StrictHostKeyChecking=accept-new"),
            hostRoot: normalizedHostRoot,
            guestRoot: guestRoot,
            guestOut: guestOut,
            hostOut: normalizeHostPath(hostOut),
            rsyncOpts: ShellWords(parsing: merged["E2E_RSYNC_OPTS"] ?? "-az --delete --mkpath"),
            rsyncExcludes: merged["E2E_RSYNC_EXCLUDES"] ?? "",
            rsyncExcludeFile: rsyncExcludeFileValue(from: merged),
            clearGuestOut: try boolValue("E2E_CLEAR_GUEST_OUT", defaultValue: true, from: merged),
            timeoutSSH: try intValue("E2E_TIMEOUT_SSH", defaultValue: 5, from: merged),
            printCommand: try boolValue("E2E_PRINT_COMMAND", defaultValue: false, from: merged),
            traceFile: merged["E2E_TRACE_FILE"] ?? ""
        )
    }

    private static func required(_ key: String, from values: [String: String]) throws -> String {
        guard let value = values[key], !value.isEmpty else {
            throw ConfigLoaderError.missingRequiredKey(key)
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

    private static func loadDotenvFile(at path: String) -> [String: String] {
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

    private static func rsyncExcludeFileValue(from values: [String: String]) -> String {
        if let configuredExcludeFile = values["E2E_RSYNC_EXCLUDE_FILE"], !configuredExcludeFile.isEmpty {
            return configuredExcludeFile
        }

        let defaultExcludeFile = "e2e/excludes.rsync"
        return FileManager.default.fileExists(atPath: defaultExcludeFile) ? defaultExcludeFile : ""
    }

    /// Makes the path absolute and removes `.` and `..` lexically, so the result never depends on what exists on disk.
    private static func normalizeHostPath(_ path: String) -> String {
        let expandedPath = NSString(string: path).expandingTildeInPath
        let currentDirectory = URL(fileURLWithPath: FileManager.default.currentDirectoryPath, isDirectory: true)
        return URL(fileURLWithPath: expandedPath, relativeTo: currentDirectory).absoluteURL.standardized.path
    }
}
