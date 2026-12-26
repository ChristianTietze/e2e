struct E2EConfig {
    let ssh: WorkerConnection
    let sshOpts: ShellWords
    let hostRoot: HostPath
    let workerRoot: WorkerPath?
    let workerOut: WorkerPath?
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

/// A config whose worker root is set, as a run needs; reads every other value from `base`.
@dynamicMemberLookup
struct RunConfig {
    let base: E2EConfig
    let workerRoot: WorkerPath
    let workerOut: WorkerPath

    init(_ base: E2EConfig) throws(ConfigLoaderError) {
        guard let workerRoot = base.workerRoot, let workerOut = base.workerOut else {
            throw .missingRequiredKey(.workerRoot)
        }
        self.base = base
        self.workerRoot = workerRoot
        self.workerOut = workerOut
    }

    subscript<Value>(dynamicMember member: KeyPath<E2EConfig, Value>) -> Value {
        base[keyPath: member]
    }
}
