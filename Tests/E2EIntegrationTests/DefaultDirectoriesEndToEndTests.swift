import Foundation
import Testing

@Suite("Default directories End-to-End")
struct DefaultDirectoriesEndToEndTests {
    private let e2e: EndToEndHarness

    init() throws {
        e2e = try EndToEndHarness()
    }

    @Test
    func `without host root and host out, config shows the working directory and its e2e-out as defaults`() async throws {
        let unset = ["E2E_HOST_ROOT", "E2E_HOST_OUT"]

        let hostRoot = try await e2e.run(["config", "E2E_HOST_ROOT"], unset: unset)
        let hostOut = try await e2e.run(["config", "E2E_HOST_OUT"], unset: unset)

        let directory = try e2e.workingDirectory()
        #expect(hostRoot.stdout == "\(directory) (default)\n")
        #expect(hostOut.stdout == "\(directory)/e2e-out (default)\n")
    }

    private static let optional = ["E2E_HOST_ROOT", "E2E_HOST_OUT", "E2E_WORKER_OUT"]
    private static let noWorkerRoot = optional + ["E2E_WORKER_ROOT"]

    @Test
    func `the ssh keys and a worker root are enough for a run through every phase`() async throws {
        let result = try await e2e.run(["exec", "--", "true"], unset: Self.optional)

        #expect(result.exitCode == 0)
        #expect(result.phases == ["preflight", "lock", "sync", "clear", "execute", "pull"])
        let directory = try e2e.workingDirectory()
        #expect(result.fakeCalls[2].argv.suffix(2) == ["\(directory)/", "runner@vm.local:/worker/work/"])
        #expect(result.fakeCalls[5].argv.suffix(2) == ["runner@vm.local:/worker/work/e2e-out/", "\(directory)/e2e-out/"])
    }

    @Test(arguments: [("/worker/work", "/worker/work/e2e-out"), ("/worker/work/", "/worker/work/e2e-out"), ("work", "work/e2e-out")])
    func `worker out defaults to e2e-out in the worker root`(workerRoot: String, workerOut: String) async throws {
        let result = try await e2e.run(["config", "E2E_WORKER_OUT"], environment: ["E2E_WORKER_ROOT": workerRoot], unset: Self.optional)

        #expect(result.exitCode == 0)
        #expect(result.stdout == "\(workerOut) (default)\n")
    }

    @Test(arguments: [
        ("", ["E2E_HOST_OUT": "kept/out"], ["exec", "--no-clear-out", "--", "true"], "e2e-out"),
        ("", ["E2E_HOST_OUT": "kept/out"], ["provision", "--script", "setup.sh"], "e2e-out"),
        ("/", ["E2E_HOST_OUT": "kept/out", "E2E_RSYNC_OPTS": "-a --delete --exclude=!"], ["exec", "--no-clear-out", "--", "true"], "e2e-out"),
        ("", ["E2E_WORKER_OUT": "<root>/./build//out/"], ["exec", "--no-clear-out", "--", "true"], "build/out"),
        ("", ["E2E_WORKER_OUT": "<root>/out[1]"], ["exec", "--no-clear-out", "--", "true"], "out[1]"),
    ])
    func `sync keeps worker out when it lies inside the worker root, and deletes other files only the worker has`(
        rootSuffix: String, environment: [String: String], arguments: [String], workerOut: String
    ) async throws {
        let root = e2e.home.appendingPathComponent("worker").path + rootSuffix
        try e2e.write("true\n", to: "setup.sh")
        try e2e.write("", to: "~/worker/\(workerOut)/kept")
        try e2e.write("", to: "~/worker/sub/\(workerOut)/stale")
        let environment = environment.mapValues { $0.replacingOccurrences(of: "<root>", with: root) }

        let result = try await e2e.run(
            arguments, environment: ["FAKE_SYNC_ON_HOST": "1", "E2E_WORKER_ROOT": root].merging(environment) { $1 },
            unset: ["E2E_HOST_OUT", "E2E_WORKER_OUT"].filter { environment[$0] == nil }
        )

        #expect(result.exitCode == 0)
        #expect(FileManager.default.fileExists(atPath: "\(root)/setup.sh"))
        #expect(FileManager.default.fileExists(atPath: "\(root)/\(workerOut)/kept"))
        #expect(!FileManager.default.fileExists(atPath: "\(root)/sub"))
    }

