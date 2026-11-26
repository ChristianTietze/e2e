import Foundation
import Testing
@testable import e2e

@Suite("Command Rendering")
struct CommandRenderSuite {
    private let singleInlineExcludeConfig = E2EConfig(
        sshHost: "vm.local",
        sshUser: "builder",
        sshPort: 2202,
        sshOpts: "-o BatchMode=yes -o StrictHostKeyChecking=no",
        hostRoot: "/host/project",
        guestRoot: "/Users/builder/project's",
        guestOut: "/Users/builder/project's/out",
        hostOut: "/host/out",
        rsyncOpts: "-az --delete --mkpath --checksum",
        rsyncExcludes: ".git"
    )

    private let inlineExcludeConfig = E2EConfig(
        sshHost: "vm.local",
        sshUser: "builder",
        sshPort: 2202,
        sshOpts: "-o BatchMode=yes -o StrictHostKeyChecking=no",
        hostRoot: "/host/project",
        guestRoot: "/Users/builder/project's",
        guestOut: "/Users/builder/project's/out",
        hostOut: "/host/out",
        rsyncOpts: "-az --delete --mkpath --checksum",
        rsyncExcludes: ".git, .build, DerivedData"
    )

    private let excludeFileConfig = E2EConfig(
        sshHost: "vm.local",
        sshUser: "builder",
        sshPort: 2202,
        sshOpts: "-o BatchMode=yes -o StrictHostKeyChecking=no",
        hostRoot: "/host/project",
        guestRoot: "/Users/builder/project's",
        guestOut: "/Users/builder/project's/out",
        hostOut: "/host/out",
        rsyncOpts: "-az --delete --mkpath --checksum",
        rsyncExcludeFile: "e2e/excludes.rsync"
    )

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
    func `it renders rsync host to guest args with inline excludes`() {
        #expect(SSHRsync.rsyncHostToGuestArgs(config: singleInlineExcludeConfig) == [
            "rsync",
            "-az",
            "--delete",
            "--mkpath",
            "--checksum",
            "--exclude",
            ".git",
            "-e",
            "ssh -p 2202 -o ConnectTimeout=5 -o BatchMode=yes -o StrictHostKeyChecking=no",
            "/host/project/",
            "builder@vm.local:/Users/builder/project's/"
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
}
