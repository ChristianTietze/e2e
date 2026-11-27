import Foundation
import Testing
@testable import e2e

@Suite("Trace")
struct TraceSuite {
    @Test
    func `JSONL sink appends one object per line, versions phase_start and omits absent values`() throws {
        let fileURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("e2e-trace-\(UUID().uuidString).jsonl")
        defer { try? FileManager.default.removeItem(at: fileURL) }
        let timestamp = Date(timeIntervalSince1970: 1_795_673_587.25)

        let sink = JSONLFileTraceSink(path: fileURL.path)
        sink.emit(event: TraceEvent(kind: .phaseStart, phase: .sync, timestamp: timestamp))
        sink.emit(event: TraceEvent(kind: .commandStart, phase: .preflight, argv: ["ssh", "echo ok"], timestamp: timestamp))
        sink.emit(event: TraceEvent(kind: .processExit, exitCode: 0, durationMs: 12, timestamp: timestamp))

        let lines = try String(contentsOf: fileURL, encoding: .utf8).split(separator: "\n", omittingEmptySubsequences: false)
        let objects = try lines.dropLast().map {
            try JSONSerialization.jsonObject(with: Data($0.utf8)) as? NSDictionary
        }
        #expect(lines.last == "")
        #expect(objects == [
            ["kind": "phase_start", "traceVersion": 2, "phase": "sync", "timestamp": "2026-11-26T06:13:07.250Z"],
            ["kind": "command_start", "phase": "preflight", "argv": ["ssh", "echo ok"], "timestamp": "2026-11-26T06:13:07.250Z"],
            ["kind": "process_exit", "exitCode": 0, "durationMs": 12, "timestamp": "2026-11-26T06:13:07.250Z"],
        ])
    }

    @Test
    func `notes are written as fixed words or as the error text, and read back`() throws {
        let fileURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("e2e-trace-\(UUID().uuidString).jsonl")
        defer { try? FileManager.default.removeItem(at: fileURL) }
        let timestamp = Date(timeIntervalSince1970: 1_795_673_587.25)
        let events = [
            TraceEvent(kind: .phaseEnd, phase: .preflight, exitCode: 255, durationMs: 3, timestamp: timestamp, note: .failed),
            TraceEvent(kind: .commandError, phase: .execute, argv: ["ssh"], timestamp: timestamp, note: .errorText("spawn failed")),
            TraceEvent(kind: .phaseEnd, phase: .execute, durationMs: 4, timestamp: timestamp, note: .error),
            TraceEvent(kind: .phaseEnd, phase: .pull, exitCode: 31, durationMs: 5, timestamp: timestamp, note: .ignoredDueToProjectCommandFailure),
        ]

        let sink = JSONLFileTraceSink(path: fileURL.path)
        events.forEach(sink.emit(event:))

        let lines = try String(contentsOf: fileURL, encoding: .utf8).split(separator: "\n")
        let objects = try lines.map { try JSONSerialization.jsonObject(with: Data($0.utf8)) as? NSDictionary }
        #expect(objects.map { $0?["note"] as? String } == ["failed", "spawn failed", "error", "ignored_due_to_project_command_failure"])
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = TraceEvent.dateDecodingStrategy
        #expect(try lines.map { try decoder.decode(TraceEvent.self, from: Data($0.utf8)) } == events)
    }
}
