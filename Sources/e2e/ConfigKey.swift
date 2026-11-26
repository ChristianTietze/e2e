/// A key a project sets in its dotenv file or environment, in the order `e2e config` lists them; the raw value is the key's name.
enum ConfigKey: String, CaseIterable {
    case sshHost = "E2E_SSH_HOST"
    case sshUser = "E2E_SSH_USER"
    case sshPort = "E2E_SSH_PORT"
    case sshOpts = "E2E_SSH_OPTS"
    case hostRoot = "E2E_HOST_ROOT"
    case guestRoot = "E2E_GUEST_ROOT"
    case guestOut = "E2E_GUEST_OUT"
    case hostOut = "E2E_HOST_OUT"
    case rsyncOpts = "E2E_RSYNC_OPTS"
    case rsyncExcludes = "E2E_RSYNC_EXCLUDES"
    case rsyncExcludeFile = "E2E_RSYNC_EXCLUDE_FILE"
    case clearGuestOut = "E2E_CLEAR_GUEST_OUT"
    case timeoutSSH = "E2E_TIMEOUT_SSH"
    case printCommand = "E2E_PRINT_COMMAND"
    case traceFile = "E2E_TRACE_FILE"

    enum ValueKind {
        case text
        case integer
        case boolean
    }

    var valueKind: ValueKind {
        switch self {
        case .sshPort, .timeoutSSH:
            .integer
        case .clearGuestOut, .printCommand:
            .boolean
        case .sshHost, .sshUser, .sshOpts, .hostRoot, .guestRoot, .guestOut, .hostOut,
             .rsyncOpts, .rsyncExcludes, .rsyncExcludeFile, .traceFile:
            .text
        }
    }
}
