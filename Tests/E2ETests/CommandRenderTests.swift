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

@Suite("Exec Orchestration")
struct ExecOrchestrationSuite {
    private let config = E2EConfig(
        sshHost: "vm.local",
        sshUser: "builder",
        hostRoot: "/host/project",
        guestRoot: "/guest/project",
        guestOut: "/guest/project/out",
        hostOut: "/host/out"
    )

    @Test
    func `it runs preflight then sync then clear then exec then pull`() async throws {
        var seen: [[String]] = []
        let runner: ExecCommand.Runner = { command in
            seen.append(command)
            return 0
        }

        let exitCode = try await ExecCommand.run(["echo", "ok"], config: config, clearGuestOut: true, runner: runner)

        #expect(exitCode == 0)
        #expect(seen == [
            SSHRsync.preflightArgs(config: config),
            SSHRsync.rsyncHostToGuestArgs(config: config),
            SSHRsync.clearGuestOutArgs(config: config),
            SSHRsync.guestExecArgs(config: config, guestCommand: ["echo", "ok"]),
            SSHRsync.rsyncGuestToHostArgs(config: config)
        ])
    }

    @Test
    func `it skips clear when disabled`() async throws {
        var seen: [[String]] = []
        let runner: ExecCommand.Runner = { command in
            seen.append(command)
            return 0
        }

        _ = try await ExecCommand.run(["echo", "ok"], config: config, clearGuestOut: false, runner: runner)

        #expect(seen == [
            SSHRsync.preflightArgs(config: config),
            SSHRsync.rsyncHostToGuestArgs(config: config),
            SSHRsync.guestExecArgs(config: config, guestCommand: ["echo", "ok"]),
            SSHRsync.rsyncGuestToHostArgs(config: config)
        ])
    }

    @Test
    func `it always pulls after guest exec attempt`() async throws {
        var seen: [[String]] = []
        var callIndex = 0
        let runner: ExecCommand.Runner = { command in
            defer { callIndex += 1 }
            seen.append(command)
            if callIndex == 3 { return 23 }
            return 0
        }

        let exitCode = try await ExecCommand.run(["run-tests"], config: config, clearGuestOut: true, runner: runner)

        #expect(exitCode == 23)
        #expect(seen.count == 5)
        #expect(seen[3] == SSHRsync.guestExecArgs(config: config, guestCommand: ["run-tests"]))
        #expect(seen[4] == SSHRsync.rsyncGuestToHostArgs(config: config))
    }

    @Test
    func `it returns guest exit code when guest fails even if pull fails`() async throws {
        var callIndex = 0
        let runner: ExecCommand.Runner = { _ in
            defer { callIndex += 1 }
            switch callIndex {
            case 3: return 11
            case 4: return 31
            default: return 0
            }
        }

        let exitCode = try await ExecCommand.run(["run-tests"], config: config, clearGuestOut: true, runner: runner)

        #expect(exitCode == 11)
    }

    @Test
    func `it throws pull failure when guest succeeds and pull fails`() async {
        var callIndex = 0
        let runner: ExecCommand.Runner = { _ in
            defer { callIndex += 1 }
            if callIndex == 4 { return 9 }
            return 0
        }

        await #expect(throws: ExecCommand.PhaseFailure.self) {
            _ = try await ExecCommand.run(["run-tests"], config: config, clearGuestOut: true, runner: runner)
        }
    }

    @Test
    func `it still pulls when guest exec throws`() async {
        struct FakeError: Error {}

        var seen: [[String]] = []
        var callIndex = 0
        let runner: ExecCommand.Runner = { command in
            defer { callIndex += 1 }
            seen.append(command)
            if callIndex == 3 { throw FakeError() }
            return 0
        }

        await #expect(throws: FakeError.self) {
            _ = try await ExecCommand.run(["run-tests"], config: config, clearGuestOut: true, runner: runner)
        }

        #expect(seen.count == 5)
        #expect(seen[3] == SSHRsync.guestExecArgs(config: config, guestCommand: ["run-tests"]))
        #expect(seen[4] == SSHRsync.rsyncGuestToHostArgs(config: config))
    }

    @Test
    func `phase-start messages appear for all five phases`() async throws {
        var statusLines: [String] = []
        let runner: ExecCommand.Runner = { _ in 0 }
        let writer: ExecCommand.StatusWriter = { statusLines.append($0) }

        _ = try await ExecCommand.run(
            ["echo", "ok"],
            config: config,
            clearGuestOut: true,
            runner: runner,
            statusWriter: writer
        )

        let phaseStarts = statusLines.filter { $0.hasSuffix("...") }
        #expect(phaseStarts == [
            "[e2e] preflight...",
            "[e2e] sync host->guest...",
            "[e2e] clear guest out...",
            "[e2e] guest exec...",
            "[e2e] pull artifacts...",
        ])
    }

    @Test
    func `printCommand true prints dollar-prefixed commands for all phases`() async throws {
        let verboseConfig = E2EConfig(
            sshHost: "vm.local",
            sshUser: "builder",
            hostRoot: "/host/project",
            guestRoot: "/guest/project",
            guestOut: "/guest/project/out",
            hostOut: "/host/out",
            printCommand: true
        )

        var statusLines: [String] = []
        let runner: ExecCommand.Runner = { _ in 0 }
        let writer: ExecCommand.StatusWriter = { statusLines.append($0) }

        _ = try await ExecCommand.run(
            ["echo", "ok"],
            config: verboseConfig,
            clearGuestOut: true,
            runner: runner,
            statusWriter: writer
        )

        let dollarLines = statusLines.filter { $0.hasPrefix("[e2e] $ ") }
        #expect(dollarLines.count == 5)
    }

    @Test
    func `printCommand false produces no dollar-prefixed lines`() async throws {
        var statusLines: [String] = []
        let runner: ExecCommand.Runner = { _ in 0 }
        let writer: ExecCommand.StatusWriter = { statusLines.append($0) }

        _ = try await ExecCommand.run(
            ["echo", "ok"],
            config: config,
            clearGuestOut: true,
            runner: runner,
            statusWriter: writer
        )

        let dollarLines = statusLines.filter { $0.hasPrefix("[e2e] $ ") }
        #expect(dollarLines.isEmpty)
    }

    @Test(arguments: [
        ["rsync", "-e", "ssh -p 22", "/a b/", "u@h:/c/"],
        ["ssh", "u@h", "cd '/Users/builder/project'\''s' && 'echo' 'ok'"],
        ["echo", "it's \"$HOME\" `x` !"],
        ["echo", ""],
    ])
    func `rendered command reads back as the same argv in sh`(argv: [String]) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.currentDirectoryURL = URL(fileURLWithPath: "/")
        process.arguments = ["-c", "printf '%s\\n' " + SSHRsync.render(argv)]
        let pipe = Pipe()
        process.standardOutput = pipe
        try process.run()
        process.waitUntilExit()
        let output = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)

        #expect(output == argv.map { $0 + "\n" }.joined())
    }
}
