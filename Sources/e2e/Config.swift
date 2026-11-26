struct E2EConfig {
    let ssh: SSHEndpoint
    let sshOpts: ShellWords
    let hostRoot: HostPath
    let guestRoot: GuestPath
    let guestOut: GuestPath
    let hostOut: HostPath
    let rsyncOpts: ShellWords
    let rsyncExcludes: [String]
    let rsyncExcludeFile: HostPath?
    let clearGuestOut: Bool
    let printCommand: Bool
    let traceFile: HostPath?
}
