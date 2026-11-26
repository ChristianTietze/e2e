struct E2EConfig {
    let sshHost: String
    let sshUser: String
    let sshPort: Int
    let sshOpts: ShellWords
    let hostRoot: HostPath
    let guestRoot: String
    let guestOut: String
    let hostOut: HostPath
    let rsyncOpts: ShellWords
    let rsyncExcludes: [String]
    let rsyncExcludeFile: String?
    let clearGuestOut: Bool
    let timeoutSSH: Int
    let printCommand: Bool
    let traceFile: String?
}
