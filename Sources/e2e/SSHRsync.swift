import Foundation

enum SSHRsync {
    static func preflightArgs(config: E2EConfig) -> [String] {
        sshPrefix(config) + [config.ssh.login, "echo ok"]
    }

    static func sshArgs(config: E2EConfig, remoteCommand: String) -> [String] {
        sshPrefix(config) + [config.ssh.login, remoteCommand]
    }

    static func syncArgs(config: E2EConfig) -> [String] {
        var args: [String] = [
            "rsync",
        ]
        args.append(contentsOf: config.rsyncOpts.words)
        args.append(contentsOf: rsyncExcludeArgs(config))
        args.append(contentsOf: historyExcludeArgs(config))
        args.append(contentsOf: [
            "-e",
            rsyncRemoteShell(config),
            RsyncDirectory.host(config.hostRoot).argument,
            RsyncDirectory.worker(config.workerRoot, on: config.ssh).argument,
        ])
        return args
    }

    static func clearArgs(config: E2EConfig) -> [String] {
        sshPrefix(config) + [
            config.ssh.login,
            "rm -rf \(shellQuote(config.workerOut.path)) && mkdir -p \(shellQuote(config.workerOut.path))"
        ]
    }

    static func executeArgs(config: E2EConfig, projectCommand: [String]) -> [String] {
        let renderedCommand = projectCommand.map(shellQuote).joined(separator: " ")
        let remote = renderedCommand.isEmpty
            ? "cd \(shellQuote(config.workerRoot.path))"
            : "cd \(shellQuote(config.workerRoot.path)) && \(renderedCommand)"
        return sshPrefix(config) + [config.ssh.login, remote]
    }

    /// Exclude patterns apply to sync only: pull makes host out a copy of worker out.
    static func pullArgs(config: E2EConfig) -> [String] {
        [
            "rsync",
        ] + config.rsyncOpts.words + [
            "-e",
            rsyncRemoteShell(config),
            RsyncDirectory.worker(config.workerOut, on: config.ssh).argument,
            RsyncDirectory.host(config.hostOut).argument,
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

    static func shellQuote(_ value: String) -> String {
        if value.isEmpty {
            return "''"
        }
        let escaped = value.replacingOccurrences(of: "'", with: "'\\''")
        return "'\(escaped)'"
    }
}
