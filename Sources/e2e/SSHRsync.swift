import Foundation

enum SSHRsync {
    static func preflightArgs(config: E2EConfig) -> [String] {
        sshPrefix(config) + [config.ssh.destination, "echo ok"]
    }

    static func sshArgs(config: E2EConfig, remoteCommand: String) -> [String] {
        sshPrefix(config) + [config.ssh.destination, remoteCommand]
    }

    static func rsyncHostToGuestArgs(config: E2EConfig) -> [String] {
        var args: [String] = [
            "rsync",
        ]
        args.append(contentsOf: config.rsyncOpts.words)
        args.append(contentsOf: rsyncExcludeArgs(config))
        args.append(contentsOf: historyExcludeArgs(config))
        args.append(contentsOf: [
            "-e",
            rsyncRemoteShell(config),
            RsyncEndpoint.host(config.hostRoot).argument,
            RsyncEndpoint.guest(config.guestRoot, on: config.ssh).argument,
        ])
        return args
    }

    static func clearGuestOutArgs(config: E2EConfig) -> [String] {
        sshPrefix(config) + [
            config.ssh.destination,
            "rm -rf \(shellQuote(config.guestOut.path)) && mkdir -p \(shellQuote(config.guestOut.path))"
        ]
    }

    static func guestExecArgs(config: E2EConfig, guestCommand: [String]) -> [String] {
        let renderedCommand = guestCommand.map(shellQuote).joined(separator: " ")
        let remote = renderedCommand.isEmpty
            ? "cd \(shellQuote(config.guestRoot.path))"
            : "cd \(shellQuote(config.guestRoot.path)) && \(renderedCommand)"
        return sshPrefix(config) + [config.ssh.destination, remote]
    }

    /// Exclude patterns apply to sync only: pull makes host out a copy of worker out.
    static func rsyncGuestToHostArgs(config: E2EConfig) -> [String] {
        [
            "rsync",
        ] + config.rsyncOpts.words + [
            "-e",
            rsyncRemoteShell(config),
            RsyncEndpoint.guest(config.guestOut, on: config.ssh).argument,
            RsyncEndpoint.host(config.hostOut).argument,
        ]
    }

    private static func sshPrefix(_ config: E2EConfig) -> [String] {
        ["ssh"] + config.ssh.options + config.sshOpts.words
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

    /// Keeps the history, which belongs to the host, from reaching the worker when it lies inside the host root.
    private static func historyExcludeArgs(_ config: E2EConfig) -> [String] {
        let root = config.hostRoot.path.hasSuffix("/") ? config.hostRoot.path : config.hostRoot.path + "/"
        guard config.historyDir.path.hasPrefix(root), config.historyDir.path.count > root.count else {
            return []
        }
        return ["--exclude", "/" + config.historyDir.path.dropFirst(root.count) + "/"]
    }

    private static func shellQuote(_ value: String) -> String {
        if value.isEmpty {
            return "''"
        }
        let escaped = value.replacingOccurrences(of: "'", with: "'\\''")
        return "'\(escaped)'"
    }
}
