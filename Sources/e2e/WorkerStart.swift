/// The command on the host that starts the worker and exits 0 once the worker is ready.
struct WorkerStart {
    let command: ShellWords
    /// The worker the command starts, as the worker file names it.
    let hostname: String?

    /// Nil for an empty command, which turns the start off.
    init?(command: ShellWords, hostname: String?) {
        guard !command.words.isEmpty else { return nil }
        self.command = command
        self.hostname = hostname
    }

    func starts(_ worker: WorkerConnection) -> Bool {
        hostname == worker.hostname
    }

    /// Runs the command for `worker`, which ssh could not reach, and returns whether it says that the worker is ready.
    /// Reports a start that failed, or that is another worker's, through `statusWriter`.
    func run(
        for worker: WorkerConnection,
        interruption: Interruption,
        statusWriter: ExecCommand.StatusWriter,
        runner: ([String]) async throws -> Int32
    ) async -> Bool {
        let key = ConfigKey.workerStart.rawValue
        guard starts(worker) else {
            statusWriter("[e2e] worker unreachable; \(key) starts \(hostname ?? "no named worker"), not \(worker.hostname), so it was not run")
            return false
        }
        statusWriter("[e2e] worker unreachable, running \(key)")
        do {
            let exitCode = try await runner(command.words)
            guard interruption.signal == nil else { return false }
            if exitCode != 0 { statusWriter("[e2e] \(key) failed (exit \(exitCode))") }
            return exitCode == 0
        } catch {
            if interruption.signal == nil { statusWriter("[e2e] \(key) could not run: \(error)") }
            return false
        }
    }
}
