/// The process group of a run's project command on the worker, which execute records so an interrupted run can end it.
///
/// Ending the local execute ssh does not end the project command: without a terminal, sshd sends it no SIGHUP.
/// So execute writes the run ID and its shell's process group in the lock directory, and a second ssh signals that group.
enum ProjectCommandGroup {
    /// The worker shell words that record the run ID and the process group; they never fail, so they cannot keep
    /// the project command from running.
    static func recording(config: RunConfig, runID: String) -> String {
        "{ echo \(SSHRsync.shellQuote(runID)) $$ > \(file(config)) || :; } 2>/dev/null"
    }

    /// The ssh command that sends `signal` (a name such as `TERM`) to the group the run with `runID` recorded.
    /// It does nothing when the record belongs to another run or is missing. `KILL` also ends the shell that would delete
    /// the run's scratch folder, so it is deleted here, or named when `keepTmp`.
    static func endArgs(config: RunConfig, runID: String, signal: String, keepTmp: Bool) -> [String] {
        let script = [
            "read r p < \(file(config))",
            "[ \"$r\" = \(SSHRsync.shellQuote(runID)) ]",
            "kill -s \(signal) -- -\"$p\"",
        ].joined(separator: " && ")
        let end = "{ \(script); } 2>/dev/null"
        return SSHRsync.sshArgs(
            config: config.base,
            remoteCommand: signal == "KILL" ? "\(end) && { \(ScratchFolder.tearDownKilled(runID: runID, keeping: keepTmp)); }" : end
        )
    }

    private static func file(_ config: RunConfig) -> String {
        "\"\(WorkerLock.directory)/\(WorkerLock.fileName(workerRoot: config.workerRoot)).execute\""
    }
}
