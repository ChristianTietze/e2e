import Foundation

/// SIGINT and SIGTERM, taken from their default of ending e2e at once, so a run can end what it started first.
/// Only the first signal counts; later ones are ignored.
final class Interruption: @unchecked Sendable {
    private let lock = NSLock()
    private var received: Int32?
    private var handlers: [@Sendable () -> Void] = []
    private var sources: [any DispatchSourceSignal] = []

    /// An interruption that only `receive(_:)` triggers.
    init() {}

    /// Takes over SIGINT and SIGTERM for the rest of the process.
    static func install() -> Interruption {
        let interruption = Interruption()
        interruption.sources = [SIGINT, SIGTERM].map { number in
            ignoreByDefault(number)
            let source = DispatchSource.makeSignalSource(signal: number, queue: .global())
            source.setEventHandler { interruption.receive(number) }
            source.resume()
            return source
        }
        return interruption
    }

    /// The first signal received, if any.
    var signal: Int32? {
        lock.withLock { received }
    }

    func receive(_ number: Int32) {
        let toRun: [@Sendable () -> Void] = lock.withLock {
            guard received == nil else { return [] }
            received = number
            defer { handlers = [] }
            return handlers
        }
        toRun.forEach { $0() }
    }

    /// Runs `handler` once the first signal arrives, or at once when it already has.
    func whenReceived(_ handler: @escaping @Sendable () -> Void) {
        let alreadyReceived = lock.withLock {
            if received == nil { handlers.append(handler) }
            return received != nil
        }
        if alreadyReceived { handler() }
    }

    /// Throws `Interrupted` once a signal has arrived.
    func check() throws(Interrupted) {
        if let signal { throw Interrupted(signal: signal) }
    }
}

private func ignoreByDefault(_ number: Int32) {
    signal(number, SIG_IGN)
}

/// A run that ended early because e2e received a signal.
struct Interrupted: Error, Equatable, CustomStringConvertible {
    let signal: Int32

    /// The shell's convention for a process ended by `signal`.
    var exitCode: Int32 { 128 + signal }

    var description: String { "interrupted by \(Self.name(signal))" }

    static func name(_ signal: Int32) -> String {
        switch signal {
        case SIGINT: "SIGINT"
        case SIGTERM: "SIGTERM"
        default: "signal \(signal)"
        }
    }
}
