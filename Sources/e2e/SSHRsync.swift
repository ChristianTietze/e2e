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
        args.append(contentsOf: hostRootExcludeArgs(config.historyDir, config))
        args.append(contentsOf: hostRootExcludeArgs(config.hostOut, config))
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

    /// The ssh command that runs `projectCommand` in the worker root, recording its process group for `runID` first.
    static func executeArgs(config: E2EConfig, projectCommand: [String], runID: String) -> [String] {
        let renderedCommand = projectCommand.map(shellQuote).joined(separator: " ")
        let remote = renderedCommand.isEmpty
            ? "cd \(shellQuote(config.workerRoot.path))"
            : "cd \(shellQuote(config.workerRoot.path)) && \(ProjectCommandGroup.recording(config: config, runID: runID)) && \(renderedCommand)"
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

    /// The anchored exclude pattern for `path` when it lies strictly inside the host root, none otherwise.
    private static func hostRootExcludeArgs(_ path: HostPath, _ config: E2EConfig) -> [String] {
        guard config.hostRoot.contains(path), path != config.hostRoot else {
            return []
        }
        let relative = path.path.split(separator: "/").dropFirst(config.hostRoot.path.split(separator: "/").count)
        return ["--exclude", "/" + relative.joined(separator: "/") + "/"]
    }

    static func shellQuote(_ value: String) -> String {
        if value.isEmpty {
            return "''"
        }
        let escaped = value.replacingOccurrences(of: "'", with: "'\\''")
        return "'\(escaped)'"
    }
}
