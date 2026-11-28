import CryptoKit
import Foundation

/// The exclusive lock a run holds on its worker root, on the worker, so runs from any host take turns.
///
/// The lock lives as long as one ssh connection whose remote `cat` waits on stdin: releasing closes stdin,
/// and a host process that dies closes it too, which ends `cat` and frees the lock.
enum WorkerLock {
    /// The exit code of a run refused because another run holds its worker root (sysexits `EX_TEMPFAIL`).
    static let busyExitCode: Int32 = 75

    struct Busy: Error, CustomStringConvertible {
        let workerRoot: String
        /// Who holds the lock, as that run recorded it, or empty when unknown.
        let holder: String

        var description: String {
            let held = holder.isEmpty ? "" : " (\(holder))"
            return "worker busy: another run holds \(workerRoot)\(held); retry when it ends"
        }
    }

    struct Failure: Error, CustomStringConvertible {
        let exitCode: Int32

        var description: String { "could not lock the worker root (exit \(exitCode))" }
    }

    /// A held lock; `release()` frees it.
    final class Holder {
        private let process: Process
        private let stdin: Pipe

        fileprivate init(process: Process, stdin: Pipe) {
            self.process = process
            self.stdin = stdin
        }

        func release() {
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

    /// The ssh command that takes the worker root's lock, prints `locked`, then holds it until its stdin closes.
    /// When another run holds it, the command prints that run's holder line and exits `busyExitCode`.
    static func args(config: E2EConfig, holder: String) -> [String] {
        let script = [
            "umask 077",
            "d=\(directory)",
            "mkdir -p \"$d\" || exit 1",
            "f=\"$d/\(fileName(workerRoot: config.workerRoot))\"",
            "/usr/bin/lockf -s -t 0 \"$f.lock\" sh -c 'printf \"%s\\n\" \"$1\" > \"$0.holder\"; echo locked; exec cat' \"$f\" \(SSHRsync.shellQuote(holder))",
            "s=$?",
            "if [ $s -eq \(busyExitCode) ]; then cat \"$f.holder\" 2>/dev/null; fi",
            "exit $s",
        ].joined(separator: "; ")
        return SSHRsync.sshArgs(config: config, remoteCommand: script)
    }

    /// The worker directory that holds every lock of the worker login, as a shell word that expands `$(id -u)`.
    static let directory = "/tmp/e2e-lock-$(id -u)"

    /// The name the worker root's lock files share in `directory`, before their extension.
    /// Spellings of the worker root that differ only in repeated or trailing slashes share one name.
    static func fileName(workerRoot: WorkerPath) -> String {
        let root = workerRoot.path
        let lockKey = (root.hasPrefix("/") ? "/" : "") + root.split(separator: "/").joined(separator: "/")
        return SHA256.hash(data: Data(lockKey.utf8)).prefix(8).map { String(format: "%02x", $0) }.joined()
    }

    /// Takes the lock with `command`, an argv from `args(config:holder:)`.
    static func acquire(_ command: [String], workerRoot: String) throws -> Holder {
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
                return Holder(process: process, stdin: stdin)
            }
        }
        process.waitUntilExit()
        let text = String(decoding: output, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        if process.terminationStatus == busyExitCode {
            throw Busy(workerRoot: workerRoot, holder: text)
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
