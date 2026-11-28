import Foundation
import Testing

@Suite("Interrupt End-to-End")
struct InterruptEndToEndTests {
    @Test(arguments: [(SIGINT, true), (SIGTERM, false)])
    func `an interrupted run ends its project command before it frees the worker root`(signal: Int32, toProcessGroup: Bool) async throws {
        let harness = try EndToEndHarness()
        let workerRoot = harness.hostRoot.deletingLastPathComponent().appendingPathComponent("worker-root")
        try FileManager.default.createDirectory(at: workerRoot, withIntermediateDirectories: true)
        let started = workerRoot.appendingPathComponent("started")

        let run = try harness.start(
            ["exec", "--", "sh", "-c", "echo $$ > started; exec sleep 30"],
            environment: [
                "E2E_WORKER_ROOT": workerRoot.path,
                "E2E_WORKER_OUT": workerRoot.appendingPathComponent("out").path,
                "FAKE_EXEC_ON_HOST": "1",
            ]
        )
        let projectCommand = try await Self.processIdentifier(writtenTo: started)
        defer { kill(projectCommand, SIGKILL) }
        run.send(signal, toProcessGroup: toProcessGroup)

        let lockFile = try #require(Self.lockFile(under: harness.hostRoot.deletingLastPathComponent()))
        let deadline = Date().addingTimeInterval(20)
        while !Self.isFree(lockFile), Date() < deadline {
            try await Task.sleep(for: .milliseconds(5))
        }
        let runningWhenFreed = Self.isRunning(projectCommand)
        let result = try await run.finish()

        #expect(!runningWhenFreed)
        #expect(result.exitCode == 128 + signal)
        #expect(result.phases == ["preflight", "lock", "sync", "clear", "execute", "end"])
        #expect(result.normalizedTrace.last == .init(kind: "process_exit", phase: nil, exitCode: 128 + signal, note: nil))
    }

    private static func processIdentifier(writtenTo file: URL) async throws -> pid_t {
        let deadline = Date().addingTimeInterval(10)
        while Date() < deadline {
            if let text = try? String(contentsOf: file, encoding: .utf8), let pid = pid_t(text.trimmingCharacters(in: .whitespacesAndNewlines)) {
                return pid
            }
            try await Task.sleep(for: .milliseconds(10))
        }
        throw CancellationError()
    }

    private static func lockFile(under base: URL) -> URL? {
        FileManager.default.enumerator(at: base, includingPropertiesForKeys: nil)?
            .compactMap { $0 as? URL }
            .first { $0.pathExtension == "lock" }
    }

    /// Whether `lockf` can take the lock right now; it frees it again at once.
    private static func isFree(_ lockFile: URL) -> Bool {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/lockf")
        process.arguments = ["-s", "-t", "0", lockFile.path, "true"]
        guard (try? process.run()) != nil else { return false }
        process.waitUntilExit()
        return process.terminationStatus == 0
    }

    /// Whether `pid` names a live process; a zombie waiting for its parent counts as ended.
    private static func isRunning(_ pid: pid_t) -> Bool {
        let process = Process()
        let output = Pipe()
        process.executableURL = URL(fileURLWithPath: "/bin/ps")
        process.arguments = ["-o", "stat=", "-p", String(pid)]
        process.standardOutput = output
        guard (try? process.run()) != nil else { return false }
        process.waitUntilExit()
        let state = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        return process.terminationStatus == 0 && !state.hasPrefix("Z")
    }
}
