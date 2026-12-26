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
        #expect(secondResult.stderr.contains("error: worker busy: screen held by run on /worker/work since 20"))
        #expect(secondResult.stderr.contains("from host "))
        #expect(secondResult.normalizedTrace.last == .init(kind: "process_exit", phase: nil, exitCode: 75, note: "worker_busy"))
        #expect(firstFinished.exitCode == 0)
        #expect(firstFinished.phases == ["preflight", "lock", "sync", "clear", "execute", "pull"])

        let third = try await second.run(["exec", "--", "make"], environment: ["FAKE_LOCK_BASE": lockBase.path])
        #expect(third.exitCode == 0)
    }

    @Test
    func `a run says when it has the lock, also without waiting for it`() async throws {
        let result = try await EndToEndHarness().run(["exec", "--", "make"])

        let status = result.stderr.split(separator: "\n")
        let preflight = try #require(status.firstIndex { $0.hasPrefix("[e2e] preflight completed") })
        #expect(status[preflight + 1] == "[e2e] lock taken")
        #expect(!result.stderr.contains("did not close"))
    }

    @Test
    func `a lock connection that does not close is ended and reported, and the run keeps its exit code`() async throws {
        let gate = FileManager.default.temporaryDirectory.appendingPathComponent("e2e-release-gate-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: gate) }

        let result = try await EndToEndHarness().run(["exec", "--", "make"], environment: ["FAKE_LOCK_RELEASE_GATE": gate.path])

        #expect(result.exitCode == 0)
        #expect(result.stderr.hasSuffix("[e2e] the lock connection did not close within 5s; terminating it\n"))
    }

    @Test
    func `runs on different worker roots take turns on the screen`() async throws {
        let (first, second) = try await Self.secondRunOnOtherRoot()

        #expect(second.exitCode == 75)
        #expect(second.phases == ["preflight", "lock"])
        #expect(second.stderr.contains("error: worker busy: screen held by run on /worker/work since 20"))
        #expect(first.exitCode == 0)
    }

    @Test
    func `a run with a lock wait says whom it waits for and goes on once the lock is free`() async throws {
        let (first, second) = try await Self.secondRunWhileFirstHolds(
            first: [:],
            second: ["E2E_LOCK_WAIT": "10", "E2E_WORKER_ROOT": "/worker/other", "E2E_WORKER_OUT": "/worker/other/out"],
            whileWaiting: { waiting in _ = try await Self.waitForLockWait(waiting) }
        )

        #expect(second.exitCode == 0)
        #expect(second.phases == ["preflight", "lock", "sync", "clear", "execute", "pull"])
        #expect(second.stderr.contains("[e2e] worker busy: screen held by run on /worker/work since 20"))
        #expect(second.stderr.contains("; waiting up to 10 seconds\n"))
        #expect(second.stderr.contains("[e2e] lock taken after waiting "))
        #expect(first.exitCode == 0)
    }

    @Test
    func `a run whose lock wait runs out fails as busy`() async throws {
        let (_, second) = try await Self.secondRunWhileFirstHolds(
            first: [:],
            second: ["E2E_LOCK_WAIT": "1"],
            whileWaiting: { waiting in _ = try await waiting.finish() }
        )

        #expect(second.exitCode == 75)
        #expect(second.phases == ["preflight", "lock"])
        #expect(second.stderr.contains("; waiting up to 1 seconds\n"))
        #expect(second.stderr.contains("error: worker busy: screen held by run on /worker/work since 20"))
    }

    @Test
    func `an interrupt ends a run that waits for the lock`() async throws {
        var interruptedAt = Date.distantPast
        let (_, second) = try await Self.secondRunWhileFirstHolds(
            first: [:],
            second: ["E2E_LOCK_WAIT": "30"],
            whileWaiting: { waiting in
                guard try await Self.waitForLockWait(waiting) else { return }
                interruptedAt = Date()
                waiting.send(SIGINT)
                _ = try await waiting.finish()
            }
        )

        #expect(second.exitCode == 130)
        #expect(second.phases == ["preflight", "lock"])
        #expect(second.stderr.contains("error: interrupted by SIGINT"))
        #expect(Date().timeIntervalSince(interruptedAt) < 10)
    }

    /// Starts a second exec while a first exec holds its locks, runs `whileWaiting`, then lets the first one end.
    private static func secondRunWhileFirstHolds(
        first firstEnvironment: [String: String],
        second secondEnvironment: [String: String],
        whileWaiting: (EndToEndHarness.Running) async throws -> Void = { _ in }
    ) async throws -> (first: EndToEndHarness.Result, second: EndToEndHarness.Result) {
        let lockBase = FileManager.default.temporaryDirectory.appendingPathComponent("e2e-lock-test-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: lockBase, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: lockBase) }
        let first = try EndToEndHarness()
        let second = try EndToEndHarness()
        let release = lockBase.appendingPathComponent("release-first-run")

        let held = try first.start(["exec", "--", "make"], environment: firstEnvironment.merging(["FAKE_LOCK_BASE": lockBase.path, "FAKE_EXEC_WAIT_FILE": release.path]) { $1 })
        try await waitForHolder(in: lockBase)
        let waiting = try second.start(["exec", "--", "make"], environment: secondEnvironment.merging(["FAKE_LOCK_BASE": lockBase.path]) { $1 })
        try await whileWaiting(waiting)
        FileManager.default.createFile(atPath: release.path, contents: nil)
        let firstResult = try await held.finish()
        return (firstResult, try await waiting.finish())
    }

    /// Runs a second exec on another worker root while a first exec on the default worker root holds its locks.
    private static func secondRunOnOtherRoot() async throws -> (first: EndToEndHarness.Result, second: EndToEndHarness.Result) {
        let lockBase = FileManager.default.temporaryDirectory.appendingPathComponent("e2e-lock-test-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: lockBase, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: lockBase) }
        let first = try EndToEndHarness()
        let second = try EndToEndHarness()
        let release = lockBase.appendingPathComponent("release-first-run")
        let otherRoot = ["E2E_WORKER_ROOT": "/worker/other", "E2E_WORKER_OUT": "/worker/other/out", "FAKE_LOCK_BASE": lockBase.path]

        let held = try first.start(["exec", "--", "make"], environment: ["FAKE_LOCK_BASE": lockBase.path, "FAKE_EXEC_WAIT_FILE": release.path])
        try await waitForHolder(in: lockBase)
        let secondResult = try await second.run(["exec", "--", "make"], environment: otherRoot)
        FileManager.default.createFile(atPath: release.path, contents: nil)
        return (try await held.finish(), secondResult)
    }

    @Test
    func `a run whose host goes silent frees the screen within the lock timeout`() async throws {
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
        while secondResult.exitCode == 75, Date().timeIntervalSince(silencedAt) < 20 {
            try await Task.sleep(for: .milliseconds(100))
            secondResult = try await second.run(["exec", "--", "make"], environment: environment)
        }
        let freedAfter = Date().timeIntervalSince(silencedAt)
        silent.send(SIGCONT)
        FileManager.default.createFile(atPath: release.path, contents: nil)
        _ = try await silent.finish()

        #expect(secondResult.exitCode == 0)
        // Includes the second run, which is slow on a busy machine; the default lock timeout is 30 seconds.
        #expect(freedAfter < 25)
    }

    @Test
    func `a run whose host keeps sending heartbeats holds the screen past the lock timeout`() async throws {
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

    @Test
    func `a hold keeps runs off the screen until its command exits, and status names it`() async throws {
        let lockBase = FileManager.default.temporaryDirectory.appendingPathComponent("e2e-lock-test-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: lockBase, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: lockBase) }
        let holding = try EndToEndHarness()
        let other = try EndToEndHarness()
        let release = lockBase.appendingPathComponent("release-hold")
        let environment = ["FAKE_LOCK_BASE": lockBase.path]

        let hold = try holding.start(
            ["lock", "hold", "--reason", "demo video", "--", "sh", "-c", "while [ ! -e \"$0\" ]; do sleep 0.05; done; exit 3", release.path],
            environment: environment
        )
        try await Self.waitForHolder(in: lockBase)
        let status = try await other.run(["lock", "status"], environment: environment)
        let refused = try await other.run(["exec", "--", "make"], environment: environment)
        FileManager.default.createFile(atPath: release.path, contents: nil)
        let held = try await hold.finish()
        let freed = try await other.run(["lock", "status"], environment: environment)

        #expect(status.exitCode == 0)
        #expect(status.stdout.hasPrefix("screen: held by hold for demo video since 20"))
        #expect(refused.exitCode == 75)
        #expect(refused.stderr.contains("error: worker busy: screen held by hold for demo video since 20"))
        #expect(held.exitCode == 3)
        #expect(held.stderr.contains("[e2e] released the screen"))
        #expect(freed.stdout == "screen: free\n")
    }

    private static func waitForHolder(in base: URL) async throws {
        let deadline = Date().addingTimeInterval(10)
        while try !holderRecorded(in: base), Date() < deadline {
            try await Task.sleep(for: .milliseconds(50))
        }
    }

    private static func waitForLockWait(_ waiting: EndToEndHarness.Running) async throws -> Bool {
        let deadline = ContinuousClock.now + .seconds(10)
        repeat {
            if try waiting.stderrSoFar().contains("; waiting up to ") { return true }
            try await Task.sleep(for: .milliseconds(50))
        } while ContinuousClock.now < deadline
        Issue.record("The second run did not report waiting for the lock")
        return false
    }

    private static func holderRecorded(in base: URL) throws -> Bool {
        guard let directories = FileManager.default.enumerator(at: base, includingPropertiesForKeys: nil) else { return false }
        return directories.contains { ($0 as? URL)?.pathExtension == "holder" }
    }
}
