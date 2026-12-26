import Foundation
import Testing

@Suite("Project file End-to-End")
struct ProjectFileEndToEndTests {
    private let e2e: EndToEndHarness

    init() throws {
        e2e = try EndToEndHarness()
        try e2e.write("E2E_SSH_HOST=vm.local\nE2E_SSH_USER=runner\n", to: "~/.config/e2e/worker.env")
    }

    /// Runs with the config files and `environment` as the only sources of config.
    private func run(_ arguments: [String], environment: [String: String] = [:], in directory: String = ".") async throws -> EndToEndHarness.Result {
        let folder = e2e.hostRoot.appendingPathComponent(directory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return try await e2e.run(
            arguments, environment: environment, unset: EndToEndHarness.defaultKeys.filter { environment[$0] == nil }, in: folder
        )
    }

    @Test
    func `the project file wins over the worker file`() async throws {
        try e2e.write("E2E_SSH_HOST=vm.local\nE2E_SSH_USER=runner\nE2E_CONNECT_TIMEOUT=11\n", to: "~/.config/e2e/worker.env")
        try e2e.write("E2E_CONNECT_TIMEOUT=12\n", to: "e2e/project.env")

        let result = try await run(["config", "E2E_CONNECT_TIMEOUT"])

        #expect(result.stdout == "12 (from \(try e2e.workingDirectory())/e2e/project.env)\n")
    }

    @Test
    func `a file named with -e wins over the project file, the environment over that, and flags over all`() async throws {
        try e2e.write("E2E_CONNECT_TIMEOUT=12\nE2E_WORKER_ROOT=/w\n", to: "e2e/project.env")
        try e2e.write("E2E_CONNECT_TIMEOUT=13\n", to: "other.env")

        let file = try await run(["exec", "-n", "-e", "other.env", "--", "true"])
        let environment = try await run(["exec", "-n", "-e", "other.env", "--", "true"], environment: ["E2E_CONNECT_TIMEOUT": "14"])
        let flag = try await run(["exec", "-n", "-e", "other.env", "-t", "15", "--", "true"], environment: ["E2E_CONNECT_TIMEOUT": "14"])

        #expect(file.stderr.contains("[preflight] ssh -p 22 -o ConnectTimeout=13 "))
        #expect(environment.stderr.contains("[preflight] ssh -p 22 -o ConnectTimeout=14 "))
        #expect(flag.stderr.contains("[preflight] ssh -p 22 -o ConnectTimeout=15 "))
    }

    @Test(arguments: ["sub/folder", "e2e"])
    func `config prints the same from a subdirectory as from the project directory`(subdirectory: String) async throws {
        try e2e.write("""
            E2E_HOST_ROOT=app
            E2E_WORKER_ROOT=/worker/work
            E2E_HOST_OUT=out
            E2E_TRACE_FILE=trace.jsonl
            """, to: "e2e/project.env")
        try e2e.write("", to: "e2e/excludes.rsync")

        let outside = try await run(["config"])
        let inside = try await run(["config"], in: subdirectory)

        let project = try e2e.workingDirectory()
        #expect(outside.exitCode == 0)
        #expect(inside.stdout == outside.stdout)
        for line in [
            "E2E_HOST_ROOT=\(project)/app (from \(project)/e2e/project.env)\n",
            "E2E_HOST_OUT=\(project)/out (from \(project)/e2e/project.env)\n",
            "E2E_RSYNC_EXCLUDE_FILE=\(project)/e2e/excludes.rsync (default)\n",
            "E2E_TRACE_FILE=\(project)/trace.jsonl (from \(project)/e2e/project.env)\n",
        ] {
            #expect(inside.stdout.contains(line))
        }
    }

    @Test
    func `the nearest project file above the working directory is the project's`() async throws {
        try e2e.write("", to: "e2e/project.env")
        try e2e.write("", to: "inner/e2e/project.env")

        let result = try await run(["config", "E2E_HOST_ROOT"], in: "inner/sub")

        #expect(result.stdout == "\(try e2e.workingDirectory())/inner (default)\n")
    }

    @Test
    func `a file named with -e outside the project leaves the project directory as it is`() async throws {
        try e2e.write("", to: "e2e/project.env")
        try e2e.write("E2E_HOST_OUT=out\n", to: "~/other/shared.env")

        let result = try await run(["config", "-e", "\(e2e.home.path)/other/shared.env", "E2E_HOST_OUT"], in: "sub")

        #expect(result.stdout == "\(try e2e.workingDirectory())/out (from \(e2e.home.path)/other/shared.env)\n")
    }

    @Test
    func `a relative -e path is relative to the current directory`() async throws {
        try e2e.write("", to: "e2e/project.env")
        try e2e.write("E2E_SSH_PORT=2222\n", to: "sub/my.env")

        let result = try await run(["config", "-e", "my.env", "E2E_SSH_PORT"], in: "sub")

        #expect(result.stdout == "2222 (from my.env)\n")
    }

    @Test(arguments: [["exec", "--", "true"], ["config"]])
    func `connection keys in the project file are errors that name the worker file`(arguments: [String]) async throws {
        try e2e.write("E2E_SSH_HOST=vm.local\nE2E_SSH_OPTS=\n", to: "e2e/project.env")

        let result = try await run(arguments)

        let workerFile = "\(e2e.home.path)/.config/e2e/worker.env"
        let projectFile = "\(try e2e.workingDirectory())/e2e/project.env"
        #expect(result.exitCode == 1)
        #expect(result.stderr == """
            error: config: E2E_SSH_HOST belongs in \(workerFile), not in the committed \(projectFile); move it there
            error: config: E2E_SSH_OPTS belongs in \(workerFile), not in the committed \(projectFile); move it there

            """)
        #expect(result.stdout == "")
        #expect(result.fakeCalls == [])
    }

    @Test
    func `E2E_VERSION is read from the project file and from nowhere else`() async throws {
        try e2e.write("E2E_SSH_HOST=vm.local\nE2E_SSH_USER=runner\nE2E_VERSION=0.1.0\n", to: "~/.config/e2e/worker.env")
        try e2e.write("E2E_VERSION=0.2.0\n", to: "other.env")
        let arguments = ["config", "-e", "other.env", "E2E_VERSION"]

        let withoutProject = try await run(arguments, environment: ["E2E_VERSION": "0.3.0"])
        try e2e.write("E2E_VERSION=0.12.0\n", to: "e2e/project.env")
        let withProject = try await run(arguments, environment: ["E2E_VERSION": "0.3.0"])

        #expect(withoutProject.stdout == " (not set)\n")
        #expect(withProject.stdout == "0.12.0 (from \(try e2e.workingDirectory())/e2e/project.env)\n")
    }

    @Test
    func `a retired key in a file that -e names again is reported once`() async throws {
        try e2e.write("E2E_GUEST_OUT=/old\n", to: "e2e/project.env")

        let result = try await run(["config", "-e", "e2e/project.env", "E2E_SSH_HOST"])

        #expect(result.exitCode == 1)
        #expect(result.stderr == "error: config: E2E_GUEST_OUT was renamed to E2E_WORKER_OUT in 0.8; rename it in e2e/project.env\n")
    }

    @Test
    func `a run without a worker root names the project file as the place to set it`() async throws {
        try e2e.write("", to: "e2e/project.env")

        let result = try await run(["exec", "--", "true"])

        #expect(result.exitCode == 1)
        #expect(result.stderr == "error: config: set E2E_WORKER_ROOT in \(try e2e.workingDirectory())/e2e/project.env, the environment or --env-file\n")
    }
}
