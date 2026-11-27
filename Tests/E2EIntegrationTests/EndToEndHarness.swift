import Foundation
import Subprocess
@testable import e2e

#if canImport(System)
import System
#else
import SystemPackage
#endif

/// Runs the compiled `e2e` binary in a fresh sandbox, with the fixture `ssh`, `rsync` and `xcodebuild` first on `PATH`.
///
/// The sandbox is the working directory and `E2E_HOST_ROOT`; it is deleted when the harness is released.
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

        var normalizedTrace: [NormalizedTraceEvent] {
            traceEvents.map {
                NormalizedTraceEvent(kind: $0.kind.rawValue, phase: $0.phase?.rawValue, exitCode: $0.exitCode, note: $0.note?.wireValue)
            }
        }
    }

    let hostRoot: URL
    private let sandbox: URL
    private let fileManager = FileManager.default

    init() throws {
        sandbox = fileManager.temporaryDirectory
            .appendingPathComponent("e2e-harness-\(UUID().uuidString)", isDirectory: true)
            .resolvingSymlinksInPath()
        hostRoot = sandbox.appendingPathComponent("host-root", isDirectory: true)
        try fileManager.createDirectory(at: hostRoot, withIntermediateDirectories: true)
    }

    deinit {
        try? fileManager.removeItem(at: sandbox)
    }

    /// Runs with a complete config pointing at the sandbox, tracing and call logging on; `environment` entries override it.
    func run(_ arguments: [String], environment overrides: [String: String] = [:]) async throws -> Result {
        let callsFile = sandbox.appendingPathComponent("fake-calls.jsonl")
        let traceFile = sandbox.appendingPathComponent("trace.jsonl")
        try? fileManager.removeItem(at: callsFile)
        try? fileManager.removeItem(at: traceFile)

        var environment = ProcessInfo.processInfo.environment.filter {
            !$0.key.hasPrefix("E2E_") && !$0.key.hasPrefix("FAKE_")
        }
        environment["PATH"] = "\(Self.fixturesDirectory.path):\(environment["PATH"] ?? "")"
        environment["E2E_SSH_HOST"] = "vm.local"
        environment["E2E_SSH_USER"] = "runner"
        environment["E2E_HOST_ROOT"] = hostRoot.path
        environment["E2E_WORKER_ROOT"] = "/worker/work"
        environment["E2E_WORKER_OUT"] = "/worker/work/out"
        environment["E2E_HOST_OUT"] = sandbox.appendingPathComponent("host-out").path
        environment["E2E_TRACE_FILE"] = traceFile.path
        environment["FAKE_CALLS_FILE"] = callsFile.path
        environment["FAKE_LOCK_BASE"] = sandbox.path
        environment.merge(overrides) { _, override in override }

        let runResult = try await Subprocess.run(
            .path(FilePath(try Self.binaryURL().path)),
            arguments: Arguments(arguments),
            environment: .custom(Dictionary(uniqueKeysWithValues: environment.map {
                (Environment.Key(stringLiteral: $0.key), $0.value)
            })),
            workingDirectory: FilePath(hostRoot.path),
            input: .none,
            output: .string(limit: 4 * 1024 * 1024),
            error: .string(limit: 4 * 1024 * 1024)
        )

        let exitCode: Int32
        switch runResult.terminationStatus {
        case .exited(let code):
            exitCode = Int32(code)
        case .unhandledException(let code):
            exitCode = Int32(code)
        }

        return Result(
            exitCode: exitCode,
            stdout: runResult.standardOutput ?? "",
            stderr: runResult.standardError ?? "",
            fakeCalls: try parseJSONL(at: callsFile),
            traceEvents: try parseJSONL(at: traceFile)
        )
    }

    private static let repoRoot = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .deletingLastPathComponent()

    private static let fixturesDirectory = repoRoot
        .appendingPathComponent("Tests/E2EIntegrationTests/Fixtures/fake-bin", isDirectory: true)

    private static func binaryURL() throws -> URL {
        let fileManager = FileManager.default
        if let overridePath = ProcessInfo.processInfo.environment["E2E_TEST_BINARY"], !overridePath.isEmpty {
            guard fileManager.isExecutableFile(atPath: overridePath) else {
                throw HarnessError.binaryNotExecutable(overridePath)
            }
            return URL(fileURLWithPath: overridePath)
        }

        let buildDir = repoRoot.appendingPathComponent(".build", isDirectory: true)
        let direct = buildDir.appendingPathComponent("debug/e2e")
        if fileManager.isExecutableFile(atPath: direct.path) {
            return direct
        }

        let entries = try fileManager.contentsOfDirectory(at: buildDir, includingPropertiesForKeys: nil)
        for entry in entries.sorted(by: { $0.path < $1.path }) {
            let candidate = entry.appendingPathComponent("debug/e2e")
            if fileManager.isExecutableFile(atPath: candidate.path) {
                return candidate
            }
        }

        throw HarnessError.binaryNotFound(buildDir.path)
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
        case binaryNotExecutable(String)
    }
}
