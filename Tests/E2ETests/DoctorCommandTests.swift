import Foundation
import Testing
@testable import e2e

@Suite("Doctor Command")
struct DoctorCommandSuite {
    private let config = E2EConfig(
        sshHost: "vm.local",
        sshUser: "runner",
        sshPort: 22,
        sshOpts: ["-o", "BatchMode=yes"],
        hostRoot: "/tmp/host",
        guestRoot: "/guest/work",
        guestOut: "/guest/work/out",
        hostOut: "/tmp/out"
    )

    @Test
    func `failing checks return one with targeted hints`() async {
        var lines: [String] = []

        let exitCode = await DoctorCommand.run(
            config: config,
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
        #expect(lines.contains("[ ] guest tool reachable: mise"))
        #expect(lines.contains("[ ] host/guest xcodebuild -version parity"))
    }
}
