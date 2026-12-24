import CryptoKit
import Foundation

/// The screen's exclusive lock on the worker, which runs, holds and `ui` sessions take, so whatever drives the worker login's screen takes turns.
///
/// The lock lives as long as one ssh connection whose remote holder reads the host's heartbeats on stdin.
/// Releasing closes stdin, and so does a host process that dies; a host that goes silent with stdin still open,
/// because it sleeps or lost its network, loses the lock after `Liveness.timeoutSeconds`.
enum WorkerLock {
    /// The exit code of a run refused because another holder has the screen (sysexits `EX_TEMPFAIL`).
    static let busyExitCode: Int32 = 75

    struct Busy: Error, CustomStringConvertible {
        /// What the other holder has.
        let held = "screen"
        /// Who holds the lock, as its holder recorded it, or empty when unknown.
        let holder: String

        var description: String { "\(situation); retry when it ends" }

        /// The status line of a run that waits up to `seconds` for this lock.
        func waiting(seconds: Int) -> String { "\(situation); waiting up to \(seconds) seconds" }

        private var situation: String {
            holder.isEmpty ? "worker busy: screen held" : "worker busy: screen held by \(holder)"
        }
    }

    struct Failure: Error, CustomStringConvertible {
        let exitCode: Int32

        var description: String { "could not lock the screen (exit \(exitCode))" }
    }

    /// How long the worker keeps the lock without a heartbeat, and how often the host sends one.
    struct Liveness {
        /// Whole seconds, as the worker's `read -t` takes them.
        let timeoutSeconds: Int

        var heartbeatInterval: TimeInterval { TimeInterval(timeoutSeconds) / 3 }

        static let standard = Liveness(timeoutSeconds: 30)

        /// `standard`, or in a debug build the whole seconds `E2E_TEST_LOCK_TIMEOUT` names.
        static var current: Liveness {
            #if DEBUG
            if let value = ProcessInfo.processInfo.environment["E2E_TEST_LOCK_TIMEOUT"].flatMap({ Int($0) }), value > 0 {
                return Liveness(timeoutSeconds: value)
            }
            #endif
            return standard
        }
    }

    /// A held lock that sends heartbeats until `release(onForcedEnd:)` frees it.
    final class Holder {
        private let process: Process
        private let stdin: Pipe
        private let stopHeartbeats = DispatchSemaphore(value: 0)
        private let heartbeatsStopped = DispatchSemaphore(value: 0)

        fileprivate init(process: Process, stdin: Pipe, heartbeatInterval: TimeInterval) {
            self.process = process
            self.stdin = stdin
            let fd = stdin.fileHandleForWriting.fileDescriptor
            // A heartbeat to an ssh that has exited must fail with EPIPE instead of killing e2e,
            // and one to an ssh that stopped reading must not block.
            _ = fcntl(fd, F_SETNOSIGPIPE, 1)
            _ = fcntl(fd, F_SETFL, fcntl(fd, F_GETFL) | O_NONBLOCK)
            Thread.detachNewThread { [stopHeartbeats, heartbeatsStopped] in
                var newline = UInt8(ascii: "\n")
                repeat {
                    _ = write(fd, &newline, 1)
                } while stopHeartbeats.wait(timeout: .now() + heartbeatInterval) == .timedOut
                heartbeatsStopped.signal()
            }
        }

        /// Whether the worker still holds the lock: false once its ssh connection has ended.
        var isHeld: Bool { process.isRunning }

        /// Frees the lock. Calls `onForcedEnd` with a status line when its ssh connection did not close in time and gets SIGTERM.
        func release(onForcedEnd: (String) -> Void) {
            stopHeartbeats.signal()
            heartbeatsStopped.wait()
            try? stdin.fileHandleForWriting.close()
            let grace = 5
            let deadline = Date().addingTimeInterval(TimeInterval(grace))
            while process.isRunning && Date() < deadline {
                Thread.sleep(forTimeInterval: 0.02)
            }
            if process.isRunning {
                process.terminate()
                onForcedEnd("[e2e] the lock connection did not close within \(grace)s; terminating it")
            }
        }
    }

    /// Who takes the screen's lock from the host, as its holder line names them.
    enum Claim: Equatable {
        /// An `exec` or `provision` run on the config's worker root.
        case run
        /// Work outside a run, such as a screen recording, with what it is for.
        case hold(reason: String?)
    }

