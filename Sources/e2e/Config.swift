import Foundation

struct E2EConfig {
    let sshHost: String
    let sshUser: String
    let sshPort: Int
    let sshOpts: String
    let hostRoot: String
    let guestRoot: String
    let guestOut: String
    let hostOut: String
    let rsyncOpts: String
    let rsyncExcludes: String
    let rsyncExcludeFile: String
    let clearGuestOut: Bool
    let timeoutSSH: Int
    let logDir: String
    let saveLog: Bool
    let printCommand: Bool
    let traceFile: String

    init(
        sshHost: String,
        sshUser: String,
        sshPort: Int = 22,
        sshOpts: String = "-o BatchMode=yes -o StrictHostKeyChecking=accept-new",
        hostRoot: String,
        guestRoot: String,
        guestOut: String,
        hostOut: String,
        rsyncOpts: String = "-az --delete --mkpath",
        rsyncExcludes: String = "",
        rsyncExcludeFile: String = "",
        clearGuestOut: Bool = true,
        timeoutSSH: Int = 5,
        logDir: String = "./.e2e-logs",
        saveLog: Bool = false,
        printCommand: Bool = false,
        traceFile: String = ""
    ) {
        self.sshHost = sshHost
        self.sshUser = sshUser
        self.sshPort = sshPort
        self.sshOpts = sshOpts
        self.hostRoot = hostRoot
        self.guestRoot = guestRoot
        self.guestOut = guestOut
        self.hostOut = hostOut
        self.rsyncOpts = rsyncOpts
        self.rsyncExcludes = rsyncExcludes
        self.rsyncExcludeFile = rsyncExcludeFile
        self.clearGuestOut = clearGuestOut
        self.timeoutSSH = timeoutSSH
        self.logDir = logDir
        self.saveLog = saveLog
        self.printCommand = printCommand
        self.traceFile = traceFile
    }
}
