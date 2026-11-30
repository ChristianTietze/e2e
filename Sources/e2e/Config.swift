struct E2EConfig {
    let ssh: WorkerConnection
    let sshOpts: ShellWords
    let hostRoot: HostPath
    let workerRoot: WorkerPath
    let workerOut: WorkerPath
    /// The lock that runs take besides their worker root's, so runs from different worker roots take turns too.
    let lockName: LockName?
    let lockWait: LockWait
    let hostOut: HostPath
    /// Where run folders and session folders are kept; never written by a pull.
    let historyDir: HostPath
    let rsyncOpts: ShellWords
    let rsyncExcludes: [String]
    let rsyncExcludeFile: HostPath?
    let clearWorkerOut: Bool
    let printCommand: Bool
    let traceFile: HostPath?
}
