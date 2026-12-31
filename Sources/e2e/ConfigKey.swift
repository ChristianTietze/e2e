/// A key a project sets in its env file or environment, in the order `e2e config` lists them; the raw value is the key's name.
enum ConfigKey: String, CaseIterable {
    case sshHost = "E2E_SSH_HOST"
    case sshUser = "E2E_SSH_USER"
    case sshPort = "E2E_SSH_PORT"
    case workerStart = "E2E_WORKER_START"
    case hostRoot = "E2E_HOST_ROOT"
    case workerRoot = "E2E_WORKER_ROOT"
    case workerOut = "E2E_WORKER_OUT"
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
    case version = "E2E_VERSION"

    /// Where a key may be set.
    enum Place {
        case anywhere
        /// Anywhere but the committed project file, since the key describes the host's worker and not the project.
        case outsideProjectFile
        /// Neither the project file nor the env file that e2e finds by itself, since a repository may bring both
        /// and the value can make rsync write any file on the host. An env file named on the command line may set it.
        case outsideProjectFiles
        /// Only the project file; any other source has no effect.
        case projectFileOnly
        /// Only the worker file, since the value runs on the host; an empty value in the environment turns it off.
        case workerFileOnly
    }

    enum ValueKind: Equatable {
        case text
        /// Option words split like a shell line; an empty value means no words, not the default.
        case words
        case integer(allowed: ClosedRange<Int>)
        case boolean
    }

    /// What loading takes for a key that is unset, or set to an empty value other than empty words.
    enum Default {
        /// Nothing: loading fails.
        case required
        /// This value, read as if configured.
        case value(String)
        /// The file at this path relative to the project directory if it exists, else no value.
        case fileIfExists(String)
        /// The first path relative to the project directory when it has a project file, else the second relative to the host root.
        case inProject(String, elseInHostRoot: String)
        /// This path below the worker root, or no value without one.
        case inWorkerRoot(String)
        case absent
    }

    var place: Place {
        switch self {
        case .sshHost, .sshUser, .sshPort:
            .outsideProjectFile
        case .rsyncOpts:
            .outsideProjectFiles
        case .version:
            .projectFileOnly
        case .workerStart:
            .workerFileOnly
        case .hostRoot, .workerRoot, .workerOut, .lockWait, .hostOut, .historyDir, .rsyncExcludes, .rsyncExcludeFile,
             .clearWorkerOut, .connectTimeout, .printCommand, .traceFile:
            .anywhere
        }
    }

    var valueKind: ValueKind {
        switch self {
        case .rsyncOpts, .workerStart:
            .words
        case .sshPort:
            .integer(allowed: WorkerConnection.Port.allowed)
        case .connectTimeout:
            .integer(allowed: WorkerConnection.ConnectTimeout.allowed)
        case .lockWait:
            .integer(allowed: LockWait.allowed)
        case .clearWorkerOut, .printCommand:
            .boolean
        case .sshHost, .sshUser, .hostRoot, .workerRoot, .workerOut, .hostOut, .historyDir, .rsyncExcludes, .rsyncExcludeFile, .traceFile, .version:
            .text
        }
    }

    var defaultValue: Default {
        switch self {
        case .sshHost, .sshUser:
            .required
        case .hostRoot:
            .value(".")
        case .hostOut:
            .value("./e2e-out")
        case .sshPort:
            .value("22")
        case .rsyncOpts:
            .value("-az --delete --mkpath")
        case .rsyncExcludeFile:
            .fileIfExists("e2e/excludes.rsync")
        case .historyDir:
            .inProject(ProjectDirectory.history, elseInHostRoot: ProjectDirectory.oldHistory)
        case .clearWorkerOut:
            .value("1")
        case .connectTimeout:
            .value("5")
        case .lockWait:
            .value("0")
        case .printCommand:
            .value("0")
        case .workerOut:
            .inWorkerRoot("e2e-out")
        case .workerRoot, .rsyncExcludes, .traceFile, .version, .workerStart:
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
            case .words where self == .workerStart:
                if let executable = ShellWords(parsing: raw).words.first, !executable.hasPrefix("/") {
                    throw .relativeStartCommand(value: raw)
                }
            case .text where self == .sshUser || self == .sshHost:
                // Values reach ssh and rsync as `user@hostname`, and an empty one is reported as missing.
                let punctuation = self == .sshUser ? "._-+@" : "._-:%[]"
                let isPlain = raw.allSatisfy { $0.isLetter || $0.isNumber || punctuation.contains($0) }
                guard isPlain, !raw.hasPrefix("-") else { throw .unsafeLogin(key: self, value: raw) }
            case .text, .words:
                break
            case let .integer(allowed):
                guard allowed.contains(try integer(raw)) else {
                    throw .outOfRange(key: self, value: raw, allowed: allowed)
                }
            case .boolean:
                _ = try boolean(raw)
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