    @Test(arguments: [["exec", "--no-clear-out", "--", "true"], ["provision", "--script", "setup.sh"]])
    func `sync keeps the worker out directory when host out is a symlink at the same path`(arguments: [String]) async throws {
        let root = e2e.home.appendingPathComponent("worker").path
        try e2e.write("true\n", to: "setup.sh")
        try e2e.write("", to: "~/worker/e2e-out/kept")
        try e2e.write("", to: "~/volume/pulled")
        try FileManager.default.createSymbolicLink(
            at: e2e.hostRoot.appendingPathComponent("e2e-out"), withDestinationURL: e2e.home.appendingPathComponent("volume")
        )

        let result = try await e2e.run(
            arguments, environment: ["FAKE_SYNC_ON_HOST": "1", "E2E_WORKER_ROOT": root], unset: ["E2E_HOST_OUT", "E2E_WORKER_OUT"]
        )

        #expect(result.exitCode == 0)
        #expect(try FileManager.default.contentsOfDirectory(atPath: "\(root)/e2e-out") == ["kept"])
    }

    @Test
    func `sync keeps worker out when it is a symlink on the worker`() async throws {
        let root = e2e.home.appendingPathComponent("worker").path
        let disk = e2e.home.appendingPathComponent("disk").path
        try e2e.write("", to: "~/worker/stale")
        try e2e.write("", to: "~/disk/kept")
        try FileManager.default.createSymbolicLink(atPath: "\(root)/e2e-out", withDestinationPath: disk)

        let result = try await e2e.run(
            ["exec", "--no-clear-out", "--", "true"],
            environment: ["FAKE_SYNC_ON_HOST": "1", "E2E_WORKER_ROOT": root], unset: ["E2E_HOST_OUT", "E2E_WORKER_OUT"]
        )

        #expect(result.exitCode == 0)
        #expect(!FileManager.default.fileExists(atPath: "\(root)/stale"))
        #expect(try FileManager.default.destinationOfSymbolicLink(atPath: "\(root)/e2e-out") == disk)
    }

    @Test
    func `sync does not copy host out or the history when they are symlinks`() async throws {
        let root = e2e.home.appendingPathComponent("worker").path
        for name in ["pulled", "kept"] {
            try e2e.write("", to: "~/volume/\(name)/file")
            try FileManager.default.createSymbolicLink(
                at: e2e.hostRoot.appendingPathComponent(name), withDestinationURL: e2e.home.appendingPathComponent("volume/\(name)")
            )
        }
        try e2e.write("", to: "source")

        let result = try await e2e.run(
            ["exec", "--", "true"],
            environment: ["FAKE_SYNC_ON_HOST": "1", "E2E_WORKER_ROOT": root, "E2E_HOST_OUT": "pulled", "E2E_HISTORY_DIR": "kept"]
        )

        #expect(result.exitCode == 0)
        #expect(try FileManager.default.contentsOfDirectory(atPath: root) == ["source"])
    }

    @Test(arguments: [nil, "link"])
    func `provision runs a script inside the host root, also when one of the two is spelled through a symlink`(hostRoot: String?) async throws {
        try e2e.write("true\n", to: "e2e/setup.sh")
        let link = e2e.home.appendingPathComponent("link")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: e2e.hostRoot)

        let result = try await e2e.run(
            ["provision", "--script", "e2e/setup.sh"],
            environment: hostRoot == nil ? [:] : ["E2E_HOST_ROOT": link.path], unset: hostRoot == nil ? Self.optional : []
        )

