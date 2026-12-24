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

    /// How a phase or run ended other than cleanly, or why a command errored.
    enum Note: Equatable, Encodable {
        /// The command exited non-zero.
        case failed
        /// The command could not be started, or `exec --json` could not confirm the project command's exit code.
        case error
        /// The pull failed after the project command had, so the project command's exit code stands.
        case ignoredDueToProjectCommandFailure
        /// The run ended because another holder has the screen.
        case workerBusy
        /// The run ended because taking the screen lock failed.
        case lockFailed
        /// The error behind `error`, on `command_error`.
        case errorText(String)

        var wireValue: String {
            switch self {
            case .failed: "failed"
            case .error: "error"
            case .ignoredDueToProjectCommandFailure: "ignored_due_to_project_command_failure"
            case .workerBusy: "worker_busy"
            case .lockFailed: "lock_failed"
            case let .errorText(text): text
            }
        }

        func encode(to encoder: any Encoder) throws {
            var container = encoder.singleValueContainer()
            try container.encode(wireValue)
        }
    }

    /// The trace format version, written on `phase_start` only.
    static let formatVersion = 2

    let kind: Kind
    /// `formatVersion` on `phase_start`, nil on every other kind.
    let traceVersion: Int?
    let phase: ExecCommand.Phase?
    let argv: [String]?
    let exitCode: Int32?
    let durationMs: Int64?
    let timestamp: Date
    let note: Note?

    init(
        kind: Kind,
        phase: ExecCommand.Phase? = nil,
        argv: [String]? = nil,
        exitCode: Int32? = nil,
        durationMs: Int64? = nil,
        timestamp: Date = Date(),
        note: Note? = nil
    ) {
        self.kind = kind
        self.traceVersion = kind == .phaseStart ? Self.formatVersion : nil
        self.phase = phase
        self.argv = argv
        self.exitCode = exitCode
        self.durationMs = durationMs
        self.timestamp = timestamp
        self.note = note
    }
}

extension TraceEvent {
    /// Reads `note` as error text on `command_error` and as one of the fixed notes on every other kind.
    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let kind = try container.decode(Kind.self, forKey: .kind)
        let note: Note? = try container.decodeIfPresent(String.self, forKey: .note).map { text in
            if kind == .commandError {
                return .errorText(text)
            }
            guard let note = [Note.failed, .error, .ignoredDueToProjectCommandFailure, .workerBusy, .lockFailed].first(where: { $0.wireValue == text }) else {
                throw DecodingError.dataCorruptedError(forKey: .note, in: container, debugDescription: "unknown note '\(text)'")
            }
            return note
        }
        self.init(
            kind: kind,
            phase: try container.decodeIfPresent(ExecCommand.Phase.self, forKey: .phase),
            argv: try container.decodeIfPresent([String].self, forKey: .argv),
            exitCode: try container.decodeIfPresent(Int32.self, forKey: .exitCode),
            durationMs: try container.decodeIfPresent(Int64.self, forKey: .durationMs),
            timestamp: try container.decode(Date.self, forKey: .timestamp),
            note: note
        )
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
