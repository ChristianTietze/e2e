struct E2EConfig {
    let ssh: WorkerConnection
    let sshOpts: ShellWords
    let hostRoot: HostPath
    let workerRoot: WorkerPath
    let workerOut: WorkerPath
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
