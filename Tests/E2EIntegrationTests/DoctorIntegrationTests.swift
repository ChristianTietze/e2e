import Testing

@Suite("Doctor End-to-End")
struct DoctorIntegrationTests {
    private let e2e: EndToEndHarness

    init() throws {
        e2e = try EndToEndHarness()
    }

    @Test
    func `doctor passes every check against a healthy worker`() async throws {
        let result = try await e2e.run(["doctor"])

        #expect(result.exitCode == 0)
        #expect(result.stderr == """
            [x] config loaded
            [x] host tool present: ssh
            [x] host tool present: rsync
            [x] host tool present: xcodebuild
            [x] host rsync supports --mkpath
            [x] ssh reaches the worker
            [x] worker tool reachable: rsync
            [x] worker tool reachable: xcodebuild
            [x] worker tool reachable: mise
            [x] worker bash: /bin/bash 3.2.57(1)-release
            [x] host/worker xcodebuild -version parity
            [x] worker disk space: 400 GB free of 500 GB
            [x] worker desktop ready for UI tests

            """)
    }

    @Test
    func `doctor names desktop problems with their hints and still passes`() async throws {
        let result = try await e2e.run(["doctor"], environment: [
            "FAKE_WORKER_DESKTOP": #"[{"problem": "The worker's screen is locked", "hint": "unlock it", "stopsSessions": true}]"#
        ])

        #expect(result.exitCode == 0)
        #expect(result.stderr.hasSuffix("[!] The worker's screen is locked\n    hint: unlock it\n"))
    }

    @Test
    func `doctor passes when the worker gives no answer about its desktop`() async throws {
        let result = try await e2e.run(["doctor"], environment: ["FAKE_WORKER_DESKTOP": "xcode-select: note: no developer tools"])

        #expect(result.exitCode == 0)
        #expect(result.stderr.hasSuffix("[-] worker desktop (unknown: no answer from python3 on the worker)\n"))
    }

    @Test
    func `doctor reports a config load failure and checks nothing else`() async throws {
        let result = try await e2e.run(["doctor"], environment: ["E2E_SSH_HOST": ""])

        #expect(result.exitCode == 1)
        #expect(result.stderr == """
            [ ] config loaded
                hint: set E2E_SSH_HOST in \(e2e.home.path)/.config/e2e/worker.env, the environment or --env-file and rerun `e2e doctor`

            """)
        #expect(result.phases == [])
    }

    @Test
    func `doctor fails when worker xcode version mismatches`() async throws {
        let result = try await e2e.run(["doctor"], environment: [
            "FAKE_WORKER_XCODE_VERSION": "Xcode 16.3\nBuild version 16D111"
        ])

        #expect(result.exitCode == 1)
        #expect(result.stderr.contains("[ ] host/worker xcodebuild -version parity"))
        #expect(result.stderr.contains("align host and worker Xcode versions"))
    }

    @Test
    func `doctor skips worker checks when ssh is unreachable`() async throws {
        let result = try await e2e.run(["doctor"], environment: [
            "FAKE_FAIL_PHASE": "preflight",
            "FAKE_FAIL_CODE": "255",
        ])

        #expect(result.exitCode == 1)
        #expect(result.stderr.contains("[ ] ssh reaches the worker"))
        #expect(result.stderr.contains("[-] worker tool reachable: rsync (skipped: no SSH connection)"))
        #expect(result.stderr.contains("[-] worker tool reachable: xcodebuild (skipped: no SSH connection)"))
        #expect(result.stderr.contains("[-] worker tool reachable: mise (skipped: no SSH connection)"))
        #expect(result.stderr.contains("[-] host/worker xcodebuild -version parity (skipped: no SSH connection)"))
        #expect(result.stderr.contains("[-] worker bash (skipped: no SSH connection)"))
        #expect(result.stderr.contains("[-] worker desktop (skipped: no SSH connection)"))
        #expect(!result.stderr.contains("on the worker"))
    }
}
