import Foundation

/// The command on the host that starts the worker and exits 0 once the worker is ready.
struct WorkerStart {
    /// The first word is an absolute path.
    let command: ShellWords
    /// The worker that the command starts, as the worker file names it; the hostname is nil when that file has none.
    let hostname: String?
    let port: String

    /// What came of connecting to the worker.
    struct Connection {
        /// Of the last attempt to connect.
        let result: Result<Int32, any Error>
        /// Why the start command did not bring the worker up, when it ran and failed.
        var startFailure: String?
    }

    func starts(_ worker: WorkerConnection) -> Bool {
        hostname?.lowercased() == worker.hostname.lowercased() && port == String(worker.port.number)
    }

    /// Connects to the worker with `connect`. When ssh cannot, runs the config's start command once with `start` and connects once more.
    static func reachWorker(
        _ config: E2EConfig,
        interruption: Interruption,
        statusWriter: ExecCommand.StatusWriter,
        connect: () async -> Result<Int32, any Error>,
        start: ([String]) async -> Result<Int32, any Error>
    ) async -> Connection {
        let first = await connect()
        guard case .success(SSHRsync.connectionFailed) = first, interruption.signal == nil, let workerStart = config.workerStart else {
            return Connection(result: first)
        }
        let key = ConfigKey.workerStart.rawValue
        guard workerStart.starts(config.ssh) else {
            statusWriter("[e2e] ssh failed; \(key) was not run, since it starts \(workerStart.hostname ?? "no named worker") port \(workerStart.port), "
                + "not \(config.ssh.hostname) port \(config.ssh.port.number)")
            return Connection(result: first)
        }
        statusWriter("[e2e] ssh failed, running \(key) to start the worker")
        let failure: String
        switch await start(workerStart.command.words) {
        case .success(0):
            return Connection(result: interruption.signal == nil ? await connect() : first)
        case let .success(exitCode):
            failure = "\(key) failed (exit \(exitCode))"
        case let .failure(error):
            failure = "\(key) could not run: \(error.localizedDescription)"
        }
        return Connection(result: first, startFailure: interruption.signal == nil ? failure : nil)
    }
}
