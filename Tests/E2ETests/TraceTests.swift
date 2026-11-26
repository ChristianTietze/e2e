import Foundation
import Testing
@testable import e2e

@Suite("Trace")
struct TraceSuite {
    @Test
    func `JSONL sink appends one object per line and omits absent values`() throws {
        let fileURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("e2e-trace-\(UUID().uuidString).jsonl")
        defer { try? FileManager.default.removeItem(at: fileURL) }
        let timestamp = Date(timeIntervalSince1970: 1_795_673_587.25)

        let sink = JSONLFileTraceSink(path: fileURL.path)
        sink.emit(event: TraceEvent(kind: .commandStart, phase: "preflight", argv: ["ssh", "echo ok"], timestamp: timestamp))
        sink.emit(event: TraceEvent(kind: .processExit, exitCode: 0, durationMs: 12, timestamp: timestamp))

        let lines = try String(contentsOf: fileURL, encoding: .utf8).split(separator: "\n", omittingEmptySubsequences: false)
        let objects = try lines.dropLast().map {
            try JSONSerialization.jsonObject(with: Data($0.utf8)) as? NSDictionary
        }
        #expect(lines.last == "")
        #expect(objects == [
            ["kind": "command_start", "phase": "preflight", "argv": ["ssh", "echo ok"], "timestamp": "2026-11-26T06:13:07.250Z"],
            ["kind": "process_exit", "exitCode": 0, "durationMs": 12, "timestamp": "2026-11-26T06:13:07.250Z"],
        ])
    }
}
