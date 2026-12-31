import Foundation

enum SSHRsync {
    /// The exit code ssh keeps for its own failures, such as a host it cannot reach.
    static let connectionFailed: Int32 = 255

    static func preflightArgs(config: E2EConfig) -> [String] {
        sshPrefix(config) + [config.ssh.login, "echo ok"]
    }

    static func sshArgs(config: E2EConfig, remoteCommand: String) -> [String] {
        sshPrefix(config) + [config.ssh.login, remoteCommand]
    }

    static func syncArgs(config: RunConfig) -> [String] {
        // rsync applies the first pattern that matches, so no include in the options or the exclude file overrides these.
        // They are repeated because a '!' rule in the options clears every pattern before it.
        let fixedExcludes = fixedExcludeArgs(config)
        var args = ["rsync"] + fixedExcludes + config.rsyncOpts.words + fixedExcludes
        args.append(contentsOf: rsyncExcludeArgs(config.base))
        args.append(contentsOf: [
            "-e",
            rsyncRemoteShell(config.base),
            RsyncDirectory.host(config.hostRoot).argument,
            RsyncDirectory.worker(config.workerRoot, on: config.ssh).argument,
        ])
        return args
    }

    static func clearArgs(config: RunConfig) -> [String] {
        sshPrefix(config.base) + [
            config.ssh.login,
            "rm -rf \(shellQuote(config.workerOut.path)) && mkdir -p \(shellQuote(config.workerOut.path))"
        ]
    }

    /// The ssh command that runs `projectCommand` in the worker root with a scratch folder, recording its process group for `runID` first.
    static func executeArgs(config: RunConfig, projectCommand: [String], runID: String, keepTmp: Bool) -> [String] {
        // The shells survive the TERM that ends an interrupted project command, so the outer one can still delete the scratch folder.
        let renderedCommand = projectCommand.map(shellQuote).joined(separator: " ")
        let remote = renderedCommand.isEmpty
            ? "cd \(shellQuote(config.workerRoot.path))"
            : "cd \(shellQuote(config.workerRoot.path)) && \(ProjectCommandGroup.recording(config: config, runID: runID)) && "
                + "{ \(ScratchFolder.setUp(runID: runID)); trap ':' TERM; (trap ':' TERM; \(renderedCommand)) && e2e_status=0 || e2e_status=$?; "
                + "\(ScratchFolder.tearDown(keeping: keepTmp)); \(WorkerDisk.warning); exit $e2e_status; }"
        return sshPrefix(config.base) + [config.ssh.login, remote]
    }

    enum ConfirmedExecuteError: Error, Equatable, CustomStringConvertible {
        case transportLost
        case unconfirmed

        var exitCode: Int32? { self == .transportLost ? 255 : nil }

        var description: String {
            switch self {
            case .transportLost:
                "execute SSH connection was lost (exit 255). If the project status is unknown, verify the project command's state before repeating it."
            case .unconfirmed:
                "execute ended without a valid completion record. Verify the project command's state before repeating it."
            }
        }
    }

    /// Runs the worker wrapper without a PTY so stdout remains a separate control stream.
    static func confirmedExecute(
        config: RunConfig,
        projectCommand: [String],
        runID: String,
        keepTmp: Bool,
        runner: @escaping @Sendable ([String]) async throws -> ProcessRunner.ControlResult = ProcessRunner.runCapturingControl
    ) -> ExecCommand.ExecuteInvocation {
        let token = UUID().uuidString.lowercased()
        let command = projectCommand.map(shellQuote).joined(separator: " ")
        // Both supervising shells handle TERM while the project runs. A project ignoring TERM then
        // keeps SSH open until the host escalates to KILL, even if it has closed its own streams.
        // PIPE is ignored, not trapped, once the project has ended: with a trap, zsh retries a write to a lost connection forever.
        // The parent must report a failing child, which keeps the worker shell's errexit mode.
        let wrapper = """
            if cd \(shellQuote(config.workerRoot.path)) >&2; then
              \(ProjectCommandGroup.recording(config: config, runID: runID))
              \(ScratchFolder.setUp(runID: runID))
              trap ':' TERM
              e2e_exec_shell_flags=$-
              set +e
              (
                trap ':' TERM
                case $e2e_exec_shell_flags in *e*) set -e ;; esac
                \(command.isEmpty ? ":" : command)
              ) >&2
              e2e_status=$?
              trap '' PIPE
              printf '\(completionVersion) project %s %s\\n' '\(token)' "$e2e_status"
              \(ScratchFolder.tearDown(keeping: keepTmp))
              \(WorkerDisk.warning)
            else
              printf '\(completionVersion) setup %s %s\\n' '\(token)' "$?"
            fi
            exit 0
            """
        let argv = sshPrefix(config.base) + ["-T", config.ssh.login, wrapper]
        return ExecCommand.ExecuteInvocation(argv: argv) {
            let result = try await runner(argv)
            let completion = Completion(bytes: result.bytes, token: token)
            if case let .setup(status)? = completion {
                return .failed(ExecCommand.PhaseFailure(phase: .execute, exitCode: status))
            }
            let projectExitCode: Int32? = if case let .project(status)? = completion { status } else { nil }
            switch result.exitCode {
            case 255:
                return .failed(ConfirmedExecuteError.transportLost, projectExitCode: projectExitCode)
            case 0:
                if let projectExitCode { return .exited(projectExitCode) }
                return .failed(ConfirmedExecuteError.unconfirmed)
            default:
                return .failed(
                    ExecCommand.PhaseFailure(phase: .execute, exitCode: result.exitCode),
                    projectExitCode: projectExitCode
                )
            }
        }
    }

