import Foundation

struct E2EConfig {
    let sshHost: String
    let sshUser: String
    let sshPort: Int
    let sshOpts: String?
    let hostRoot: String
    let guestRoot: String
    let guestOut: String
    let hostOut: String
    let rsyncOpts: String?
    let rsyncExcludes: String?
    let clearGuestOut: Bool
    let timeoutSSH: Int
    let logDir: String?
    let saveLog: Bool
    let printCommand: Bool
}
