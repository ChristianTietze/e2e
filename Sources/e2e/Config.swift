struct E2EConfig {
    let ssh: SSHEndpoint
    let sshOpts: ShellWords
    let hostRoot: HostPath
    let guestRoot: GuestPath
    let guestOut: GuestPath
    let hostOut: HostPath
    /// Where run folders and session folders are kept; never written by a pull.
    let historyDir: HostPath
    let rsyncOpts: ShellWords
    let rsyncExcludes: [String]
    let rsyncExcludeFile: HostPath?
    let clearGuestOut: Bool
    let printCommand: Bool
    let traceFile: HostPath?
}
