import Foundation

enum SSHRsync {
    static func preflightArgs(config: E2EConfig) -> [String] {
        sshPrefix(config) + [target(config), "echo ok"]
    }

    static func sshArgs(config: E2EConfig, remoteCommand: String) -> [String] {
        sshPrefix(config) + [target(config), remoteCommand]
    }

    static func rsyncHostToGuestArgs(config: E2EConfig) -> [String] {
        var args: [String] = [
            "rsync",
        ]
        args.append(contentsOf: optionTokens(config.rsyncOpts))
        args.append(contentsOf: rsyncExcludeArgs(config))
        args.append(contentsOf: [
            "-e",
            rsyncRemoteShell(config),
            withTrailingSlash(config.hostRoot),
            "\(target(config)):\(withTrailingSlash(config.guestRoot))"
        ])
        return args
    }

    static func clearGuestOutArgs(config: E2EConfig) -> [String] {
        sshPrefix(config) + [
            target(config),
            "rm -rf \(shellQuote(config.guestOut)) && mkdir -p \(shellQuote(config.guestOut))"
        ]
    }

    static func guestExecArgs(config: E2EConfig, guestCommand: [String]) -> [String] {
        let renderedCommand = guestCommand.map(shellQuote).joined(separator: " ")
        let remote = renderedCommand.isEmpty
            ? "cd \(shellQuote(config.guestRoot))"
            : "cd \(shellQuote(config.guestRoot)) && \(renderedCommand)"
        return sshPrefix(config) + [target(config), remote]
    }

    static func rsyncGuestToHostArgs(config: E2EConfig) -> [String] {
        [
            "rsync",
        ] + optionTokens(config.rsyncOpts) + rsyncExcludeArgs(config) + [
            "-e",
            rsyncRemoteShell(config),
            "\(target(config)):\(withTrailingSlash(config.guestOut))",
            withTrailingSlash(config.hostOut)
        ]
    }

    /// Joins argv into one line that a POSIX shell splits back into the same argv.
    static func render(_ argv: [String]) -> String {
        argv.map(shellWord).joined(separator: " ")
    }

    private static func shellWord(_ value: String) -> String {
        let plain = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789@%+=:,./_-")
        if !value.isEmpty, value.unicodeScalars.allSatisfy(plain.contains) {
            return value
        }
        if value.contains("'"), !value.contains(where: { "\"$`\\!".contains($0) }) {
            return "\"\(value)\""
        }
        return shellQuote(value)
    }

    private static func target(_ config: E2EConfig) -> String {
        "\(config.sshUser)@\(config.sshHost)"
    }

    private static func withTrailingSlash(_ path: String) -> String {
        path.hasSuffix("/") ? path : "\(path)/"
    }

    private static func sshPrefix(_ config: E2EConfig) -> [String] {
        ["ssh", "-p", String(config.sshPort), "-o", "ConnectTimeout=\(config.timeoutSSH)"] + optionTokens(config.sshOpts)
    }

    private static func rsyncRemoteShell(_ config: E2EConfig) -> String {
        (["ssh", "-p", String(config.sshPort), "-o", "ConnectTimeout=\(config.timeoutSSH)"] + optionTokens(config.sshOpts)).joined(separator: " ")
    }

    private static func rsyncExcludeArgs(_ config: E2EConfig) -> [String] {
        let excludes = config.rsyncExcludes
            .split(separator: ",", omittingEmptySubsequences: false)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .flatMap { ["--exclude", $0] }

        let excludeFile = config.rsyncExcludeFile.trimmingCharacters(in: .whitespacesAndNewlines)
        if excludeFile.isEmpty {
            return excludes
        }
        return excludes + ["--exclude-from", excludeFile]
    }

    private static func optionTokens(_ raw: String) -> [String] {
        var tokens: [String] = []
        var current = ""
        var inSingle = false
        var inDouble = false
        var escaping = false

        for char in raw {
            if escaping {
                current.append(char)
                escaping = false
                continue
            }

            if char == "\\" && !inSingle {
                escaping = true
                continue
            }

            if char == "'" && !inDouble {
                inSingle.toggle()
                continue
            }

            if char == "\"" && !inSingle {
                inDouble.toggle()
                continue
            }

            if char.isWhitespace && !inSingle && !inDouble {
                if !current.isEmpty {
                    tokens.append(current)
                    current.removeAll(keepingCapacity: true)
                }
                continue
            }

            current.append(char)
        }

        if !current.isEmpty {
            tokens.append(current)
        }
        return tokens
    }

    private static func shellQuote(_ value: String) -> String {
        if value.isEmpty {
            return "''"
        }
        let escaped = value.replacingOccurrences(of: "'", with: "'\\''")
        return "'\(escaped)'"
    }
}
