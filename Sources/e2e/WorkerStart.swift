import Foundation

/// The command on the host that starts the worker and exits 0 once the worker is ready.
struct WorkerStart {
    /// The first word is an absolute path.
    let command: ShellWords
    /// The worker file's worker, which the command starts, when it is not the one this config connects to.
    let otherWorker: String?

    /// Whether the command starts the worker this config connects to.
    var applies: Bool { otherWorker == nil }

    /// What came of connecting to the worker.
    struct Connection {
        /// Of the last attempt to connect.
        let result: Result<Int32, any Error>
        /// Why the worker is still unreachable, when the start command ran.
        var startFailure: String?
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
        if let otherWorker = workerStart.otherWorker {
            statusWriter("[e2e] ssh failed; \(key) was not run, since it starts \(otherWorker), "
                + "not \(config.ssh.hostname) port \(config.ssh.port.number)")
            return Connection(result: first)
        }
        statusWriter("[e2e] ssh failed, running \(key) to start the worker")
        let failure: String
        switch await start(workerStart.command.words) {
        case .success(0):
            guard interruption.signal == nil else { return Connection(result: first) }
            let second = await connect()
            guard case .success(SSHRsync.connectionFailed) = second else { return Connection(result: second) }
            return Connection(result: second, startFailure: "\(key) exited 0, but ssh still cannot connect")
        case let .success(exitCode):
            failure = "\(key) failed (exit \(exitCode))"
        case let .failure(error):
            failure = "\(key) could not run: \(error.localizedDescription)"
        }
        return Connection(result: first, startFailure: interruption.signal == nil ? failure : nil)
    }
}
