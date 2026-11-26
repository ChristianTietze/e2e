import Foundation
import Testing
@testable import e2e

@Suite("Command Rendering")
struct CommandRenderSuite {
    private let inlineExcludeConfig = config(rsyncExcludes: ".git, .build, DerivedData")
    private let excludeFileConfig = config(rsyncExcludeFile: "e2e/excludes.rsync")

    private static func config(
        sshOpts: ShellWords = ["-o", "BatchMode=yes", "-o", "StrictHostKeyChecking=no"],
        rsyncExcludes: String = "",
        rsyncExcludeFile: String = ""
    ) -> E2EConfig {
        E2EConfig(
            sshHost: "vm.local",
            sshUser: "builder",
            sshPort: 2202,
            sshOpts: sshOpts,
            hostRoot: "/host/project",
            guestRoot: "/Users/builder/project's",
            guestOut: "/Users/builder/project's/out",
            hostOut: "/host/out",
            rsyncOpts: ["-az", "--delete", "--mkpath", "--checksum"],
            rsyncExcludes: rsyncExcludes,
            rsyncExcludeFile: rsyncExcludeFile
        )
    }

    @Test
    func `it renders ssh preflight args`() {
        #expect(SSHRsync.preflightArgs(config: inlineExcludeConfig) == [
            "ssh",
            "-p",
            "2202",
            "-o",
            "ConnectTimeout=5",
            "-o",
            "BatchMode=yes",
            "-o",
            "StrictHostKeyChecking=no",
            "builder@vm.local",
            "echo ok"
        ])
    }

    @Test
    func `it renders rsync host to guest args with comma inline excludes`() {
        #expect(SSHRsync.rsyncHostToGuestArgs(config: inlineExcludeConfig) == [
            "rsync",
            "-az",
            "--delete",
            "--mkpath",
            "--checksum",
            "--exclude",
            ".git",
            "--exclude",
            ".build",
            "--exclude",
            "DerivedData",
            "-e",
            "ssh -p 2202 -o ConnectTimeout=5 -o BatchMode=yes -o StrictHostKeyChecking=no",
            "/host/project/",
            "builder@vm.local:/Users/builder/project's/"
        ])
    }

    @Test
    func `it renders rsync host to guest args with exclude file`() {
        #expect(SSHRsync.rsyncHostToGuestArgs(config: excludeFileConfig) == [
            "rsync",
            "-az",
            "--delete",
            "--mkpath",
            "--checksum",
            "--exclude-from",
            "e2e/excludes.rsync",
            "-e",
            "ssh -p 2202 -o ConnectTimeout=5 -o BatchMode=yes -o StrictHostKeyChecking=no",
            "/host/project/",
            "builder@vm.local:/Users/builder/project's/"
        ])
    }

    @Test
    func `it renders guest clear out ssh command with single quote escaping`() {
        #expect(SSHRsync.clearGuestOutArgs(config: inlineExcludeConfig) == [
            "ssh",
            "-p",
            "2202",
            "-o",
            "ConnectTimeout=5",
            "-o",
            "BatchMode=yes",
            "-o",
            "StrictHostKeyChecking=no",
            "builder@vm.local",
            "rm -rf '/Users/builder/project'\\''s/out' && mkdir -p '/Users/builder/project'\\''s/out'"
        ])
    }

    @Test
    func `it renders guest exec ssh command with single quote escaping`() {
        #expect(SSHRsync.guestExecArgs(config: inlineExcludeConfig, guestCommand: ["echo", "it's", "done"]) == [
            "ssh",
            "-p",
            "2202",
            "-o",
            "ConnectTimeout=5",
            "-o",
            "BatchMode=yes",
            "-o",
            "StrictHostKeyChecking=no",
            "builder@vm.local",
            "cd '/Users/builder/project'\\''s' && 'echo' 'it'\\''s' 'done'"
        ])
    }

    @Test
    func `it renders rsync guest to host args with inline excludes`() {
        #expect(SSHRsync.rsyncGuestToHostArgs(config: inlineExcludeConfig) == [
            "rsync",
            "-az",
            "--delete",
            "--mkpath",
            "--checksum",
            "--exclude",
            ".git",
            "--exclude",
            ".build",
            "--exclude",
            "DerivedData",
            "-e",
            "ssh -p 2202 -o ConnectTimeout=5 -o BatchMode=yes -o StrictHostKeyChecking=no",
            "builder@vm.local:/Users/builder/project's/out/",
            "/host/out/"
        ])
    }

    @Test
    func `it renders rsync guest to host args with exclude file`() {
        #expect(SSHRsync.rsyncGuestToHostArgs(config: excludeFileConfig) == [
            "rsync",
            "-az",
            "--delete",
            "--mkpath",
            "--checksum",
            "--exclude-from",
            "e2e/excludes.rsync",
            "-e",
            "ssh -p 2202 -o ConnectTimeout=5 -o BatchMode=yes -o StrictHostKeyChecking=no",
            "builder@vm.local:/Users/builder/project's/out/",
            "/host/out/"
        ])
    }

    @Test
    func `a quoted ssh option value stays one ssh argument`() {
        let config = Self.config(sshOpts: ["-o", "ProxyCommand=ssh -W %h:%p jump"])

        #expect(SSHRsync.preflightArgs(config: config) == [
            "ssh", "-p", "2202", "-o", "ConnectTimeout=5", "-o", "ProxyCommand=ssh -W %h:%p jump", "builder@vm.local", "echo ok"
        ])
    }

    @Test
    func `a quoted ssh option value stays one argument in the rsync remote shell`() throws {
        let config = Self.config(sshOpts: ["-o", "ProxyCommand=ssh -W %h:%p jump"])
        let args = SSHRsync.rsyncHostToGuestArgs(config: config)
        let remoteShell = try #require(args.firstIndex(of: "-e").map { args[$0 + 1] })
        let words = try shellWords(remoteShell)

        withKnownIssue("the -e string joins option tokens with spaces, so rsync splits the quoted value apart") {
            #expect(words == [
                "ssh", "-p", "2202", "-o", "ConnectTimeout=5", "-o", "ProxyCommand=ssh -W %h:%p jump"
            ])
        }
    }

    @Test(arguments: [
        ["rsync", "-e", "ssh -p 22", "/a b/", "u@h:/c/"],
        ["ssh", "u@h", "cd '/Users/builder/project'\''s' && 'echo' 'ok'"],
        ["echo", "it's \"$HOME\" `x` !"],
        ["echo", ""],
    ])
    func `rendered command reads back as the same argv in sh`(argv: [String]) throws {
        #expect(try shellWords(ShellWords(argv).line) == argv)
    }

    /// The words `/bin/sh` splits `line` into, quotes and escapes resolved.
    private func shellWords(_ line: String) throws -> [String] {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.currentDirectoryURL = URL(fileURLWithPath: "/")
        process.arguments = ["-c", "printf '%s\\n' " + line]
        let pipe = Pipe()
        process.standardOutput = pipe
        try process.run()
        process.waitUntilExit()
        let output = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        return Array(output.components(separatedBy: "\n").dropLast())
    }
}