        #expect(result.stderr.contains("[e2e] execute completed"))
        #expect(result.exitCode == 0)
        let execute = try #require(result.fakeCalls.first { $0.phase == "execute" })
        #expect(execute.argv.last?.contains("; 'bash' 'e2e/setup.sh')") == true)
    }

    @Test
    func `without a worker root, config exits zero and shows it and worker out as not set`() async throws {
        let result = try await e2e.run(["config"], unset: Self.noWorkerRoot)

        #expect(result.exitCode == 0)
        #expect(result.stdout.contains("\nE2E_WORKER_ROOT= (not set)\nE2E_WORKER_OUT= (not set)\n"))
        #expect(result.stderr == "")
    }

    @Test
    func `without a worker root, ui and the lock commands reach the worker`() async throws {
        let ui = try await e2e.run(["ui", "status"], unset: Self.noWorkerRoot)
        let status = try await e2e.run(["lock", "status"], unset: Self.noWorkerRoot)
        let hold = try await e2e.run(["lock", "hold", "--", "true"], unset: Self.noWorkerRoot)

        #expect(ui.exitCode == 0)
        #expect(ui.phases == ["ui"])
        #expect(status.exitCode == 0)
        #expect(status.stdout == "screen: free\n")
        #expect(hold.exitCode == 0)
        #expect(hold.stderr.hasSuffix("[e2e] released the screen\n"))
    }

    @Test(arguments: [
        ["exec", "--", "true"],
        ["exec", "--dry-run", "--", "true"],
        ["provision", "--script", "setup.sh"],
    ])
    func `without a worker root, a run fails before connecting and names the key`(arguments: [String]) async throws {
        try "true\n".write(to: e2e.hostRoot.appendingPathComponent("setup.sh"), atomically: true, encoding: .utf8)

        let result = try await e2e.run(arguments, unset: Self.noWorkerRoot)

        #expect(result.exitCode == 1)
        #expect(result.stderr == "error: config: set E2E_WORKER_ROOT in env or --env-file\n")
        #expect(result.fakeCalls == [])
    }

    @Test
    func `without a worker root, a JSON run reports the missing key as a config failure`() async throws {
        let result = try await e2e.run(["exec", "--json", "--", "true"], unset: Self.noWorkerRoot)

        #expect(result.exitCode == 1)
        #expect(result.stdout.contains(#""code":"configFailed""#))
        #expect(result.stdout.contains(#""message":"set E2E_WORKER_ROOT in env or --env-file""#))
        #expect(result.fakeCalls == [])
    }

    @Test
    func `an env file with all six directory and ssh keys resolves to its own values`() async throws {
        try """
        E2E_SSH_HOST=file.local
        E2E_SSH_USER=filer
        E2E_HOST_ROOT=/host/project
        E2E_WORKER_ROOT=/worker/project
        E2E_WORKER_OUT=/elsewhere/out
        E2E_HOST_OUT=/host/out
        """.write(to: e2e.hostRoot.appendingPathComponent("all.env"), atomically: true, encoding: .utf8)

        let result = try await e2e.run(["config", "-e", "all.env"], unset: Self.noWorkerRoot + ["E2E_SSH_HOST", "E2E_SSH_USER"])

        #expect(result.exitCode == 0)
        for line in [
            "E2E_SSH_HOST=file.local", "E2E_SSH_USER=filer", "E2E_HOST_ROOT=/host/project",
            "E2E_WORKER_ROOT=/worker/project", "E2E_WORKER_OUT=/elsewhere/out", "E2E_HOST_OUT=/host/out",
        ] {
            #expect(result.stdout.contains("\(line) (from all.env)\n"))
        }
    }

    @Test
    func `without a worker root, doctor checks the connection and skips the checks for runs`() async throws {
        let result = try await e2e.run(["doctor"], unset: Self.noWorkerRoot)

        #expect(result.exitCode == 0)
        #expect(result.stderr == """
            [x] config loaded
            [x] host tool present: ssh
            [x] host tool present: rsync
            [x] host tool present: xcodebuild
            [x] host rsync supports --mkpath
            [x] ssh reaches the worker
            [-] worker tool reachable: rsync (skipped: E2E_WORKER_ROOT not set)
            [-] worker tool reachable: xcodebuild (skipped: E2E_WORKER_ROOT not set)
            [-] worker tool reachable: mise (skipped: E2E_WORKER_ROOT not set)
            [-] worker bash (skipped: E2E_WORKER_ROOT not set)
            [-] host/worker xcodebuild -version parity (skipped: E2E_WORKER_ROOT not set)
            [-] worker disk space (skipped: E2E_WORKER_ROOT not set)
            [x] worker desktop ready for UI tests

            """)
        #expect(result.fakeCalls.filter { $0.tool == "ssh" }.map(\.phase) == ["preflight", "doctor"])
    }

    @Test
    func `without a worker root, doctor still fails when ssh cannot reach the worker`() async throws {
        let result = try await e2e.run(
            ["doctor"], environment: ["FAKE_FAIL_PHASE": "preflight", "FAKE_FAIL_CODE": "255"], unset: Self.noWorkerRoot
        )

        #expect(result.exitCode == 1)
        #expect(result.stderr.contains("[ ] ssh reaches the worker"))
        #expect(result.stderr.contains("[-] worker tool reachable: rsync (skipped: no SSH connection)"))
    }

    @Test
    func `sync does not copy the folders in the host root that host out and the history lead to`() async throws {
        let root = e2e.home.appendingPathComponent("worker").path
        for (link, folder) in [("pulled", "results"), ("kept", "archive")] {
            try e2e.write("", to: "\(folder)/file")
            try FileManager.default.createSymbolicLink(atPath: e2e.hostRoot.appendingPathComponent(link).path, withDestinationPath: folder)
        }
        try e2e.write("", to: "source")

        let result = try await e2e.run(
            ["exec", "--", "true"],
            environment: ["FAKE_SYNC_ON_HOST": "1", "E2E_WORKER_ROOT": root, "E2E_HOST_OUT": "pulled", "E2E_HISTORY_DIR": "kept"]
        )

        #expect(result.exitCode == 0)
        #expect(try FileManager.default.contentsOfDirectory(atPath: root) == ["source"])
    }
}
