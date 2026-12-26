import Foundation
@testable import e2e

/// Runs the compiled `e2e` binary in a fresh sandbox, with the fixture `ssh`, `rsync` and `xcodebuild` first on `PATH`.
///
/// The sandbox holds the working directory, which is `E2E_HOST_ROOT`, and `HOME`; it is deleted when the harness is released.
/// Inherited `E2E_*` and `FAKE_*` variables are dropped so the developer's shell cannot leak into a run.
final class EndToEndHarness {
    struct FakeCall: Codable, Equatable {
        struct UIRequest: Codable, Equatable {
            let args: [String]
            let session: String?
        }

        let tool: String
        let phase: String
        let argv: [String]
        let request: UIRequest?
        let pid: Int32?

        /// The ssh command line this call reaches the worker with: ssh's options before the target, or rsync's `-e`.
        /// Nil for calls that stay on the host.
        var remoteShell: String? {
            switch tool {
            case "ssh":
                guard let target = argv.firstIndex(of: "runner@vm.local") else { return nil }
                return (["ssh"] + argv[..<target]).joined(separator: " ")
            case "rsync":
                guard let flag = argv.firstIndex(of: "-e"), flag + 1 < argv.count else { return nil }
                return argv[flag + 1]
            default:
                return nil
            }
        }
    }

    struct NormalizedTraceEvent: Equatable {
        let kind: String
        let phase: String?
        let exitCode: Int32?
        let note: String?
    }

    struct Result {
        let exitCode: Int32
        let stdout: String
        let stderr: String
        let fakeCalls: [FakeCall]
        let traceEvents: [TraceEvent]

        var phases: [String] { fakeCalls.map(\.phase) }

        /// The run ID, as the run folder's name ends in it.
        var runID: String? {
            stderr.firstMatch(of: /\[e2e\] run folder: .*-([0-9a-f]{8})\n/).map { String($0.1) }
        }

        var normalizedTrace: [NormalizedTraceEvent] {
            traceEvents.map {
                NormalizedTraceEvent(kind: $0.kind.rawValue, phase: $0.phase?.rawValue, exitCode: $0.exitCode, note: $0.note?.wireValue)
            }
        }
    }

    let hostRoot: URL
    let home: URL
    private let sandbox: URL
    private let includeDefaultWorkerLogin: Bool
    private let fileManager = FileManager.default

    init(includeDefaultWorkerLogin: Bool = true) throws {
        self.includeDefaultWorkerLogin = includeDefaultWorkerLogin
        sandbox = fileManager.temporaryDirectory
            .appendingPathComponent("e2e-harness-\(UUID().uuidString)", isDirectory: true)
            .resolvingSymlinksInPath()
        hostRoot = sandbox.appendingPathComponent("host-root", isDirectory: true)
        home = sandbox.appendingPathComponent("home", isDirectory: true)
        try fileManager.createDirectory(at: hostRoot, withIntermediateDirectories: true)
        try fileManager.createDirectory(at: home, withIntermediateDirectories: true)
    }

    deinit {
        try? fileManager.removeItem(at: sandbox)
    }

    /// A started binary; `finish()` waits for it to exit.
    final class Running {
        let processIdentifier: pid_t
        private let process: Process
        private let exited: Task<Void, Never>
        private let harness: EndToEndHarness

        fileprivate init(process: Process, exited: Task<Void, Never>, harness: EndToEndHarness) {
            self.process = process
            self.exited = exited
            self.harness = harness
            processIdentifier = process.processIdentifier
        }

        /// Sends `signal` to the binary alone, or to its whole process group the way a terminal's Ctrl-C does.
        func send(_ signal: Int32, toProcessGroup: Bool = false) {
            let status = toProcessGroup ? killpg(processIdentifier, signal) : kill(processIdentifier, signal)
            precondition(status == 0, "could not signal \(processIdentifier): errno \(errno)")
        }

        func finish() async throws -> Result {
            await exited.value
            let exitCode = process.terminationReason == .uncaughtSignal ? 128 + process.terminationStatus : process.terminationStatus
            return try harness.result(exitCode: exitCode)
        }

        func stderrSoFar() throws -> String {
            String(decoding: try Data(contentsOf: harness.stderrFile), as: UTF8.self)
        }
    }

    /// Runs with a complete config pointing at the sandbox, tracing and call logging on; `environment` entries override it
    /// and the keys in `unset` are left out.
    /// `directory` is the working directory, the host root unless given.
    func run(
        _ arguments: [String], environment overrides: [String: String] = [:], unset: [String] = [], in directory: URL? = nil
    ) async throws -> Result {
        try await start(arguments, environment: overrides, unset: unset, in: directory).finish()
    }

