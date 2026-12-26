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

    @Test(arguments: [".", "sub"])
    func `e2e/local.env wins over the project file, from any subdirectory`(directory: String) async throws {
        try e2e.write("E2E_CONNECT_TIMEOUT=12\n", to: "e2e/project.env")
        try e2e.write("E2E_CONNECT_TIMEOUT=13\n", to: "e2e/local.env")

        let result = try await run(["config", "E2E_CONNECT_TIMEOUT"], in: directory)

        #expect(result.stdout == "13 (from \(try e2e.workingDirectory())/e2e/local.env)\n")
        #expect(result.stderr == "")
    }

    @Test
    func `a file named with -e is read instead of e2e/local.env`() async throws {
        try e2e.write("E2E_CONNECT_TIMEOUT=13\n", to: "e2e/local.env")
        try e2e.write("E2E_SSH_PORT=2222\n", to: "other.env")

        let result = try await run(["config", "-e", "other.env", "E2E_CONNECT_TIMEOUT"])

        #expect(result.stdout == "5 (default)\n")
    }

    @Test
    func `config set writes a project's e2e/local.env from a subdirectory`() async throws {
        try e2e.write("", to: "e2e/project.env")

        let result = try await run(["config", "set", "E2E_LOCK_WAIT", "60"], in: "sub")

        #expect(result.exitCode == 0)
        #expect(try String(contentsOf: e2e.hostRoot.appendingPathComponent("e2e/local.env"), encoding: .utf8) == "E2E_LOCK_WAIT=60\n")
    }

    @Test(arguments: [
        ("e2e/project.env", "E2E_SSH_HOST", "'E2E_SSH_HOST' belongs in ~/.config/e2e/worker.env, not in the committed project file"),
        ("e2e/project.env", "E2E_VERSION", "'E2E_VERSION' records a check of the project's usages; edit it in e2e/project.env after one"),
        ("other.env", "E2E_VERSION", "'E2E_VERSION' records a check of the project's usages; edit it in e2e/project.env after one"),
    ])
    func `config set refuses a key whose place is another file`(file: String, key: String, message: String) async throws {
        let result = try await run(["config", "set", "-e", file, key, "1.0.0"])

        #expect(result.exitCode == 1)
        #expect(result.stderr == "error: \(message) (target: \(file))\n")
        #expect(!FileManager.default.fileExists(atPath: e2e.hostRoot.appendingPathComponent(file).path))
    }
}

@Suite("Old env file End-to-End")
struct OldEnvFileEndToEndTests {
    private let e2e: EndToEndHarness
    private static let content = """
        E2E_SSH_HOST=file.local
        E2E_SSH_USER=filer
        E2E_HOST_ROOT=.
        E2E_WORKER_ROOT=/worker/project
        E2E_HOST_OUT=./out
        """
    private static let moved = "[e2e] .e2e.env is still read, but its places are new: move the project's keys to e2e/project.env, "
        + "this clone's overrides to e2e/local.env and the ssh keys to ~/.config/e2e/worker.env\n"

    init() throws {
        e2e = try EndToEndHarness()
        try e2e.write(Self.content, to: ".e2e.env")
    }

    @Test
    func `a project with only .e2e.env resolves as before, with one line that names the new files`() async throws {
        let result = try await e2e.run(["config"], unset: EndToEndHarness.defaultKeys)

        let directory = try e2e.workingDirectory()
        #expect(result.exitCode == 0)
        #expect(result.stderr == Self.moved)
        for line in [
            "E2E_SSH_HOST=file.local (from .e2e.env)\n",
            "E2E_HOST_ROOT=\(directory) (from .e2e.env)\n",
            "E2E_WORKER_OUT=/worker/project/e2e-out (default)\n",
            "E2E_HOST_OUT=\(directory)/out (from .e2e.env)\n",
            "E2E_HISTORY_DIR=\(directory)/e2e-history (default)\n",
        ] {
            #expect(result.stdout.contains(line))
        }
    }

    @Test(arguments: [["exec", "--", "true"], ["exec", "--json", "--", "true"], ["doctor"], ["ui", "status"], ["lock", "status"]])
    func `every command that reads .e2e.env prints the line once and still runs`(arguments: [String]) async throws {
        let result = try await e2e.run(arguments, environment: ["FAKE_EXEC_ON_HOST": "1", "E2E_WORKER_ROOT": e2e.hostRoot.path])

        #expect(result.exitCode == 0)
        #expect(result.stderr.components(separatedBy: Self.moved).count == 2)
        #expect(!result.stdout.contains(".e2e.env"))
    }

    @Test
    func `with e2e/local.env too, only that is read and the line says so`() async throws {
        try e2e.write("E2E_SSH_HOST=local.local\nE2E_SSH_USER=filer\n", to: "e2e/local.env")

        let result = try await e2e.run(["config"], unset: EndToEndHarness.defaultKeys)

        #expect(result.stderr == "[e2e] .e2e.env is not read, because e2e/local.env exists; move what you still need and delete .e2e.env\n")
        #expect(result.stdout.contains("E2E_SSH_HOST=local.local (from e2e/local.env)\n"))
        #expect(result.stdout.contains("E2E_WORKER_ROOT= (not set)\n"))
    }

    @Test
    func `-e reads its file without a line about .e2e.env`() async throws {
        try e2e.write("", to: "other.env")

        let result = try await e2e.run(["config", "-e", "other.env"])

        #expect(result.stderr == "")
    }

    @Test
    func `a project that has a project file but no local file still reads .e2e.env, from a subdirectory too`() async throws {
        try e2e.write("", to: "e2e/project.env")
        try e2e.write("", to: "sub/file")

        let result = try await e2e.run(
            ["config", "E2E_SSH_HOST"], unset: EndToEndHarness.defaultKeys, in: e2e.hostRoot.appendingPathComponent("sub")
        )

        let directory = try e2e.workingDirectory()
        #expect(result.stdout == "file.local (from \(directory)/.e2e.env)\n")
        #expect(result.stderr.hasPrefix("[e2e] \(directory)/.e2e.env is still read"))
    }

    @Test
    func `config set updates .e2e.env while that is the file read`() async throws {
        let result = try await e2e.run(["config", "set", "E2E_SSH_HOST", "new.local"])

        #expect(result.exitCode == 0)
        #expect(try String(contentsOf: e2e.hostRoot.appendingPathComponent(".e2e.env"), encoding: .utf8).hasPrefix("E2E_SSH_HOST=new.local\n"))
        #expect(!FileManager.default.fileExists(atPath: e2e.hostRoot.appendingPathComponent("e2e/local.env").path))
    }
}
