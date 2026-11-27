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
                [event.kind.rawValue, event.phase?.rawValue ?? "-", event.exitCode.map(String.init) ?? "-", event.note?.wireValue ?? "-"]
                    .joined(separator: " ")
            }
        }

        /// Status lines with durations replaced by `N`.
        var statusShape: [String] {
            status.map { $0.replacingOccurrences(of: #"\d+\.\d\ds"#, with: "Ns", options: .regularExpression) }
        }
    }

    private let ssh = "ssh -p 22 -o ConnectTimeout=5 -o BatchMode=yes -o StrictHostKeyChecking=accept-new"

    /// Runs `run-tests` where every command exits 0 except execute and pull, which answer `project` and `pull`.
    /// A nil outcome makes the runner throw `SpawnError`.
    private func runExec(
        project: Int32?,
        pull: Int32?,
        printCommand: Bool = false
    ) async throws -> (exitCode: Result<Int32, any Error>, recorder: Recorder) {
        let config = try loadedConfig(["E2E_PRINT_COMMAND": printCommand ? "1" : "0"])
        let recorder = Recorder()
        let runner: ExecCommand.Runner = { argv in
            recorder.lastArguments.append(argv.last ?? "")
            let outcome: Int32?
            switch argv.last {
            case "cd '/worker/project' && 'run-tests'": outcome = project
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
    func `a failed pull is ignored when the project command failed`(pull: Int32?) async throws {
        let (exitCode, recorder) = try await runExec(project: 11, pull: pull)

        #expect(try exitCode.get() == 11)
        #expect(recorder.trace.last == "process_exit - 11 -")
        #expect(recorder.trace.dropLast().last == "phase_end pull \(pull.map(String.init) ?? "-") ignored_due_to_project_command_failure")
    }

    @Test
    func `a execute that throws still pulls, then exits one`() async throws {
        let (exitCode, recorder) = try await runExec(project: nil, pull: 0)

        #expect(throws: SpawnError.self) { try exitCode.get() }
        #expect(recorder.lastArguments.suffix(2) == ["cd '/worker/project' && 'run-tests'", "/host/out/"])
        #expect(recorder.trace.suffix(9) == [
            "phase_start execute - -",
            "command_start execute - -",
            "command_error execute - spawn failed",
            "phase_end execute - error",
            "phase_start pull - -",
            "command_start pull - -",
            "command_exit pull 0 -",
            "phase_end pull 0 -",
            "process_exit - 1 -",
        ])
    }

    @Test
    func `a pull that throws after project command success fails the run`() async throws {
        let (exitCode, recorder) = try await runExec(project: 0, pull: nil)

        #expect(throws: SpawnError.self) { try exitCode.get() }
        #expect(recorder.trace.suffix(3) == [
            "command_error pull - spawn failed",
            "phase_end pull - error",
            "process_exit - 1 -",
        ])
    }

    @Test
    func `status lines name each phase and report execute as completed whatever its exit code`() async throws {
        let (exitCode, recorder) = try await runExec(project: 23, pull: 0)

        #expect(try exitCode.get() == 23)
        #expect(recorder.statusShape == [
            "[e2e] preflight...",
            "[e2e] preflight completed in Ns",
            "[e2e] sync...",
            "[e2e] sync completed in Ns",
            "[e2e] clear...",
            "[e2e] clear completed in Ns",
            "[e2e] execute...",
            "[e2e] execute completed in Ns",
            "[e2e] pull...",
            "[e2e] pull completed in Ns",
            "[e2e] total runtime Ns",
        ])
    }

    @Test
    func `print command shows each command after its phase starts`() async throws {
        let (_, recorder) = try await runExec(project: 0, pull: 0, printCommand: true)

        #expect(recorder.statusShape.filter { !$0.contains(" in Ns") && !$0.contains("runtime") } == [
            "[e2e] preflight...",
            "[e2e] $ \(ssh) builder@vm.local 'echo ok'",
            "[e2e] sync...",
            "[e2e] $ rsync -az --delete --mkpath --exclude /e2e-history/ -e '\(ssh)' /host/project/ builder@vm.local:/worker/project/",
            "[e2e] clear...",
            "[e2e] $ \(ssh) builder@vm.local \"rm -rf '/worker/project/out' && mkdir -p '/worker/project/out'\"",
            "[e2e] execute...",
            "[e2e] $ \(ssh) builder@vm.local \"cd '/worker/project' && 'run-tests'\"",
            "[e2e] pull...",
            "[e2e] $ rsync -az --delete --mkpath -e '\(ssh)' builder@vm.local:/worker/project/out/ /host/out/",
        ])
    }
}
