import Foundation
import Testing
@testable import e2e

@Suite("Trace")
struct TraceSuite {
    private let config = E2EConfig(
        sshHost: "vm.local",
        sshUser: "builder",
        hostRoot: "/host/project",
        guestRoot: "/guest/project",
        guestOut: "/guest/project/out",
        hostOut: "/host/out"
    )

    @Test
    func `JSONL sink writes valid line-delimited JSON`() throws {
        let fileURL = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString)
            .appendingPathExtension("jsonl")

        let sink = JSONLFileTraceSink(path: fileURL.path)
        sink.emit(event: TraceEvent(kind: .phaseStart, phase: "preflight", argv: ["ssh", "echo"], note: "start"))
        sink.emit(event: TraceEvent(kind: .processExit, exitCode: 0))

        let contents = try String(contentsOf: fileURL, encoding: .utf8)
        let lines = contents.split(whereSeparator: \.isNewline).map(String.init)
        #expect(lines.count == 2)

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = TraceEvent.dateDecodingStrategy
        let decoded = try lines.map { line in
            try decoder.decode(TraceEvent.self, from: Data(line.utf8))
        }

        #expect(decoded[0].kind == .phaseStart)
        #expect(decoded[0].phase == "preflight")
        #expect(decoded[1].kind == .processExit)
        #expect(decoded[1].exitCode == 0)
    }

    @Test
    func `JSONL sink writes timestamps as ISO-8601 UTC with milliseconds`() throws {
        let fileURL = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString)
            .appendingPathExtension("jsonl")

        let sink = JSONLFileTraceSink(path: fileURL.path)
        sink.emit(event: TraceEvent(
            kind: .processExit,
            exitCode: 0,
            timestamp: Date(timeIntervalSince1970: 1_795_673_587.25)
        ))

        let line = try String(contentsOf: fileURL, encoding: .utf8)
        let object = try JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any]
        #expect(object?["timestamp"] as? String == "2026-11-26T06:13:07.250Z")
    }

    @Test
    func `ExecCommand emits expected event sequence on happy path`() async throws {
        let sink = InMemoryTraceSink()
        let runner: ExecCommand.Runner = { _ in 0 }

        let exitCode = try await ExecCommand.run(
            ["echo", "ok"],
            config: config,
            clearGuestOut: true,
            runner: runner,
            traceSink: sink
        )

        #expect(exitCode == 0)
        #expect(sink.events.map(\.kind) == [
            .phaseStart, .commandStart, .commandExit, .phaseEnd,
            .phaseStart, .commandStart, .commandExit, .phaseEnd,
            .phaseStart, .commandStart, .commandExit, .phaseEnd,
            .phaseStart, .commandStart, .commandExit, .phaseEnd,
            .phaseStart, .commandStart, .commandExit, .phaseEnd,
            .processExit
        ])
        #expect(sink.events.filter { $0.kind == .phaseEnd }.allSatisfy { ($0.durationMs ?? -1) >= 0 })
        #expect((sink.events.last?.durationMs ?? -1) >= 0)
        #expect(sink.events.last?.kind == .processExit)
        #expect(sink.events.last?.exitCode == 0)
    }

    @Test
    func `ExecCommand emits expected event sequence on phase failure`() async {
        let sink = InMemoryTraceSink()
        var callCount = 0
        let runner: ExecCommand.Runner = { _ in
            defer { callCount += 1 }
            return callCount == 0 ? 7 : 0
        }

        await #expect(throws: ExecCommand.PhaseFailure.self) {
            _ = try await ExecCommand.run(
                ["echo", "ok"],
                config: config,
                clearGuestOut: true,
                runner: runner,
                traceSink: sink
            )
        }

        #expect(sink.events.map(\.kind) == [
            .phaseStart, .commandStart, .commandExit, .phaseEnd, .processExit
        ])
        #expect(sink.events.first?.phase == "preflight")
        #expect(sink.events.last?.kind == .processExit)
        #expect(sink.events.last?.exitCode == 7)
    }
}

private final class InMemoryTraceSink: TraceSink {
    private(set) var events: [TraceEvent] = []

    func emit(event: TraceEvent) {
        events.append(event)
    }
}