    /// Starts the binary like `run` does, in a process group of its own, and returns while it runs.
    func start(
        _ arguments: [String], environment overrides: [String: String] = [:], unset: [String] = [], in directory: URL? = nil
    ) throws -> Running {
        try? fileManager.removeItem(at: callsFile)
        try? fileManager.removeItem(at: traceFile)

        var environment = ProcessInfo.processInfo.environment.filter {
            !$0.key.hasPrefix("E2E_") && !$0.key.hasPrefix("FAKE_")
        }
        environment["PATH"] = "\(Self.fixturesDirectory.path):\(environment["PATH"] ?? "")"
        if includeDefaultWorkerLogin {
            environment["E2E_SSH_HOST"] = "vm.local"
            environment["E2E_SSH_USER"] = "runner"
        }
        environment["HOME"] = home.path
        environment["E2E_HOST_ROOT"] = hostRoot.path
        environment["E2E_WORKER_ROOT"] = "/worker/work"
        environment["E2E_WORKER_OUT"] = "/worker/work/out"
        environment["E2E_HOST_OUT"] = sandbox.appendingPathComponent("host-out").path
        environment["E2E_TRACE_FILE"] = traceFile.path
        environment["FAKE_CALLS_FILE"] = callsFile.path
        environment["FAKE_LOCK_BASE"] = sandbox.path
        environment.merge(overrides) { _, override in override }
        for key in unset {
            environment[key] = nil
        }

        fileManager.createFile(atPath: stdoutFile.path, contents: nil)
        fileManager.createFile(atPath: stderrFile.path, contents: nil)
        let process = Process()
        process.executableURL = try Self.binaryURL()
        process.arguments = arguments
        process.environment = environment
        process.currentDirectoryURL = directory ?? hostRoot
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = try FileHandle(forWritingTo: stdoutFile)
        process.standardError = try FileHandle(forWritingTo: stderrFile)
        let (exitedStream, exitedContinuation) = AsyncStream<Void>.makeStream()
        process.terminationHandler = { _ in exitedContinuation.finish() }
        try process.run()
        let exited = Task { for await _ in exitedStream {} }
        return Running(process: process, exited: exited, harness: self)
    }

    /// Every `E2E_*` key that `run` sets, to pass as `unset` when a test's config files are to supply them.
    static let defaultKeys = [
        "E2E_SSH_HOST", "E2E_SSH_USER", "E2E_HOST_ROOT", "E2E_WORKER_ROOT", "E2E_WORKER_OUT", "E2E_HOST_OUT", "E2E_TRACE_FILE",
    ]

    /// The project file line that keeps commands from printing the notice about the project's usages.
    static let currentUsages = "E2E_VERSION=\(Version.current)\n"

    /// Writes `content` to `path` in the host root, or below `HOME` when `path` starts with `~/`, creating its folder.
    func write(_ content: String, to path: String) throws {
        let file = path.hasPrefix("~/") ? home.appendingPathComponent(String(path.dropFirst(2))) : hostRoot.appendingPathComponent(path)
        try fileManager.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try content.write(to: file, atomically: true, encoding: .utf8)
    }

    /// Git's stdout for `arguments` in the host root, without the developer's Git config; throws when Git fails.
    @discardableResult
    func git(_ arguments: [String]) throws -> String {
        let process = Process()
        let output = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        process.arguments = ["-c", "user.name=Test", "-c", "user.email=test@example.com"] + arguments
        process.currentDirectoryURL = hostRoot
        process.environment = ["HOME": home.path, "GIT_CONFIG_NOSYSTEM": "1"]
        process.standardOutput = output
        try process.run()
        let text = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { throw HarnessError.gitFailed(arguments, process.terminationStatus) }
        return text
    }

    /// The host root as the binary sees it as its working directory, with symlinks resolved.
    func workingDirectory() throws -> String {
        guard let resolved = realpath(hostRoot.path, nil) else { throw CocoaError(.fileNoSuchFile) }
        defer { free(resolved) }
        return String(cString: resolved)
    }

    /// The fake calls logged so far, while the binary may still run.
    func fakeCallsSoFar() throws -> [FakeCall] {
        try parseJSONL(at: callsFile)
    }

    fileprivate func result(exitCode: Int32) throws -> Result {
        Result(
            exitCode: exitCode,
            stdout: try String(contentsOf: stdoutFile, encoding: .utf8),
            stderr: try String(contentsOf: stderrFile, encoding: .utf8),
            fakeCalls: try parseJSONL(at: callsFile),
            traceEvents: try parseJSONL(at: traceFile)
        )
    }

    /// Whether `pid` names a live process; a zombie waiting for its parent counts as ended.
    static func isRunning(_ pid: pid_t) -> Bool {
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

    private var callsFile: URL { sandbox.appendingPathComponent("fake-calls.jsonl") }
    private var traceFile: URL { sandbox.appendingPathComponent("trace.jsonl") }
    var stdoutFile: URL { sandbox.appendingPathComponent("stdout") }
    private var stderrFile: URL { sandbox.appendingPathComponent("stderr") }

    private static let repoRoot = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .deletingLastPathComponent()

    static let fixturesDirectory = repoRoot
        .appendingPathComponent("Tests/E2EIntegrationTests/Fixtures/fake-bin", isDirectory: true)

    private static func binaryURL() throws -> URL {
        let fileManager = FileManager.default
        if let overridePath = ProcessInfo.processInfo.environment["E2E_TEST_BINARY"], !overridePath.isEmpty {
            guard fileManager.isExecutableFile(atPath: overridePath) else {
                throw HarnessError.binaryNotExecutable(overridePath)
            }
            return URL(fileURLWithPath: overridePath)
        }

        let productsDirectory = Bundle(for: EndToEndHarness.self).bundleURL.deletingLastPathComponent()
        let binary = productsDirectory.appendingPathComponent("e2e")
        guard fileManager.isExecutableFile(atPath: binary.path) else {
            throw HarnessError.binaryNotFound(productsDirectory.path)
        }
        return binary
    }

    private func parseJSONL<T: Decodable>(at url: URL) throws -> [T] {
        guard fileManager.fileExists(atPath: url.path) else {
            return []
        }
        let content = try String(contentsOf: url, encoding: .utf8)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = TraceEvent.dateDecodingStrategy
        return try content
            .split(whereSeparator: \.isNewline)
            .map { try decoder.decode(T.self, from: Data($0.utf8)) }
    }

    enum HarnessError: Error {
        case binaryNotFound(String)
        case gitFailed([String], Int32)
        case binaryNotExecutable(String)
    }
}
