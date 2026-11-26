import Foundation
import Subprocess
@testable import e2e

#if canImport(System)
import System
#else
import SystemPackage
#endif

struct EndToEndHarness {
    struct FakeCall: Codable, Equatable {
        let tool: String
        let phase: String
        let argv: [String]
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
    }

    private let fileManager = FileManager.default

    func run(
        guestCommand: [String],
        noClearOut: Bool = false,
        failPhase: String? = nil,
        failCode: Int32? = nil
    ) async throws -> Result {
        let repoRoot = try repoRootURL()
        let binaryURL = try binaryURL(repoRoot: repoRoot)

        let sandbox = fileManager.temporaryDirectory
            .appendingPathComponent("e2e-harness-\(UUID().uuidString)", isDirectory: true)
        try fileManager.createDirectory(at: sandbox, withIntermediateDirectories: true)
        defer { try? fileManager.removeItem(at: sandbox) }

        let hostRoot = sandbox.appendingPathComponent("host-root", isDirectory: true)
        let hostOut = sandbox.appendingPathComponent("host-out", isDirectory: true)
        let fakeBin = sandbox.appendingPathComponent("fake-bin", isDirectory: true)
        let callsFile = sandbox.appendingPathComponent("fake-calls.jsonl")
        let traceFile = sandbox.appendingPathComponent("trace.jsonl")
        try fileManager.createDirectory(at: hostRoot, withIntermediateDirectories: true)
        try fileManager.createDirectory(at: hostOut, withIntermediateDirectories: true)
        try fileManager.createDirectory(at: fakeBin, withIntermediateDirectories: true)

        try installFixtureScripts(repoRoot: repoRoot, destination: fakeBin)

        var args = ["exec"]
        if noClearOut {
            args.append("--no-clear-out")
        }
        args.append("--")
        args.append(contentsOf: guestCommand)

        var env: [Environment.Key: String] = ProcessInfo.processInfo.environment.reduce(into: [:]) { partialResult, item in
            partialResult[Environment.Key(stringLiteral: item.key)] = item.value
        }
        env["PATH"] = "\(fakeBin.path):\(env["PATH"] ?? "")"
        env["E2E_SSH_HOST"] = "vm.local"
        env["E2E_SSH_USER"] = "runner"
        env["E2E_HOST_ROOT"] = hostRoot.path
        env["E2E_GUEST_ROOT"] = "/guest/work"
        env["E2E_GUEST_OUT"] = "/guest/work/out"
        env["E2E_HOST_OUT"] = hostOut.path
        env["E2E_TRACE_FILE"] = traceFile.path
        env["FAKE_CALLS_FILE"] = callsFile.path
        if let failPhase {
            env["FAKE_FAIL_PHASE"] = failPhase
        }
        if let failCode {
            env["FAKE_FAIL_CODE"] = String(failCode)
        }

        let runResult = try await Subprocess.run(
            .path(FilePath(binaryURL.path)),
            arguments: Arguments(args),
            environment: .custom(env),
            workingDirectory: FilePath(repoRoot.path),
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

    func normalizeTrace(_ events: [TraceEvent]) -> [NormalizedTraceEvent] {
        events.map {
            NormalizedTraceEvent(
                kind: $0.kind.rawValue,
                phase: $0.phase,
                exitCode: $0.exitCode,
                note: $0.note
            )
        }
    }

    private func repoRootURL() throws -> URL {
        var url = URL(fileURLWithPath: #filePath)
        for _ in 0..<3 {
            url.deleteLastPathComponent()
        }
        return url
    }

    private func binaryURL(repoRoot: URL) throws -> URL {
        if let overridePath = ProcessInfo.processInfo.environment["E2E_TEST_BINARY"], !overridePath.isEmpty {
            let overrideURL = URL(fileURLWithPath: overridePath)
            guard fileManager.isExecutableFile(atPath: overrideURL.path) else {
                throw HarnessError.binaryNotExecutable(overrideURL.path)
            }
            return overrideURL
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

    private func installFixtureScripts(repoRoot: URL, destination: URL) throws {
        let fixtures = ["ssh", "rsync", "xcodebuild"]
        for name in fixtures {
            let source = repoRoot
                .appendingPathComponent("Tests", isDirectory: true)
                .appendingPathComponent("E2EIntegrationTests", isDirectory: true)
                .appendingPathComponent("Fixtures", isDirectory: true)
                .appendingPathComponent("fake-bin", isDirectory: true)
                .appendingPathComponent(name)
            let target = destination.appendingPathComponent(name)
            if fileManager.fileExists(atPath: target.path) {
                try fileManager.removeItem(at: target)
            }
            try fileManager.copyItem(at: source, to: target)
            try fileManager.setAttributes([.posixPermissions: 0o755], ofItemAtPath: target.path)
        }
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
            .filter { !$0.isEmpty }
            .map { line in
                try decoder.decode(T.self, from: Data(line.utf8))
            }
    }

    enum HarnessError: Error {
        case binaryNotFound(String)
        case binaryNotExecutable(String)
    }
}
