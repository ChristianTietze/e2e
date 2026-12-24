import Foundation

/// `e2e lock`: hold the worker's screen outside a run, or show who holds it.
enum LockCommand {
    enum Action: Equatable {
        case status
        /// Holds the screen until `command` exits, or until SIGINT or SIGTERM when it is empty.
        case hold(reason: String?, command: [String])
    }

    /// The ssh command that prints `free`, or `held` and then the holder's line, for the worker's screen.
    static func statusArgs(config: E2EConfig) -> [String] {
        let file = "\(WorkerLock.directory)/\(WorkerLock.screenFileName)"
        let script = "f=\"\(file)\"; if [ -e \"$f.lock\" ] && ! /usr/bin/lockf -k -s -t 0 \"$f.lock\" true 2>/dev/null; then echo held; cat \"$f.holder\" 2>/dev/null; else echo free; fi"
        return SSHRsync.sshArgs(config: config, remoteCommand: script)
    }

    /// The status line for what `statusArgs` printed, for example "screen: held by run on /Users/runner/work/app since …".
    static func statusLine(_ output: String) -> String? {
        let lines = output.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        switch lines.first {
        case "free":
            return "screen: free"
        case "held":
            let holder = lines.dropFirst().joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            return holder.isEmpty ? "screen: held" : "screen: held by \(holder)"
        default:
            return nil
        }
    }

    static func status(config: E2EConfig) async throws -> Int32 {
        let result = try await ProcessRunner.runCapturingOutput(statusArgs(config: config))
        guard result.exitCode == 0, let line = statusLine(result.stdout) else {
            fputs(result.stderr, stderr)
            fputs("error: could not read the screen lock (exit \(result.exitCode))\n", stderr)
            return result.exitCode == 0 ? 1 : result.exitCode
        }
        print(line)
        return 0
    }

    /// Holds the screen for `command`, or until a signal when it is empty, and exits with `command`'s status.
    /// Exits 1 when the worker dropped the lock while it was held, because the hold no longer kept others off the screen.
    static func hold(config: E2EConfig, reason: String?, command: [String]) throws -> Int32 {
        let interruption = Interruption.install()
        let liveness = WorkerLock.Liveness.current
        let lockArgs = WorkerLock.args(
            config: config, claim: .hold(reason: reason), holder: WorkerLock.holderLine(startedAt: Date()), liveness: liveness
        )
        var waitStartedAt: Date?
        let holder = try WorkerLock.acquire(lockArgs, liveness: liveness, interruption: interruption) { busy in
            waitStartedAt = Date()
            fputs("[e2e] \(busy.waiting(seconds: config.lockWait.seconds))\n", stderr)
        }
        if let waitStartedAt {
            fputs("[e2e] lock taken after waiting \(Int(Date().timeIntervalSince(waitStartedAt).rounded()))s\n", stderr)
        }
        let worker = config.ssh.login
        let ended = DispatchSemaphore(value: 0)
        var process: Process?
        if command.isEmpty {
            fputs("[e2e] holding the screen of \(worker); Ctrl-C releases it\n", stderr)
            interruption.whenReceived { ended.signal() }
        } else {
            fputs("[e2e] holding the screen of \(worker) while \(ShellWords(command).line) runs\n", stderr)
            let child = Process()
            child.executableURL = URL(fileURLWithPath: "/usr/bin/env")
            child.arguments = command
            child.terminationHandler = { _ in ended.signal() }
            do {
                try child.run()
            } catch {
                holder.release(onForcedEnd: ExecCommand.defaultStatusWriter)
                throw error
            }
            let pid = child.processIdentifier
            interruption.whenReceived { kill(pid, interruption.signal ?? SIGTERM) }
            process = child
        }
        var lost = false
        while ended.wait(timeout: .now() + 1) == .timedOut {
            if !lost && !holder.isHeld {
                lost = true
                fputs("error: lost the screen lock; others may use the screen now\n", stderr)
                if process == nil { break }
            }
        }
        lost = lost || !holder.isHeld
        holder.release(onForcedEnd: ExecCommand.defaultStatusWriter)
        var exitCode: Int32 = 0
        if let process {
            process.waitUntilExit()
            exitCode = process.terminationReason == .uncaughtSignal ? 128 + process.terminationStatus : process.terminationStatus
        }
        if lost {
            return exitCode == 0 ? 1 : exitCode
        }
        fputs("[e2e] released the screen\n", stderr)
        return exitCode
    }
}
