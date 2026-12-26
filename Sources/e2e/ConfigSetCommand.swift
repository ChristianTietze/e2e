import Foundation

enum ConfigSetCommand {
    static func validate(key: String, value: String) -> String? {
        guard let configKey = ConfigKey(rawValue: key) else {
            return "unknown key '\(key)'"
        }
        switch configKey.validationError(for: value) {
        case .invalidInteger?:
            return "'\(key)' requires an integer value"
        case .invalidBoolean?:
            return "'\(key)' requires a boolean value (0, 1, true, false)"
        case let .outOfRange(_, _, allowed)?:
            return "'\(key)' requires \(allowed.integerDescription)"
        case .missingRequiredKey?, .hiddenRequiredKey?, .retiredKeys?, .connectionKeysInProjectFile?, .historyOverlapsHostOut?, .clearingExcludePattern?, .invalidVersion?, nil:
            return nil
        }
    }

    /// A retired key's line takes the name and value of its replacement in `updates`, or goes when the replacement has a line too.
    static func updateEnvFile(content: String, updates: [(key: String, value: String)]) -> String {
        let updateDict = Dictionary(updates.map { ($0.key, $0.value) }, uniquingKeysWith: { _, last in last })
        let presentKeys = Set(parseEnvFileKeys(content: content).map(\.key))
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

        var droppedLines = IndexSet()
        for i in lines.indices {
            let trimmed = lines[i].trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty || trimmed.hasPrefix("#") { continue }

            let normalizedLine = trimmed.hasPrefix("export ") ? String(trimmed.dropFirst(7)) : trimmed
            guard let eqIdx = normalizedLine.firstIndex(of: "=") else { continue }
            let lineKey = String(normalizedLine[..<eqIdx]).trimmingCharacters(in: .whitespaces)
            let key = RetiredName.key(lineKey)?.replacement ?? lineKey

            if let newValue = updateDict[key] {
                if key != lineKey && presentKeys.contains(key) {
                    droppedLines.insert(i)
                    continue
                }
                let prefix = trimmed.hasPrefix("export ") ? "export " : ""
                lines[i] = "\(prefix)\(key)=\(newValue)"
                updatedKeys.insert(key)
            }
        }
        lines = lines.indices.filter { !droppedLines.contains($0) }.map { lines[$0] }

        for key in ConfigKey.allCases.map(\.rawValue) {
            if let value = updateDict[key], !updatedKeys.contains(key) {
                lines.append("\(key)=\(value)")
            }
        }

        if lines.isEmpty {
            return ""
        }
        return lines.joined(separator: "\n") + "\n"
    }

    static func parseEnvFileKeys(content: String) -> [(key: String, value: String)] {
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
        fileReader: (String) throws -> String? = contentsIfPresent,
        fileWriter: (String, String) throws -> Void = { path, content in
            let folder = URL(fileURLWithPath: path).deletingLastPathComponent()
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try content.write(toFile: path, atomically: true, encoding: .utf8)
        }
    ) -> Int32 {
        if let key {
            if let retired = RetiredName.key(key) {
                promptWriter("error: \(retired.renamed) (target: \(envFile))\n")
                return 2
            }
            guard let configKey = ConfigKey(rawValue: key) else {
                promptWriter("error: unknown key '\(key)' (target: \(envFile))\n")
                return 2
            }
            guard let value else {
                promptWriter("error: missing value for '\(key)' (target: \(envFile))\n")
                return 2
            }
            if let refusal = refusal(of: configKey, in: envFile) ?? secondProjectRefusal(creating: envFile) {
                promptWriter("error: \(refusal) (target: \(envFile))\n")
                return 1
            }
            if let error = validate(key: key, value: value) {
                promptWriter("error: \(error) (target: \(envFile))\n")
                return 1
            }
            guard let content = contents(of: envFile, reader: fileReader, writer: promptWriter) else { return 1 }
            let updated = updateEnvFile(content: content, updates: [(key, value)])
            do {
                try fileWriter(envFile, updated)
            } catch {
                promptWriter("error: could not write \(envFile): \(error.localizedDescription)\n")
                return 1
            }
            reportRenamedKeys(replacedBy: [key], in: content, envFile: envFile, writer: promptWriter)
            return 0
        }

        if let refusal = secondProjectRefusal(creating: envFile) {
            promptWriter("error: \(refusal) (target: \(envFile))\n")
            return 1
        }
        guard let content = contents(of: envFile, reader: fileReader, writer: promptWriter) else { return 1 }
        let existing = Dictionary(
            parseEnvFileKeys(content: content).map { ($0.key, $0.value) },
            uniquingKeysWith: { _, last in last }
        )
        var changes: [(key: String, value: String)] = []

        for key in ConfigKey.allCases.filter({ refusal(of: $0, in: envFile) == nil }).map(\.rawValue) {
            let current = existing[key] ?? retiredKey(replacedBy: key, in: existing).flatMap { existing[$0.name] } ?? ""
            if current.isEmpty {
                promptWriter("\(key): ")
            } else {
                promptWriter("\(key) [\(current)]: ")
            }
            guard let input = promptReader() else {
                break
            }
            let trimmed = input.trimmingCharacters(in: .whitespaces)
            let value = trimmed.isEmpty ? current : trimmed
            if value.isEmpty {
                continue
            }
            if let error = validate(key: key, value: value) {
                promptWriter("error: \(error)\n")
                return 1
            }
            if value != existing[key] {
                changes.append((key, value))
            }
        }

        if changes.isEmpty {
            return 0
        }

        let updated = updateEnvFile(content: content, updates: changes)
        do {
            try fileWriter(envFile, updated)
        } catch {
            promptWriter("error: could not write \(envFile): \(error.localizedDescription)\n")
            return 1
        }
        reportRenamedKeys(replacedBy: changes.map(\.key), in: content, envFile: envFile, writer: promptWriter)
        return 0
    }

