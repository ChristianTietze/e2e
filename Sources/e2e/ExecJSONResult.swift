import Foundation

/// The public result of a parsed `exec --json` invocation.
struct ExecJSONResult: Encodable {
    struct Failure: Encodable {
        enum Code: String, Encodable {
            case configFailed, workerBusy, lockFailed, phaseFailed, transportLost, executeUnconfirmed, interrupted, historyFailed
        }

        enum Kind: String, Encodable {
            case temporary
        }

        let code: Code
        let message: String
        private let kind: Kind?
        private let held: String?
        private let holder: String?
        private let phase: ExecCommand.Phase?
        fileprivate let exitCode: Int32?
        private let signal: Int32?
        fileprivate let processExitCode: Int32

        private enum CodingKeys: String, CodingKey {
            case code, message, kind, held, holder, phase, exitCode, signal
        }

        fileprivate init(
            _ code: Code, message: String, kind: Kind? = nil, held: String? = nil, holder: String? = nil,
            phase: ExecCommand.Phase? = nil, exitCode: Int32? = nil, signal: Int32? = nil, processExitCode: Int32 = 1
        ) {
            self.code = code
            self.message = message
            self.kind = kind
            self.held = held
            self.holder = holder
            self.phase = phase
            self.exitCode = exitCode
            self.signal = signal
            self.processExitCode = processExitCode
        }

        fileprivate static func interrupted(_ interruption: Interrupted) -> Self {
            Self(.interrupted, message: interruption.description, signal: interruption.signal, processExitCode: interruption.exitCode)
        }

        fileprivate static func lock(_ error: any Error) -> Self {
            if let busy = error as? WorkerLock.Busy {
                return Self(
                    .workerBusy, message: busy.description, kind: .temporary, held: busy.held,
                    holder: busy.holder.isEmpty ? nil : busy.holder, processExitCode: WorkerLock.busyExitCode
                )
            }
            if let failure = error as? WorkerLock.Failure {
                return Self(.lockFailed, message: failure.description, exitCode: failure.exitCode)
            }
            return Self(.lockFailed, message: error.localizedDescription)
        }

        fileprivate static func phase(_ phase: ExecCommand.Phase, error: any Error) -> Self {
            switch error {
            case let transport as SSHRsync.ConfirmedExecuteError:
                let code: Code = switch transport {
                case .transportLost: .transportLost
                case .unconfirmed: .executeUnconfirmed
                }
                return Self(code, message: transport.description, phase: phase, exitCode: transport.exitCode)
            case let failure as ExecCommand.PhaseFailure:
                return Self(.phaseFailed, message: failure.description, phase: phase, exitCode: failure.exitCode)
            default:
                return Self(.phaseFailed, message: error.localizedDescription, phase: phase)
            }
        }
    }

    private struct Phase: Encodable {
        enum Status: String, Encodable {
            case succeeded, failed, interrupted
        }

        let phase: ExecCommand.Phase
        let status: Status
        let exitCode: Int32?
        let message: String?

        init(_ result: ExecCommand.PhaseResult) {
            phase = result.phase
            switch result.outcome {
            case let .succeeded(code):
                (status, exitCode, message) = (.succeeded, code, nil)
            case let .failed(error):
                let failure = Failure.phase(phase, error: error)
                (status, exitCode, message) = (.failed, failure.exitCode, failure.message)
            case let .interrupted(interruption):
                (status, exitCode, message) = (.interrupted, nil, interruption.description)
            }
        }
    }

    private struct History: Encodable {
        enum Status: String, Encodable {
            case notAttempted, saved, failed
        }

        let status: Status
        let message: String?
    }

    private let projectExitCode: Int32?
    private let runFolder: String?
    private let phases: [Phase]
    private let history: History
    let error: Failure?

    var exitCode: Int32 { error?.processExitCode ?? 0 }

    var historyWarning: String? {
        error?.code == .historyFailed ? nil : history.message
    }

    init(configFailure: String, signal: Int32?) {
        projectExitCode = nil
        runFolder = nil
        phases = []
        history = History(status: .notAttempted, message: nil)
        error = if let signal {
            .interrupted(Interrupted(signal: signal))
        } else {
            Failure(.configFailed, message: configFailure)
        }
    }

    init(run: ExecCommand.RunResult, signal: Int32?) {
        projectExitCode = run.projectExitCode
        phases = run.phases.map(Phase.init)
        switch run.history {
        case .notAttempted:
            (runFolder, history) = (nil, History(status: .notAttempted, message: nil))
        case let .saved(folder):
            (runFolder, history) = (folder.path, History(status: .saved, message: nil))
        case let .failed(error):
            let pulled = phases.contains { $0.phase == .pull && $0.status == .succeeded }
            let message = pulled ? error.description : error.saveFailureMessage
            (runFolder, history) = (nil, History(status: .failed, message: message))
        }

        let phaseFailure = run.phases.lazy.compactMap { result -> Failure? in
            guard case let .failed(error) = result.outcome else { return nil }
            return .phase(result.phase, error: error)
        }.first
        if let interruption = signal.map(Interrupted.init) ?? run.interruption {
            error = .interrupted(interruption)
        } else if let lockError = run.lockError {
            error = .lock(lockError)
        } else if let phaseFailure {
            error = phaseFailure
        } else if let message = history.message {
            error = Failure(.historyFailed, message: message)
        } else {
            error = nil
        }
    }

    private enum CodingKeys: String, CodingKey {
        case resultVersion, projectExitCode, runFolder, phases, history, error
    }

    func encode(to encoder: Encoder) throws {
        var object = encoder.container(keyedBy: CodingKeys.self)
        try object.encode(1, forKey: .resultVersion)
        try object.encode(projectExitCode, forKey: .projectExitCode)
        try object.encode(runFolder, forKey: .runFolder)
        try object.encode(phases, forKey: .phases)
        try object.encode(history, forKey: .history)
        try object.encode(error, forKey: .error)
    }

    func write() throws -> Int32 {
        var data = try JSONEncoder().encode(self)
        data.append(0x0A)
        try FileHandle.standardOutput.write(contentsOf: data)
        return exitCode
    }
}
