import CryptoKit
import Foundation

/// The exclusive lock a run holds on its worker root, and on its lock name when it has one, on the worker,
/// so runs from any host take turns.
///
/// The lock lives as long as one ssh connection whose remote holder reads the host's heartbeats on stdin.
/// Releasing closes stdin, and so does a host process that dies; a host that goes silent with stdin still open,
/// because it sleeps or lost its network, loses the lock after `Liveness.timeoutSeconds`.
enum WorkerLock {
    /// The exit code of a run refused because another run holds its worker root (sysexits `EX_TEMPFAIL`).
    static let busyExitCode: Int32 = 75

    struct Busy: Error, CustomStringConvertible {
        /// What the other run holds: a worker root, or "lock <name>".
        let held: String
        /// Who holds the lock, as that run recorded it, or empty when unknown.
        let holder: String

        var description: String {
            let since = holder.isEmpty ? "" : " (\(holder))"
            return "worker busy: another run holds \(held)\(since); retry when it ends"
        }
    }

    struct Failure: Error, CustomStringConvertible {
        let exitCode: Int32

        var description: String { "could not lock the worker root (exit \(exitCode))" }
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

    /// A held lock that sends heartbeats until `release()` frees it.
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

        func release() {
            stopHeartbeats.signal()
            heartbeatsStopped.wait()
            try? stdin.fileHandleForWriting.close()
            let deadline = Date().addingTimeInterval(5)
            while process.isRunning && Date() < deadline {
                Thread.sleep(forTimeInterval: 0.02)
            }
            if process.isRunning {
                process.terminate()
            }
        }
    }

    /// The ssh command that takes the lock name's lock, if any, then the worker root's, prints `locked`,
    /// then holds both until its stdin closes or brings no line for `liveness.timeoutSeconds`.
    /// When another run holds one, the command prints `namedBusyMarker` if that is the lock name's,
    /// then that run's holder line, and exits `busyExitCode`.
    static func args(config: E2EConfig, holder: String, liveness: Liveness = .standard) -> [String] {
        let wait = "while IFS= read -r -t \(liveness.timeoutSeconds) _; do :; done"
        let lockRoot = "/usr/bin/lockf -s -t 0 \"$f.lock\""
        let lines: [String]
        if let lockName = config.lockName {
            lines = [
                "n=\"$d/\(fileName(lockName: lockName))\"",
                "/usr/bin/lockf -s -t 0 \"$n.lock\" \(lockRoot) /bin/bash -c 'printf \"%s\\n\" \"$1\" > \"$0.holder\"; printf \"%s\\n\" \"$1\" > \"$2.holder\"; echo locked; \(wait)' \"$f\" \(SSHRsync.shellQuote(holder)) \"$n\"",
                "s=$?",
                "if [ $s -eq \(busyExitCode) ]; then if /usr/bin/lockf -s -t 0 \"$n.lock\" true; then cat \"$f.holder\"; else echo \(namedBusyMarker); cat \"$n.holder\"; fi 2>/dev/null; fi",
            ]
        } else {
            lines = [
                "\(lockRoot) /bin/bash -c 'printf \"%s\\n\" \"$1\" > \"$0.holder\"; echo locked; \(wait)' \"$f\" \(SSHRsync.shellQuote(holder))",
                "s=$?",
                "if [ $s -eq \(busyExitCode) ]; then cat \"$f.holder\" 2>/dev/null; fi",
            ]
        }
        // The holder runs under bash, not sh: on a worker whose /bin/sh is dash, `read -t` fails at once.
        let script = (
            [
                "umask 077",
                "d=\(directory)",
                "mkdir -p \"$d\" || exit 1",
                "f=\"$d/\(fileName(workerRoot: config.workerRoot))\"",
            ] + lines + ["exit $s"]
        ).joined(separator: "; ")
        return SSHRsync.sshArgs(config: config, remoteCommand: script)
    }

    /// The line a refused lock command prints before the holder when the lock name's lock is the one held.
    static let namedBusyMarker = "named"

    /// The worker directory that holds every lock of the worker login, as a shell word that expands `$(id -u)`.
    static let directory = "/tmp/e2e-lock-$(id -u)"

    /// The name the worker root's lock files share in `directory`, before their extension.
    /// Spellings of the worker root that differ only in repeated or trailing slashes share one name.
    static func fileName(workerRoot: WorkerPath) -> String {
        let root = workerRoot.path
        let lockKey = (root.hasPrefix("/") ? "/" : "") + root.split(separator: "/").joined(separator: "/")
        return SHA256.hash(data: Data(lockKey.utf8)).prefix(8).map { String(format: "%02x", $0) }.joined()
    }

    /// The name the lock name's lock files share in `directory`, before their extension; never a worker root's.
    static func fileName(lockName: LockName) -> String {
        "name-\(lockName.name)"
    }

    /// Takes the lock with `command`, an argv from `args(config:holder:liveness:)` with the same `config` and `liveness`.
    static func acquire(_ command: [String], config: E2EConfig, liveness: Liveness = .standard) throws -> Holder {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        process.arguments = command
        let stdin = Pipe()
        let stdout = Pipe()
        process.standardInput = stdin
        process.standardOutput = stdout
        try process.run()

        var output = Data()
        while true {
            let chunk = stdout.fileHandleForReading.availableData
            if chunk.isEmpty { break }
            output.append(chunk)
            if String(decoding: output, as: UTF8.self).hasPrefix("locked\n") {
                return Holder(process: process, stdin: stdin, heartbeatInterval: liveness.heartbeatInterval)
            }
        }
        process.waitUntilExit()
        let text = String(decoding: output, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        if process.terminationStatus == busyExitCode {
            if let lockName = config.lockName, text.hasPrefix(namedBusyMarker + "\n") || text == namedBusyMarker {
                let holder = text.dropFirst(namedBusyMarker.count).trimmingCharacters(in: .whitespacesAndNewlines)
                throw Busy(held: "lock \(lockName.name)", holder: holder)
            }
            throw Busy(held: config.workerRoot.path, holder: text)
        }
        throw Failure(exitCode: process.terminationStatus == 0 ? 1 : process.terminationStatus)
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