    /// What to update: empty for a file that `reader` finds missing, nil after telling `writer` why the file cannot be read.
    private static func contents(of envFile: String, reader: (String) throws -> String?, writer: (String) -> Void) -> String? {
        do {
            return try reader(envFile) ?? ""
        } catch {
            writer("error: could not read \(envFile): \(error.localizedDescription)\n")
            return nil
        }
    }

    /// The file's text, or nil when there is no file; throws when there is one that cannot be read as UTF-8.
    private static func contentsIfPresent(_ path: String) throws -> String? {
        do {
            return try String(contentsOfFile: path, encoding: .utf8)
        } catch CocoaError.fileReadNoSuchFile {
            return nil
        }
    }

    /// Why `key` is not written to `envFile`, or nil when that file is a place for it.
    private static func refusal(of key: ConfigKey, in envFile: String) -> String? {
        let isProjectFile = directoryOfProjectFile(envFile) != nil
        return switch key.place {
        case .projectFileOnly:
            "'\(key.rawValue)' records a check of the project's usages; run `e2e changelog --done` after one"
        case .outsideProjectFile where isProjectFile:
            "'\(key.rawValue)' belongs in ~/.config/e2e/worker.env, not in the committed project file"
        case .outsideProjectFile, .anywhere:
            nil
        }
    }

    /// Why a missing `envFile` is not created, when it would be a project file below the directory of an existing project; else nil.
    private static func secondProjectRefusal(creating envFile: String) -> String? {
        guard let directory = directoryOfProjectFile(envFile) else { return nil }
        let project = ProjectDirectory(containing: directory)
        guard project.hasProjectFile, project.path != directory else { return nil }
        return "\(directory) belongs to the project of \(project.named(ProjectDirectory.projectFile)); run this in \(project.path), "
            + "or first run `e2e init` in \(directory) to make it a project of its own"
    }

    /// The directory whose `e2e/project.env` the path `envFile` names, or nil when it names another file.
    private static func directoryOfProjectFile(_ envFile: String) -> String? {
        let path = HostPath(envFile, relativeTo: FileManager.default.currentDirectoryPath).path
        let suffix = "/\(ProjectDirectory.projectFile)"
        guard path.hasSuffix(suffix) else { return nil }
        return path == suffix ? "/" : String(path.dropLast(suffix.count))
    }

    /// The retired key that `key` replaces, when `existing` sets it.
    private static func retiredKey(replacedBy key: String, in existing: [String: String]) -> RetiredName? {
        RetiredName.keys.first { $0.replacement == key && existing[$0.name] != nil }
    }

    private static func reportRenamedKeys(replacedBy keys: [String], in content: String, envFile: String, writer: (String) -> Void) {
        let existing = Dictionary(parseEnvFileKeys(content: content).map { ($0.key, $0.value) }, uniquingKeysWith: { _, last in last })
        for retired in keys.compactMap({ retiredKey(replacedBy: $0, in: existing) }) {
            writer("renamed \(retired.name) to \(retired.replacement) in \(envFile)\n")
        }
    }
}
