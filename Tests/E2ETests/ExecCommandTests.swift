import Foundation
import Testing
@testable import e2e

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
