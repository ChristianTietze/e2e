import Foundation
import Subprocess
import Testing
@testable import e2e

#if canImport(System)
import System
#else
import SystemPackage
#endif

@Suite("Doctor End-to-End")
struct DoctorIntegrationTests {
    private let fileManager = FileManager.default

    @Test
    func `doctor success returns zero`() async throws {
        let result = try await runDoctor()

        #expect(result.exitCode == 0)
        #expect(result.stderr.contains("[x] host tool present: ssh"))
        #expect(result.stderr.contains("[x] guest tool reachable: mise"))
        #expect(result.stderr.contains("[x] host/guest xcodebuild -version parity"))
    }

    @Test
    func `doctor fails when guest xcode version mismatches`() async throws {
        let result = try await runDoctor(extraEnv: [
            "FAKE_GUEST_XCODE_VERSION": "Xcode 16.3\nBuild version 16D111"
        ])

        #expect(result.exitCode == 1)
        #expect(result.stderr.contains("[ ] host/guest xcodebuild -version parity"))
        #expect(result.stderr.contains("align host and guest Xcode versions"))
    }

    @Test
    func `doctor skips guest checks when ssh is unreachable`() async throws {
        let result = try await runDoctor(extraEnv: [
            "FAKE_FAIL_PHASE": "preflight",
            "FAKE_FAIL_CODE": "255",
        ])

        #expect(result.exitCode == 1)
        #expect(result.stderr.contains("[ ] ssh connectivity to guest"))
        #expect(result.stderr.contains("[-] guest tool reachable: rsync (skipped: no SSH connection)"))
        #expect(result.stderr.contains("[-] guest tool reachable: xcodebuild (skipped: no SSH connection)"))
        #expect(result.stderr.contains("[-] guest tool reachable: mise (skipped: no SSH connection)"))
        #expect(result.stderr.contains("[-] host/guest xcodebuild -version parity (skipped: no SSH connection)"))
        #expect(!result.stderr.contains("in the guest"))
    }

    private func runDoctor(extraEnv: [String: String] = [:]) async throws -> (exitCode: Int32, stderr: String) {
        let repoRoot = try repoRootURL()
        let binary = try binaryURL(repoRoot: repoRoot)

        let sandbox = fileManager.temporaryDirectory
            .appendingPathComponent("e2e-doctor-harness-\(UUID().uuidString)", isDirectory: true)
        try fileManager.createDirectory(at: sandbox, withIntermediateDirectories: true)
        defer { try? fileManager.removeItem(at: sandbox) }

        let hostRoot = sandbox.appendingPathComponent("host-root", isDirectory: true)
        let hostOut = sandbox.appendingPathComponent("host-out", isDirectory: true)
        let fakeBin = sandbox.appendingPathComponent("fake-bin", isDirectory: true)
        try fileManager.createDirectory(at: hostRoot, withIntermediateDirectories: true)
        try fileManager.createDirectory(at: hostOut, withIntermediateDirectories: true)
        try fileManager.createDirectory(at: fakeBin, withIntermediateDirectories: true)
        try installFixtureScripts(repoRoot: repoRoot, destination: fakeBin)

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
        env["FAKE_HOST_XCODE_VERSION"] = "Xcode 16.2\nBuild version 16C123"
        env["FAKE_GUEST_XCODE_VERSION"] = "Xcode 16.2\nBuild version 16C123"
        for (key, value) in extraEnv {
            env[Environment.Key(stringLiteral: key)] = value
        }

        let runResult = try await Subprocess.run(
            .path(FilePath(binary.path)),
            arguments: Arguments(["doctor"]),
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
        return (exitCode, runResult.standardError ?? "")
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
                throw EndToEndHarness.HarnessError.binaryNotExecutable(overrideURL.path)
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

        throw EndToEndHarness.HarnessError.binaryNotFound(buildDir.path)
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
}
