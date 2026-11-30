/// A key a project sets in its env file or environment, in the order `e2e config` lists them; the raw value is the key's name.
enum ConfigKey: String, CaseIterable {
    case sshHost = "E2E_SSH_HOST"
    case sshUser = "E2E_SSH_USER"
    case sshPort = "E2E_SSH_PORT"
    case sshOpts = "E2E_SSH_OPTS"
    case hostRoot = "E2E_HOST_ROOT"
    case workerRoot = "E2E_WORKER_ROOT"
    case workerOut = "E2E_WORKER_OUT"
    case lockName = "E2E_LOCK_NAME"
    case lockWait = "E2E_LOCK_WAIT"
    case hostOut = "E2E_HOST_OUT"
    case historyDir = "E2E_HISTORY_DIR"
    case rsyncOpts = "E2E_RSYNC_OPTS"
    case rsyncExcludes = "E2E_RSYNC_EXCLUDES"
    case rsyncExcludeFile = "E2E_RSYNC_EXCLUDE_FILE"
    case clearWorkerOut = "E2E_CLEAR_WORKER_OUT"
    case connectTimeout = "E2E_CONNECT_TIMEOUT"
    case printCommand = "E2E_PRINT_COMMAND"
    case traceFile = "E2E_TRACE_FILE"

    enum ValueKind: Equatable {
        case text
        /// Option words split like a shell line; an empty value means no words, not the default.
        case words
        case integer(allowed: ClosedRange<Int>)
        case boolean
        case lockName
    }

    /// What loading takes for a key that is unset, or set to an empty value other than empty words.
    enum Default {
        /// Nothing: loading fails.
        case required
        /// This value, read as if configured.
        case value(String)
        /// The file at this path relative to the working directory if it exists, else no value.
        case fileIfExists(String)
        /// This path relative to the host root.
        case inHostRoot(String)
        case absent
    }

    var valueKind: ValueKind {
        switch self {
        case .sshOpts, .rsyncOpts:
            .words
        case .sshPort:
            .integer(allowed: WorkerConnection.Port.allowed)
        case .connectTimeout:
            .integer(allowed: WorkerConnection.ConnectTimeout.allowed)
        case .lockWait:
            .integer(allowed: LockWait.allowed)
        case .clearWorkerOut, .printCommand:
            .boolean
        case .lockName:
            .lockName
        case .sshHost, .sshUser, .hostRoot, .workerRoot, .workerOut, .hostOut, .historyDir, .rsyncExcludes, .rsyncExcludeFile, .traceFile:
            .text
        }
    }

    var defaultValue: Default {
        switch self {
        case .sshHost, .sshUser, .hostRoot, .workerRoot, .workerOut, .hostOut:
            .required
        case .sshPort:
            .value("22")
        case .sshOpts:
            .value("-o BatchMode=yes -o StrictHostKeyChecking=accept-new")
        case .rsyncOpts:
            .value("-az --delete --mkpath")
        case .rsyncExcludeFile:
            .fileIfExists("e2e/excludes.rsync")
        case .historyDir:
            .inHostRoot("e2e-history")
        case .clearWorkerOut:
            .value("1")
        case .connectTimeout:
            .value("5")
        case .lockWait:
            .value("0")
        case .printCommand:
            .value("0")
        case .rsyncExcludes, .traceFile, .lockName:
            .absent
        }
    }

    /// `raw` read as an integer, whatever this key's range.
    func integer(_ raw: String) throws(ConfigLoaderError) -> Int {
        guard let value = Int(raw) else {
            throw .invalidInteger(key: self, value: raw)
        }
        return value
    }

    /// `raw` read as this key's boolean: `1`, `0`, `true` or `false` in any case.
    func boolean(_ raw: String) throws(ConfigLoaderError) -> Bool {
        switch raw.lowercased() {
        case "1", "true":
            return true
        case "0", "false":
            return false
        default:
            throw .invalidBoolean(key: self, value: raw)
        }
    }

    /// The error loading `raw` as this key's value would raise, or nil when it loads.
    func validationError(for raw: String) -> ConfigLoaderError? {
        do throws(ConfigLoaderError) {
            switch valueKind {
            case .text, .words:
                break
            case let .integer(allowed):
                guard allowed.contains(try integer(raw)) else {
                    throw .outOfRange(key: self, value: raw, allowed: allowed)
                }
            case .boolean:
                _ = try boolean(raw)
            case .lockName:
                guard LockName(raw) != nil else {
                    throw .invalidLockName(value: raw)
                }
            }
            return nil
        } catch {
            return error
        }
    }
}

extension ClosedRange<Int> {
    /// The range in words, as in "an integer from 1 to 65535", or "an integer of at least 1" without an upper bound.
    var integerDescription: String {
        upperBound == .max ? "an integer of at least \(lowerBound)" : "an integer from \(lowerBound) to \(upperBound)"
    }
}
