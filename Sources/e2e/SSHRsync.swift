import Foundation

enum SSHRsync {
    static func preflightArgs(config: E2EConfig) -> [String] {
        ["ssh", target(config), "echo ok"]
    }

    static func rsyncHostToGuestArgs(config: E2EConfig) -> [String] {
        [
            "rsync",
            "-az",
            "--delete",
            "--mkpath",
            "-e",
            "ssh",
            withTrailingSlash(config.hostRoot),
            "\(target(config)):\(withTrailingSlash(config.guestRoot))"
        ]
    }

    static func clearGuestOutArgs(config: E2EConfig) -> [String] {
        [
            "ssh",
            target(config),
            "rm -rf \(shellQuote(config.guestOut)) && mkdir -p \(shellQuote(config.guestOut))"
        ]
    }

    static func guestExecArgs(config: E2EConfig, guestCommand: [String]) -> [String] {
        let renderedCommand = guestCommand.map(shellQuote).joined(separator: " ")
        let remote = renderedCommand.isEmpty
            ? "cd \(shellQuote(config.guestRoot))"
            : "cd \(shellQuote(config.guestRoot)) && \(renderedCommand)"
        return ["ssh", target(config), remote]
    }

    static func rsyncGuestToHostArgs(config: E2EConfig) -> [String] {
        [
            "rsync",
            "-az",
            "--delete",
            "--mkpath",
            "-e",
            "ssh",
            "\(target(config)):\(withTrailingSlash(config.guestOut))",
            withTrailingSlash(config.hostOut)
        ]
    }

    private static func target(_ config: E2EConfig) -> String {
        "\(config.sshUser)@\(config.sshHost)"
    }

    private static func withTrailingSlash(_ path: String) -> String {
        path.hasSuffix("/") ? path : "\(path)/"
    }

    private static func shellQuote(_ value: String) -> String {
        if value.isEmpty {
            return "''"
        }
        let escaped = value.replacingOccurrences(of: "'", with: "'\\\\''")
        return "'\(escaped)'"
    }
}
