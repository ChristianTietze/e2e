import Foundation

struct TraceEvent: Codable, Equatable {
    enum Kind: String, Codable {
        case phaseStart = "phase_start"
        case phaseEnd = "phase_end"
        case commandStart = "command_start"
        case commandExit = "command_exit"
        case commandError = "command_error"
        case processExit = "process_exit"
    }

    let kind: Kind
    let phase: ExecCommand.Phase?
    let argv: [String]?
    let exitCode: Int32?
    let durationMs: Int64?
    let timestamp: Date
    let note: String?

    init(
        kind: Kind,
        phase: ExecCommand.Phase? = nil,
        argv: [String]? = nil,
        exitCode: Int32? = nil,
        durationMs: Int64? = nil,
        timestamp: Date = Date(),
        note: String? = nil
    ) {
        self.kind = kind
        self.phase = phase
        self.argv = argv
        self.exitCode = exitCode
        self.durationMs = durationMs
        self.timestamp = timestamp
        self.note = note
    }
}

protocol TraceSink {
    func emit(event: TraceEvent)
}

struct NoopTraceSink: TraceSink {
    func emit(event _: TraceEvent) {}
}

extension TraceEvent {
    /// Wire format of `timestamp`: ISO-8601 in UTC with milliseconds, e.g. `2026-11-26T06:13:07.250Z`.
    static let timestampFormat = Date.ISO8601FormatStyle(includingFractionalSeconds: true)

    static let dateEncodingStrategy = JSONEncoder.DateEncodingStrategy.custom { date, encoder in
        var container = encoder.singleValueContainer()
        try container.encode(date.formatted(timestampFormat))
    }

    static let dateDecodingStrategy = JSONDecoder.DateDecodingStrategy.custom { decoder in
        try timestampFormat.parse(decoder.singleValueContainer().decode(String.self))
    }
}

final class JSONLFileTraceSink: TraceSink {
    private let fileURL: URL
    private let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = TraceEvent.dateEncodingStrategy
        return encoder
    }()
    private let lock = NSLock()

    init(path: String) {
        self.fileURL = URL(fileURLWithPath: path)
    }

    func emit(event: TraceEvent) {
        lock.lock()
        defer { lock.unlock() }

        do {
            try ensureParentDirectoryExists()
            if !FileManager.default.fileExists(atPath: fileURL.path) {
                FileManager.default.createFile(atPath: fileURL.path, contents: nil)
            }

            let encoded = try encoder.encode(event)
            guard let handle = try? FileHandle(forWritingTo: fileURL) else {
                return
            }
            defer { handle.closeFile() }
            handle.seekToEndOfFile()
            handle.write(encoded)
            handle.write(Data([0x0A]))
        } catch {
            // Tracing should not affect command behavior.
        }
    }

    private func ensureParentDirectoryExists() throws {
        let parentDirectory = fileURL.deletingLastPathComponent()
        guard !parentDirectory.path.isEmpty, parentDirectory.path != "." else {
            return
        }
        try FileManager.default.createDirectory(at: parentDirectory, withIntermediateDirectories: true)
    }
}
