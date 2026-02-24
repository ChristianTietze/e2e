import Foundation

enum ConfigLoaderError: Error, Equatable {
    case missingRequiredKey(String)
    case invalidInteger(key: String, value: String)
    case invalidBoolean(key: String, value: String)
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

        return E2EConfig(
            sshHost: sshHost,
            sshUser: sshUser,
            sshPort: try intValue("E2E_SSH_PORT", defaultValue: 22, from: merged),
            sshOpts: merged["E2E_SSH_OPTS"] ?? "-o BatchMode=yes -o StrictHostKeyChecking=accept-new",
            hostRoot: hostRoot,
            guestRoot: guestRoot,
            guestOut: guestOut,
            hostOut: hostOut,
            rsyncOpts: merged["E2E_RSYNC_OPTS"] ?? "-az --delete --mkpath",
            rsyncExcludes: rsyncExcludeFileValue(from: merged),
            clearGuestOut: try boolValue("E2E_CLEAR_GUEST_OUT", defaultValue: true, from: merged),
            timeoutSSH: try intValue("E2E_TIMEOUT_SSH", defaultValue: 5, from: merged),
            logDir: merged["E2E_LOG_DIR"] ?? "./.e2e-logs",
            saveLog: try boolValue("E2E_SAVE_LOG", defaultValue: false, from: merged),
            printCommand: try boolValue("E2E_PRINT_COMMAND", defaultValue: false, from: merged)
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
            let value = String(normalizedLine[valueStart...]).trimmingCharacters(in: .whitespaces)
            guard !key.isEmpty else {
                continue
            }
            result[key] = value
        }

        return result
    }

    private static func rsyncExcludeFileValue(from values: [String: String]) -> String {
        if let configuredExcludeFile = values["E2E_RSYNC_EXCLUDE_FILE"], !configuredExcludeFile.isEmpty {
            return configuredExcludeFile
        }

        if let legacyExcludeFile = values["E2E_RSYNC_EXCLUDES"], !legacyExcludeFile.isEmpty {
            return legacyExcludeFile
        }

        let defaultExcludeFile = "e2e/excludes.rsync"
        return FileManager.default.fileExists(atPath: defaultExcludeFile) ? defaultExcludeFile : ""
    }
}
