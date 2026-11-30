import Foundation
import Testing
@testable import e2e

@Suite("Doctor Command")
struct DoctorCommandSuite {
    @Test(arguments: [
        (ConfigLoaderError.missingRequiredKey(.sshHost), "    hint: set E2E_SSH_HOST in env or --env-file and rerun `e2e doctor`"),
        (.invalidInteger(key: .sshPort, value: "ssh"), "    hint: set E2E_SSH_PORT to a valid integer (current: 'ssh') and rerun `e2e doctor`"),
        (.outOfRange(key: .sshPort, value: "70000", allowed: 1...65535),
         "    hint: set E2E_SSH_PORT to an integer from 1 to 65535 (current: '70000') and rerun `e2e doctor`"),
        (.outOfRange(key: .connectTimeout, value: "0", allowed: 1...Int.max),
         "    hint: set E2E_CONNECT_TIMEOUT to an integer of at least 1 (current: '0') and rerun `e2e doctor`"),
        (.invalidLockName(value: "my vm"),
         "    hint: set E2E_LOCK_NAME to one or more ASCII letters, digits, '.', '_' or '-' (current: 'my vm') and rerun `e2e doctor`"),
    ])
    func `a config load failure names the key, its value and what it must be`(error: ConfigLoaderError, hint: String) {
        var lines: [String] = []
        DoctorCommand.reportConfigLoadFailure(error, statusWriter: { lines.append($0) })

        #expect(lines == ["[ ] config loaded", hint])
    }

    @Test
    func `failing checks return one with targeted hints`() async throws {
        var lines: [String] = []

        let exitCode = await DoctorCommand.run(
            config: try loadedConfig(),
            environment: ["PATH": "/fake/bin"],
            toolLookup: { tool, _ in tool != "xcodebuild" },
            exitRunner: { _ in 0 },
            outputRunner: { command in
                if command == ["rsync", "--mkpath", "--version"] {
                    return ProcessRunner.CapturedResult(exitCode: 1, stdout: "", stderr: "unknown option")
                }
                if command == ["xcodebuild", "-version"] {
                    return ProcessRunner.CapturedResult(exitCode: 0, stdout: "Xcode 16.2\n", stderr: "")
                }
                if command.last == "xcodebuild -version" {
                    return ProcessRunner.CapturedResult(exitCode: 0, stdout: "Xcode 16.3\n", stderr: "")
                }
                if command.last == "mise --version" {
                    return ProcessRunner.CapturedResult(exitCode: 1, stdout: "", stderr: "not found")
                }
                return ProcessRunner.CapturedResult(exitCode: 0, stdout: "ok\n", stderr: "")
            },
            statusWriter: { lines.append($0) }
        )

        #expect(exitCode == 1)
        #expect(lines.contains("[ ] host tool missing: xcodebuild"))
        #expect(lines.contains("[ ] host rsync does not support --mkpath"))
        #expect(lines.contains("[ ] worker tool reachable: mise"))
        #expect(lines.contains("[ ] host/worker xcodebuild -version parity"))
    }
}
