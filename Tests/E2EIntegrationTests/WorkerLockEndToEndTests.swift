import Foundation
import Testing

@Suite("Worker lock End-to-End")
struct WorkerLockEndToEndTests {
    @Test
    func `a second run against a held worker root fails before sync, and the first run finishes`() async throws {
        let lockBase = FileManager.default.temporaryDirectory.appendingPathComponent("e2e-lock-test-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: lockBase, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: lockBase) }
        let first = try EndToEndHarness()
        let second = try EndToEndHarness()

        let release = lockBase.appendingPathComponent("release-first-run")
        async let firstResult = first.run(["exec", "--", "make"], environment: ["FAKE_LOCK_BASE": lockBase.path, "FAKE_EXEC_WAIT_FILE": release.path])
        let deadline = Date().addingTimeInterval(10)
        while try !Self.holderRecorded(in: lockBase), Date() < deadline {
            try await Task.sleep(for: .milliseconds(50))
        }
        let secondResult = try await second.run(["exec", "--", "make"], environment: ["FAKE_LOCK_BASE": lockBase.path])
        FileManager.default.createFile(atPath: release.path, contents: nil)
        let firstFinished = try await firstResult

        #expect(secondResult.exitCode == 75)
        #expect(secondResult.phases == ["preflight", "lock"])
        #expect(secondResult.stderr.contains("error: worker busy: another run holds /worker/work (since 20"))
        #expect(secondResult.stderr.contains("from host "))
        #expect(secondResult.normalizedTrace.last == .init(kind: "process_exit", phase: nil, exitCode: 75, note: nil))
        #expect(firstFinished.exitCode == 0)
        #expect(firstFinished.phases == ["preflight", "lock", "sync", "clear", "execute", "pull"])

        let third = try await second.run(["exec", "--", "make"], environment: ["FAKE_LOCK_BASE": lockBase.path])
        #expect(third.exitCode == 0)
    }

    @Test
    func `a run whose host goes silent frees the worker root within the lock timeout`() async throws {
        let lockBase = FileManager.default.temporaryDirectory.appendingPathComponent("e2e-lock-test-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: lockBase, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: lockBase) }
        let first = try EndToEndHarness()
        let second = try EndToEndHarness()
        let release = lockBase.appendingPathComponent("release-first-run")
        let environment = ["FAKE_LOCK_BASE": lockBase.path, "E2E_TEST_LOCK_TIMEOUT": "2"]

        let silent = try first.start(["exec", "--", "make"], environment: environment.merging(["FAKE_EXEC_WAIT_FILE": release.path]) { $1 })
        try await Self.waitForHolder(in: lockBase)
        silent.send(SIGSTOP)
        let silencedAt = Date()
        var secondResult = try await second.run(["exec", "--", "make"], environment: environment)
        while secondResult.exitCode == 75, Date().timeIntervalSince(silencedAt) < 10 {
            try await Task.sleep(for: .milliseconds(100))
            secondResult = try await second.run(["exec", "--", "make"], environment: environment)
        }
        let freedAfter = Date().timeIntervalSince(silencedAt)
        silent.send(SIGCONT)
        FileManager.default.createFile(atPath: release.path, contents: nil)
        _ = try await silent.finish()

        #expect(secondResult.exitCode == 0)
        #expect(freedAfter < 5)
    }

    @Test
    func `a run whose host keeps sending heartbeats holds the worker root past the lock timeout`() async throws {
        let lockBase = FileManager.default.temporaryDirectory.appendingPathComponent("e2e-lock-test-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: lockBase, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: lockBase) }
        let first = try EndToEndHarness()
        let second = try EndToEndHarness()
        let release = lockBase.appendingPathComponent("release-first-run")
        let environment = ["FAKE_LOCK_BASE": lockBase.path, "E2E_TEST_LOCK_TIMEOUT": "2"]

        let alive = try first.start(["exec", "--", "make"], environment: environment.merging(["FAKE_EXEC_WAIT_FILE": release.path]) { $1 })
        try await Self.waitForHolder(in: lockBase)
        try await Task.sleep(for: .seconds(4))
        let secondResult = try await second.run(["exec", "--", "make"], environment: environment)
        FileManager.default.createFile(atPath: release.path, contents: nil)
        let firstResult = try await alive.finish()

        #expect(secondResult.exitCode == 75)
        #expect(firstResult.exitCode == 0)
    }

    private static func waitForHolder(in base: URL) async throws {
        let deadline = Date().addingTimeInterval(10)
        while try !holderRecorded(in: base), Date() < deadline {
            try await Task.sleep(for: .milliseconds(50))
        }
    }

    private static func holderRecorded(in base: URL) throws -> Bool {
        guard let directories = FileManager.default.enumerator(at: base, includingPropertiesForKeys: nil) else { return false }
        return directories.contains { ($0 as? URL)?.pathExtension == "holder" }
    }
}
