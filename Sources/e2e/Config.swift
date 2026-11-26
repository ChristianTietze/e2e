struct E2EConfig {
    let sshHost: String
    let sshUser: String
    let sshPort: Int
    let sshOpts: ShellWords
    let hostRoot: HostPath
    let guestRoot: GuestPath
    let guestOut: GuestPath
    let hostOut: HostPath
    let rsyncOpts: ShellWords
    let rsyncExcludes: [String]
    let rsyncExcludeFile: HostPath?
    let clearGuestOut: Bool
    let timeoutSSH: Int
    let printCommand: Bool
    let traceFile: HostPath?
}