    private static let completionVersion = "e2e-exec-v1"

    private enum Completion {
        case project(Int32)
        case setup(Int32)

        init?(bytes: [UInt8]?, token: String) {
            guard let bytes, bytes.last == 0x0A,
                  let record = String(bytes: bytes.dropLast(), encoding: .utf8)
            else { return nil }

            let fields = record.split(separator: " ", omittingEmptySubsequences: false)
            guard fields.count == 4, fields[0] == completionVersion, fields[2] == token,
                  let status = UInt8(fields[3]), fields[3] == String(status)
            else { return nil }

            switch fields[1] {
            case "project": self = .project(Int32(status))
            case "setup" where status != 0: self = .setup(Int32(status))
            default: return nil
            }
        }
    }

    /// Exclude patterns apply to sync only: pull makes host out a copy of worker out.
    static func pullArgs(config: RunConfig) -> [String] {
        [
            "rsync",
        ] + config.rsyncOpts.words + [
            "-e",
            rsyncRemoteShell(config.base),
            RsyncDirectory.worker(config.workerOut, on: config.ssh).argument,
            RsyncDirectory.host(config.hostOut).argument,
        ]
    }

    private static func sshPrefix(_ config: E2EConfig) -> [String] {
        ["ssh"] + config.ssh.options + ["-o", "BatchMode=yes", "-o", "StrictHostKeyChecking=accept-new"]
    }

    /// rsync splits this at spaces, which none of the words has.
    private static func rsyncRemoteShell(_ config: E2EConfig) -> String {
        sshPrefix(config).joined(separator: " ")
    }

    private static func rsyncExcludeArgs(_ config: E2EConfig) -> [String] {
        let excludes = config.rsyncExcludes.flatMap { ["--exclude", $0] }

        guard let excludeFile = config.rsyncExcludeFile else {
            return excludes
        }
        return excludes + ["--exclude-from", excludeFile.path]
    }

    /// Anchored exclude patterns for what lies strictly inside the host root but belongs to the host alone, and for worker out,
    /// which the worker alone writes and `--delete` would remove.
    private static func fixedExcludeArgs(_ config: RunConfig) -> [String] {
        let localFile = HostPath(ProjectDirectory.localFile, relativeTo: config.project.path)
        var hostOnly = [localFile, config.historyDir, config.hostOut, HostPath(ProjectDirectory.history, relativeTo: config.project.path)]
        if config.project.hasProjectFile {
            hostOnly.append(HostPath(ProjectDirectory.oldHistory, relativeTo: config.hostRoot.path))
        }
        // A symlink is copied as a link, so where it leads is left out as well.
        hostOnly += [config.historyDir.resolved, config.hostOut.resolved]
        let relativePaths = hostOnly.map { $0.relativePath(in: config.hostRoot) } + [config.workerOut.relativePath(in: config.workerRoot)]
        // Without a trailing slash, since a pattern that ends in one does not match a symlink to a directory.
        let patterns = relativePaths.compactMap { $0 }.map { "/\(rsyncLiteral($0))" }
        var seen = Set<String>()
        return patterns.filter { seen.insert($0).inserted }.flatMap { ["--exclude", $0] }
    }

    /// `path` as an rsync pattern that matches only itself. rsync reads a backslash as an escape only in a pattern with a wildcard.
    private static func rsyncLiteral(_ path: String) -> String {
        guard path.contains(where: { "*?[".contains($0) }) else {
            return path
        }
        return path.replacing(/[*?\[\\]/) { "\\\($0.output)" }
    }

    static func shellQuote(_ value: String) -> String {
        if value.isEmpty {
            return "''"
        }
        let escaped = value.replacingOccurrences(of: "'", with: "'\\''")
        return "'\(escaped)'"
    }
}
