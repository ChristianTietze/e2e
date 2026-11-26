import Testing
@testable import e2e

@Suite("Trace Golden")
struct TraceGoldenTests {
    private let e2e: EndToEndHarness

    init() throws {
        e2e = try EndToEndHarness()
    }

    @Test
    func `success flow trace sequence is stable`() async throws {
        let result = try await e2e.run(["exec", "--", "echo", "ok"])

        #expect(result.normalizedTrace == [
            .init(kind: "phase_start", phase: "preflight", exitCode: nil, note: nil),
            .init(kind: "command_start", phase: "preflight", exitCode: nil, note: nil),
            .init(kind: "command_exit", phase: "preflight", exitCode: 0, note: nil),
            .init(kind: "phase_end", phase: "preflight", exitCode: 0, note: nil),

            .init(kind: "phase_start", phase: "sync_host_to_guest", exitCode: nil, note: nil),
            .init(kind: "command_start", phase: "sync_host_to_guest", exitCode: nil, note: nil),
            .init(kind: "command_exit", phase: "sync_host_to_guest", exitCode: 0, note: nil),
            .init(kind: "phase_end", phase: "sync_host_to_guest", exitCode: 0, note: nil),

            .init(kind: "phase_start", phase: "clear_guest_out", exitCode: nil, note: nil),
            .init(kind: "command_start", phase: "clear_guest_out", exitCode: nil, note: nil),
            .init(kind: "command_exit", phase: "clear_guest_out", exitCode: 0, note: nil),
            .init(kind: "phase_end", phase: "clear_guest_out", exitCode: 0, note: nil),

            .init(kind: "phase_start", phase: "guest_exec", exitCode: nil, note: nil),
            .init(kind: "command_start", phase: "guest_exec", exitCode: nil, note: nil),
            .init(kind: "command_exit", phase: "guest_exec", exitCode: 0, note: nil),
            .init(kind: "phase_end", phase: "guest_exec", exitCode: 0, note: nil),

            .init(kind: "phase_start", phase: "pull_guest_to_host", exitCode: nil, note: nil),
            .init(kind: "command_start", phase: "pull_guest_to_host", exitCode: nil, note: nil),
            .init(kind: "command_exit", phase: "pull_guest_to_host", exitCode: 0, note: nil),
            .init(kind: "phase_end", phase: "pull_guest_to_host", exitCode: 0, note: nil),

            .init(kind: "process_exit", phase: nil, exitCode: 0, note: nil)
        ])
        #expect(result.traceEvents.allSatisfy {
            ($0.argv != nil) == [.commandStart, .commandExit].contains($0.kind)
        })
        #expect(result.traceEvents.allSatisfy {
            ($0.durationMs != nil) == [.phaseEnd, .processExit].contains($0.kind)
        })
    }

    @Test
    func `preflight failure trace ends the phase and the run with its exit code`() async throws {
        let result = try await e2e.run(
            ["exec", "--", "echo", "ok"],
            environment: ["FAKE_FAIL_PHASE": "preflight", "FAKE_FAIL_CODE": "255"]
        )

        #expect(result.normalizedTrace == [
            .init(kind: "phase_start", phase: "preflight", exitCode: nil, note: nil),
            .init(kind: "command_start", phase: "preflight", exitCode: nil, note: nil),
            .init(kind: "command_exit", phase: "preflight", exitCode: 255, note: nil),
            .init(kind: "phase_end", phase: "preflight", exitCode: 255, note: "failed"),
            .init(kind: "process_exit", phase: nil, exitCode: 255, note: nil)
        ])
    }

    @Test
    func `exec failure trace sequence is stable and still pulls`() async throws {
        let result = try await e2e.run(
            ["exec", "--", "echo", "ok"],
            environment: ["FAKE_FAIL_PHASE": "exec", "FAKE_FAIL_CODE": "23"]
        )

        #expect(result.normalizedTrace == [
            .init(kind: "phase_start", phase: "preflight", exitCode: nil, note: nil),
            .init(kind: "command_start", phase: "preflight", exitCode: nil, note: nil),
            .init(kind: "command_exit", phase: "preflight", exitCode: 0, note: nil),
            .init(kind: "phase_end", phase: "preflight", exitCode: 0, note: nil),

            .init(kind: "phase_start", phase: "sync_host_to_guest", exitCode: nil, note: nil),
            .init(kind: "command_start", phase: "sync_host_to_guest", exitCode: nil, note: nil),
            .init(kind: "command_exit", phase: "sync_host_to_guest", exitCode: 0, note: nil),
            .init(kind: "phase_end", phase: "sync_host_to_guest", exitCode: 0, note: nil),

            .init(kind: "phase_start", phase: "clear_guest_out", exitCode: nil, note: nil),
            .init(kind: "command_start", phase: "clear_guest_out", exitCode: nil, note: nil),
            .init(kind: "command_exit", phase: "clear_guest_out", exitCode: 0, note: nil),
            .init(kind: "phase_end", phase: "clear_guest_out", exitCode: 0, note: nil),

            .init(kind: "phase_start", phase: "guest_exec", exitCode: nil, note: nil),
            .init(kind: "command_start", phase: "guest_exec", exitCode: nil, note: nil),
            .init(kind: "command_exit", phase: "guest_exec", exitCode: 23, note: nil),
            .init(kind: "phase_end", phase: "guest_exec", exitCode: 23, note: "failed"),

            .init(kind: "phase_start", phase: "pull_guest_to_host", exitCode: nil, note: nil),
            .init(kind: "command_start", phase: "pull_guest_to_host", exitCode: nil, note: nil),
            .init(kind: "command_exit", phase: "pull_guest_to_host", exitCode: 0, note: nil),
            .init(kind: "phase_end", phase: "pull_guest_to_host", exitCode: 0, note: nil),

            .init(kind: "process_exit", phase: nil, exitCode: 23, note: nil)
        ])
    }
}
