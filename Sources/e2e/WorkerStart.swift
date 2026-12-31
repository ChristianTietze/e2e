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
}
