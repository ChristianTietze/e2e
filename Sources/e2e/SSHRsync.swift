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
        args.append(contentsOf: config.rsyncOpts.words)
        args.append(contentsOf: rsyncExcludeArgs(config))
        args.append(contentsOf: [
            "-e",
            rsyncRemoteShell(config),
            RsyncEndpoint.host(config.hostRoot).argument,
            RsyncEndpoint.guest(config.guestRoot, destination: target(config)).argument,
        ])
        return args
    }

    static func clearGuestOutArgs(config: E2EConfig) -> [String] {
        sshPrefix(config) + [
            target(config),
            "rm -rf \(shellQuote(config.guestOut.path)) && mkdir -p \(shellQuote(config.guestOut.path))"
        ]
    }

    static func guestExecArgs(config: E2EConfig, guestCommand: [String]) -> [String] {
        let renderedCommand = guestCommand.map(shellQuote).joined(separator: " ")
        let remote = renderedCommand.isEmpty
            ? "cd \(shellQuote(config.guestRoot.path))"
            : "cd \(shellQuote(config.guestRoot.path)) && \(renderedCommand)"
        return sshPrefix(config) + [target(config), remote]
    }

    static func rsyncGuestToHostArgs(config: E2EConfig) -> [String] {
        [
            "rsync",
        ] + config.rsyncOpts.words + rsyncExcludeArgs(config) + [
            "-e",
            rsyncRemoteShell(config),
            RsyncEndpoint.guest(config.guestOut, destination: target(config)).argument,
            RsyncEndpoint.host(config.hostOut).argument,
        ]
    }

    private static func target(_ config: E2EConfig) -> String {
        "\(config.sshUser)@\(config.sshHost)"
    }

    private static func sshPrefix(_ config: E2EConfig) -> [String] {
        ["ssh", "-p", String(config.sshPort), "-o", "ConnectTimeout=\(config.timeoutSSH)"] + config.sshOpts.words
    }

    private static func rsyncRemoteShell(_ config: E2EConfig) -> String {
        RsyncWords(sshPrefix(config)).line
    }

    private static func rsyncExcludeArgs(_ config: E2EConfig) -> [String] {
        let excludes = config.rsyncExcludes.flatMap { ["--exclude", $0] }

        guard let excludeFile = config.rsyncExcludeFile else {
            return excludes
        }
        return excludes + ["--exclude-from", excludeFile.path]
    }

    private static func shellQuote(_ value: String) -> String {
        if value.isEmpty {
            return "''"
        }
        let escaped = value.replacingOccurrences(of: "'", with: "'\\''")
        return "'\(escaped)'"
    }
}
