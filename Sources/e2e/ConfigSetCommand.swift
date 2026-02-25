import Foundation

enum ConfigSetCommand {
    enum ValueType {
        case string
        case integer
        case boolean
    }

    static let keyTypes: [(key: String, type: ValueType)] = [
        ("E2E_SSH_HOST", .string),
        ("E2E_SSH_USER", .string),
        ("E2E_SSH_PORT", .integer),
        ("E2E_SSH_OPTS", .string),
        ("E2E_HOST_ROOT", .string),
        ("E2E_GUEST_ROOT", .string),
        ("E2E_GUEST_OUT", .string),
        ("E2E_HOST_OUT", .string),
        ("E2E_RSYNC_OPTS", .string),
        ("E2E_RSYNC_EXCLUDES", .string),
        ("E2E_RSYNC_EXCLUDE_FILE", .string),
        ("E2E_CLEAR_GUEST_OUT", .boolean),
        ("E2E_TIMEOUT_SSH", .integer),
        ("E2E_PRINT_COMMAND", .boolean),
        ("E2E_TRACE_FILE", .string),
    ]

    static func validate(key: String, value: String) -> String? {
        guard let entry = keyTypes.first(where: { $0.key == key }) else {
            return "unknown key '\(key)'"
        }
        switch entry.type {
        case .string:
            return nil
        case .integer:
            guard Int(value) != nil else {
                return "'\(key)' requires an integer value"
            }
            return nil
        case .boolean:
            switch value.lowercased() {
            case "0", "1", "true", "false":
                return nil
            default:
                return "'\(key)' requires a boolean value (0, 1, true, false)"
            }
        }
    }

    static func updateDotenv(content: String, updates: [(key: String, value: String)]) -> String {
        let updateDict = Dictionary(updates.map { ($0.key, $0.value) }, uniquingKeysWith: { _, last in last })
        var updatedKeys = Set<String>()

        var lines: [String]
        if content.isEmpty {
            lines = []
        } else {
            lines = content.components(separatedBy: "\n")
            if content.hasSuffix("\n") && lines.last == "" {
                lines.removeLast()
            }
        }

        for i in lines.indices {
            let trimmed = lines[i].trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty || trimmed.hasPrefix("#") { continue }

            let normalizedLine = trimmed.hasPrefix("export ") ? String(trimmed.dropFirst(7)) : trimmed
            guard let eqIdx = normalizedLine.firstIndex(of: "=") else { continue }
            let key = String(normalizedLine[..<eqIdx]).trimmingCharacters(in: .whitespaces)

            if let newValue = updateDict[key] {
                let prefix = trimmed.hasPrefix("export ") ? "export " : ""
                lines[i] = "\(prefix)\(key)=\(newValue)"
                updatedKeys.insert(key)
            }
        }

        for (key, _) in keyTypes {
            if let value = updateDict[key], !updatedKeys.contains(key) {
                lines.append("\(key)=\(value)")
            }
        }

        if lines.isEmpty {
            return ""
        }
        return lines.joined(separator: "\n") + "\n"
    }

    static func parseDotenvKeys(content: String) -> [(key: String, value: String)] {
        var result: [(key: String, value: String)] = []
        for rawLine in content.components(separatedBy: "\n") {
            let trimmed = rawLine.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty || trimmed.hasPrefix("#") { continue }
            let normalizedLine = trimmed.hasPrefix("export ") ? String(trimmed.dropFirst(7)) : String(trimmed)
            guard let eqIdx = normalizedLine.firstIndex(of: "=") else { continue }
            let key = String(normalizedLine[..<eqIdx]).trimmingCharacters(in: .whitespaces)
            var value = String(normalizedLine[normalizedLine.index(after: eqIdx)...])
            if value.count >= 2,
               let first = value.first, (first == "\"" || first == "'"),
               value.last == first {
                value = String(value.dropFirst().dropLast())
            }
            if !key.isEmpty {
                result.append((key, value))
            }
        }
        return result
    }

    static func run(
        key: String?,
        value: String?,
        envFile: String,
        promptReader: () -> String? = { readLine() },
        promptWriter: (String) -> Void = { fputs($0, stderr) },
        fileReader: (String) -> String? = { try? String(contentsOfFile: $0, encoding: .utf8) },
        fileWriter: (String, String) throws -> Void = { path, content in
            try content.write(toFile: path, atomically: true, encoding: .utf8)
        }
    ) -> Int32 {
        if let key {
            guard keyTypes.contains(where: { $0.key == key }) else {
                promptWriter("error: unknown key '\(key)' (target: \(envFile))\n")
                return 2
            }
            guard let value else {
                promptWriter("error: missing value for '\(key)' (target: \(envFile))\n")
                return 2
            }
            if let error = validate(key: key, value: value) {
                promptWriter("error: \(error) (target: \(envFile))\n")
                return 1
            }
            let content = fileReader(envFile) ?? ""
            let updated = updateDotenv(content: content, updates: [(key, value)])
            do {
                try fileWriter(envFile, updated)
            } catch {
                promptWriter("error: could not write \(envFile): \(error.localizedDescription)\n")
                return 1
            }
            return 0
        }

        let content = fileReader(envFile) ?? ""
        let existing = Dictionary(
            parseDotenvKeys(content: content).map { ($0.key, $0.value) },
            uniquingKeysWith: { _, last in last }
        )
        var changes: [(key: String, value: String)] = []

        for (key, _) in keyTypes {
            let current = existing[key] ?? ""
            if current.isEmpty {
                promptWriter("\(key): ")
            } else {
                promptWriter("\(key) [\(current)]: ")
            }
            guard let input = promptReader() else {
                break
            }
            let trimmed = input.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty {
                continue
            }
            if let error = validate(key: key, value: trimmed) {
                promptWriter("error: \(error)\n")
                return 1
            }
            if trimmed != current {
                changes.append((key, trimmed))
            }
        }

        if changes.isEmpty {
            return 0
        }

        let updated = updateDotenv(content: content, updates: changes)
        do {
            try fileWriter(envFile, updated)
        } catch {
            promptWriter("error: could not write \(envFile): \(error.localizedDescription)\n")
            return 1
        }
        return 0
    }
}
