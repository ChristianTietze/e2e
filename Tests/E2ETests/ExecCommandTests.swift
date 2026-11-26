import Foundation
import Testing
@testable import e2e

/// Runner outcomes the compiled-binary tests cannot produce: a runner that throws, and two failing phases in one run.
/// Phase order and single-phase exit codes are covered end to end in `EndToEndTests`.
@Suite("Exec Command")
struct ExecCommandSuite {
    private struct SpawnError: Error, CustomStringConvertible {
        var description: String { "spawn failed" }
    }

    private final class Recorder: TraceSink {
        var events: [TraceEvent] = []
        var status: [String] = []
        var lastArguments: [String] = []

        func emit(event: TraceEvent) {
            events.append(event)
        }

        /// Trace events as `kind phase exitCode note`, with `-` for absent values.
        var trace: [String] {
            events.map { event in
                [event.kind.rawValue, event.phase ?? "-", event.exitCode.map(String.init) ?? "-", event.note ?? "-"]
                    .joined(separator: " ")
            }
        }

        /// Status lines with durations replaced by `N`.
        var statusShape: [String] {
            status.map { $0.replacingOccurrences(of: #"\d+\.\d\ds"#, with: "Ns", options: .regularExpression) }
        }
    }

    private let ssh = "ssh -p 22 -o ConnectTimeout=5 -o BatchMode=yes -o StrictHostKeyChecking=accept-new"

    /// Runs `run-tests` where every command exits 0 except guest exec and pull, which answer `guest` and `pull`.
    /// A nil outcome makes the runner throw `SpawnError`.
    private func runExec(
        guest: Int32?,
        pull: Int32?,
        printCommand: Bool = false
    ) async -> (exitCode: Result<Int32, any Error>, recorder: Recorder) {
        let config = E2EConfig(
            sshHost: "vm.local",
            sshUser: "builder",
            hostRoot: "/host/project",
            guestRoot: "/guest/project",
            guestOut: "/guest/project/out",
            hostOut: "/host/out",
            printCommand: printCommand
        )
        let recorder = Recorder()
        let runner: ExecCommand.Runner = { argv in
            recorder.lastArguments.append(argv.last ?? "")
            let outcome: Int32?
            switch argv.last {
            case "cd '/guest/project' && 'run-tests'": outcome = guest
            case "/host/out/": outcome = pull
            default: outcome = 0
            }
            guard let outcome else { throw SpawnError() }
            return outcome
        }
        do {
            let exitCode = try await ExecCommand.run(
                ["run-tests"],
                config: config,
                runner: runner,
                traceSink: recorder,
                statusWriter: { recorder.status.append($0) }
            )
            return (.success(exitCode), recorder)
        } catch {
            return (.failure(error), recorder)
        }
    }

    @Test(arguments: [Int32(31), nil])
    func `a failed pull is ignored when the guest command failed`(pull: Int32?) async throws {
        let (exitCode, recorder) = await runExec(guest: 11, pull: pull)

        #expect(try exitCode.get() == 11)
        #expect(recorder.trace.last == "process_exit - 11 -")
        #expect(recorder.trace.dropLast().last == "phase_end pull_guest_to_host \(pull.map(String.init) ?? "-") ignored_due_to_guest_failure")
    }

    @Test
    func `a guest exec that throws still pulls, then exits one`() async {
        let (exitCode, recorder) = await runExec(guest: nil, pull: 0)

        #expect(throws: SpawnError.self) { try exitCode.get() }
        #expect(recorder.lastArguments.suffix(2) == ["cd '/guest/project' && 'run-tests'", "/host/out/"])
        #expect(recorder.trace.suffix(9) == [
            "phase_start guest_exec - -",
            "command_start guest_exec - -",
            "command_error guest_exec - spawn failed",
            "phase_end guest_exec - error",
            "phase_start pull_guest_to_host - -",
            "command_start pull_guest_to_host - -",
            "command_exit pull_guest_to_host 0 -",
            "phase_end pull_guest_to_host 0 -",
            "process_exit - 1 -",
        ])
    }

    @Test
    func `a pull that throws after guest success fails the run`() async {
        let (exitCode, recorder) = await runExec(guest: 0, pull: nil)

        #expect(throws: SpawnError.self) { try exitCode.get() }
        #expect(recorder.trace.suffix(3) == [
            "command_error pull_guest_to_host - spawn failed",
            "phase_end pull_guest_to_host - error",
            "process_exit - 1 -",
        ])
    }

    @Test
    func `status lines name each phase and report guest exec as completed whatever its exit code`() async throws {
        let (exitCode, recorder) = await runExec(guest: 23, pull: 0)

        #expect(try exitCode.get() == 23)
        #expect(recorder.statusShape == [
            "[e2e] preflight...",
            "[e2e] preflight completed in Ns",
            "[e2e] sync host->guest...",
            "[e2e] sync host->guest completed in Ns",
            "[e2e] clear guest out...",
            "[e2e] clear guest out completed in Ns",
            "[e2e] guest exec...",
            "[e2e] guest exec completed in Ns",
            "[e2e] pull artifacts...",
            "[e2e] pull artifacts completed in Ns",
            "[e2e] total runtime Ns",
        ])
    }

    @Test
    func `print command shows each command after its phase starts`() async throws {
        let (_, recorder) = await runExec(guest: 0, pull: 0, printCommand: true)

        #expect(recorder.statusShape.filter { !$0.contains(" in Ns") && !$0.contains("runtime") } == [
            "[e2e] preflight...",
            "[e2e] $ \(ssh) builder@vm.local 'echo ok'",
            "[e2e] sync host->guest...",
            "[e2e] $ rsync -az --delete --mkpath -e '\(ssh)' /host/project/ builder@vm.local:/guest/project/",
            "[e2e] clear guest out...",
            "[e2e] $ \(ssh) builder@vm.local \"rm -rf '/guest/project/out' && mkdir -p '/guest/project/out'\"",
            "[e2e] guest exec...",
            "[e2e] $ \(ssh) builder@vm.local \"cd '/guest/project' && 'run-tests'\"",
            "[e2e] pull artifacts...",
            "[e2e] $ rsync -az --delete --mkpath -e '\(ssh)' builder@vm.local:/guest/project/out/ /host/out/",
        ])
    }
}