    /// The ssh command that takes the screen's lock, records `claim` with `holder` as its holder, prints `locked`,
    /// then holds it until its stdin closes or brings no line for `liveness.timeoutSeconds`.
    /// When another holder has it, the command prints that holder's line;
    /// with a lock wait it then prints `waitingMarker` and waits up to that long.
    /// When the lock stays held, it prints the holder once more and exits `busyExitCode`.
    static func args(config: E2EConfig, claim: Claim = .run, holder: String, liveness: Liveness = .standard) -> [String] {
        let record = SSHRsync.shellQuote(holderRecord(claim, config: config, holder: holder))
        let take = { (seconds: Int) in
            "/usr/bin/lockf -k -s -t \(seconds) \"$f.lock\" /bin/bash -c 'printf \"%s\\n\" \"$1\" > \"$0.holder\"; echo locked; while IFS= read -r -t \(liveness.timeoutSeconds) _; do :; done' \"$f\" \(record)"
        }
        let held = "cat \"$f.holder\" 2>/dev/null"
        var waiting: [String] = []
        if config.lockWait.seconds > 0 {
            waiting = ["if [ $s -eq \(busyExitCode) ]; then \(held); echo \(waitingMarker); \(take(config.lockWait.seconds)); s=$?; fi"]
        }
        // The holder runs under bash, not sh: on a worker whose /bin/sh is dash, `read -t` fails at once.
        let script = ["umask 077", "d=\(directory)", "mkdir -p \"$d\" || exit 1", "f=\"$d/\(screenFileName)\"", take(0), "s=$?"]
            + waiting
            + ["if [ $s -eq \(busyExitCode) ]; then \(held); fi", "exit $s"]
        return SSHRsync.sshArgs(config: config, remoteCommand: script.joined(separator: "; "))
    }

    /// What `claim` records as the screen's holder, for example "run on /Users/runner/work/app since … from host mymac".
    static func holderRecord(_ claim: Claim, config: E2EConfig, holder: String) -> String {
        switch claim {
        case .run: "run on \(config.workerRoot.path) \(holder)"
        case let .hold(reason?): "hold for \(reason) \(holder)"
        case .hold(nil): "hold \(holder)"
        }
    }

    /// The line a lock command prints after the holder when it starts to wait for a held lock.
    static let waitingMarker = "waiting"

    /// The worker directory that holds every lock of the worker login, as a shell word that expands `$(id -u)`.
    static let directory = "/tmp/e2e-lock-$(id -u)"

    /// The name the screen's lock files share in `directory`, before their extension.
    /// Whatever drives the worker login's screen through e2e takes this lock: runs, holds and `ui` sessions.
    static let screenFileName = "screen"

    /// The name the worker root's lock files share in `directory`, before their extension.
    /// Spellings of the worker root that differ only in repeated or trailing slashes share one name.
    static func fileName(workerRoot: WorkerPath) -> String {
        let root = workerRoot.path
        let lockKey = (root.hasPrefix("/") ? "/" : "") + root.split(separator: "/").joined(separator: "/")
        return SHA256.hash(data: Data(lockKey.utf8)).prefix(8).map { String(format: "%02x", $0) }.joined()
    }

    /// Takes the lock with `command`, an argv from `args(config:claim:holder:liveness:)` with the same `liveness`.
    /// Calls `onWait` with the holder of the lock when the command starts to wait for it.
    /// An interruption while it waits gives up the wait and throws `Interrupted`.
    static func acquire(
        _ command: [String],
        liveness: Liveness = .standard,
        interruption: Interruption = Interruption(),
        onWait: (Busy) -> Void = { _ in }
    ) throws -> Holder {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        process.arguments = command
        let stdin = Pipe()
        let stdout = Pipe()
        process.standardInput = stdin
        process.standardOutput = stdout
        try process.run()
        let wait = PendingWait(process)
        interruption.whenReceived { wait.giveUp() }
        defer { wait.end() }

        var unread = Data()
        var lines: [String] = []
        while true {
            let chunk = stdout.fileHandleForReading.availableData
            if chunk.isEmpty { break }
            unread.append(chunk)
            while let newline = unread.firstIndex(of: UInt8(ascii: "\n")) {
                let line = String(decoding: unread[..<newline], as: UTF8.self)
                unread.removeSubrange(...newline)
                switch line {
                case "locked":
                    return Holder(process: process, stdin: stdin, heartbeatInterval: liveness.heartbeatInterval)
                case waitingMarker:
                    onWait(busy(lines))
                    lines = []
                default:
                    lines.append(line)
                }
            }
        }
        process.waitUntilExit()
        try interruption.check()
        if process.terminationStatus == busyExitCode {
            throw busy(lines + [String(decoding: unread, as: UTF8.self)])
        }
        throw Failure(exitCode: process.terminationStatus == 0 ? 1 : process.terminationStatus)
    }

    /// Who holds the lock, from the lines a lock command prints about it.
    private static func busy(_ lines: [String]) -> Busy {
        Busy(holder: lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines))
    }

    /// A lock command that may still be waiting, which an interruption ends until the lock is taken.
    private final class PendingWait: @unchecked Sendable {
        private let lock = NSLock()
        private var process: Process?

        init(_ process: Process) {
            self.process = process
        }

        func giveUp() {
            lock.withLock { process?.terminate() }
        }

        func end() {
            lock.withLock { process = nil }
        }
    }

    /// What a run records about itself in the lock, for example "since 2026-11-27T16:47:52.714Z from host mymac".
    static func holderLine(startedAt: Date, host: String = localHostName()) -> String {
        "since \(startedAt.formatted(TraceEvent.timestampFormat)) from host \(host)"
    }

    /// This host's name as `hostname` prints it, without a DNS lookup.
    static func localHostName() -> String {
        var name = [CChar](repeating: 0, count: 256)
        guard gethostname(&name, name.count) == 0 else { return "unknown" }
        return String(cString: name)
    }
}
