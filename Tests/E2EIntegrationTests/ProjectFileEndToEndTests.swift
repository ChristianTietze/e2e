import Foundation
import Testing
@testable import e2e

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
    func `a Git worktree without a project file does not belong to the project of the checkout around it`() async throws {
        try e2e.git(["init", "-q"])
        try e2e.git(["commit", "-q", "--allow-empty", "-m", "Start"])
        try e2e.git(["worktree", "add", "-q", ".claude/worktrees/w"])
        try e2e.write(EndToEndHarness.currentUsages + "E2E_WORKER_ROOT=/worker/outer\n", to: "e2e/project.env")

        for directory in [".claude/worktrees/w", ".claude/worktrees/w/sub"] {
            let exec = try await run(["exec", "--", "true"], in: directory)
            let hostRoot = try await run(["config", "E2E_HOST_ROOT"], in: directory)

            #expect(exec.exitCode == 1)
            #expect(exec.stderr == "error: config: set E2E_WORKER_ROOT in env or --env-file\n")
            #expect(exec.fakeCalls == [])
            #expect(hostRoot.stdout == "\(try e2e.workingDirectory())/\(directory) (default)\n")
        }
    }

    @Test
    func `a subdirectory of a checkout, and a worktree with a project file, find the project of their checkout`() async throws {
        try e2e.git(["init", "-q"])
        try e2e.write("", to: "e2e/project.env")
        try e2e.git(["add", "."])
        try e2e.git(["commit", "-q", "-m", "Start"])
        try e2e.git(["worktree", "add", "-q", ".claude/worktrees/w"])

        for (directory, project) in [("sub/folder", ""), (".claude/worktrees/w/sub", "/.claude/worktrees/w")] {
            let result = try await run(["config", "E2E_HOST_ROOT"], in: directory)

            #expect(result.stdout == "\(try e2e.workingDirectory())\(project) (default)\n")
        }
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
        try e2e.write(EndToEndHarness.currentUsages + "E2E_SSH_HOST=vm.local\nE2E_SSH_PORT=\n", to: "e2e/project.env")

        let result = try await run(arguments)

        let workerFile = "\(e2e.home.path)/.config/e2e/worker.env"
        let projectFile = "\(try e2e.workingDirectory())/e2e/project.env"
        #expect(result.exitCode == 1)
        #expect(result.stderr == """
            error: config: E2E_SSH_HOST belongs in \(workerFile), not in the committed \(projectFile); move it there
            error: config: E2E_SSH_PORT belongs in \(workerFile), not in the committed \(projectFile); move it there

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

    @Test(arguments: [["exec", "--", "true"], ["config"], ["ui", "status"], ["lock", "status"]])
    func `an E2E_VERSION that is not a version is a config error`(arguments: [String]) async throws {
        try e2e.write("E2E_VERSION=0.13\nE2E_WORKER_ROOT=/worker/work\n", to: "e2e/project.env")

        let result = try await run(arguments)

        #expect(result.exitCode == 1)
        #expect(result.stderr == "error: config: set E2E_VERSION in \(try e2e.workingDirectory())/e2e/project.env "
            + "to a release such as \(Version.current) (current: '0.13')\n")
        #expect(result.stdout == "")
        #expect(result.fakeCalls == [])
    }

    @Test
    func `a retired key in a file that -e names again is reported once`() async throws {
        try e2e.write(EndToEndHarness.currentUsages + "E2E_GUEST_OUT=/old\n", to: "e2e/project.env")

        let result = try await run(["config", "-e", "e2e/project.env", "E2E_SSH_HOST"])

        #expect(result.exitCode == 1)
        #expect(result.stderr == "error: config: E2E_GUEST_OUT was renamed to E2E_WORKER_OUT in 0.8; rename it in e2e/project.env\n")
    }

    @Test
    func `a run without a worker root names the project file as the place to set it`() async throws {
        try e2e.write(EndToEndHarness.currentUsages, to: "e2e/project.env")

        let result = try await run(["exec", "--", "true"])

        #expect(result.exitCode == 1)
        #expect(result.stderr == "error: config: set E2E_WORKER_ROOT in \(try e2e.workingDirectory())/e2e/project.env, the environment or --env-file\n")
    }

    @Test(arguments: [".", "sub"])
    func `e2e/local.env wins over the project file, from any subdirectory`(directory: String) async throws {
        try e2e.write(EndToEndHarness.currentUsages + "E2E_CONNECT_TIMEOUT=12\n", to: "e2e/project.env")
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
        ("e2e/project.env", "E2E_VERSION", "'E2E_VERSION' records a check of the project's usages; run `e2e changelog --done` after one"),
        ("other.env", "E2E_VERSION", "'E2E_VERSION' records a check of the project's usages; run `e2e changelog --done` after one"),
    ])
    func `config set refuses a key whose place is another file`(file: String, key: String, message: String) async throws {
        let result = try await run(["config", "set", "-e", file, key, "1.0.0"])

        #expect(result.exitCode == 1)
        #expect(result.stderr == "error: \(message) (target: \(file))\n")
        #expect(!FileManager.default.fileExists(atPath: e2e.hostRoot.appendingPathComponent(file).path))
    }

    @Test(arguments: [["E2E_WORKER_ROOT", "/w"], []])
    func `config set does not start a second project below the project directory`(keyAndValue: [String]) async throws {
        try e2e.write("", to: "e2e/project.env")

        let result = try await run(["config", "set", "-e", "e2e/project.env"] + keyAndValue, in: "sub")

        let project = try e2e.workingDirectory()
        #expect(result.exitCode == 1)
        #expect(result.stderr == "error: \(project)/sub belongs to the project of \(project)/e2e/project.env; run this in \(project), "
            + "or first run `e2e init` in \(project)/sub to make it a project of its own (target: e2e/project.env)\n")
        #expect(!FileManager.default.fileExists(atPath: "\(project)/sub/e2e"))
    }

    @Test
    func `config set updates the project file of a project inside another, and creates one in a checkout inside a project`() async throws {
        try e2e.write("", to: "e2e/project.env")
        try e2e.write("", to: "inner/e2e/project.env")
        try e2e.write("gitdir: elsewhere\n", to: "worktree/.git")

        for directory in ["inner", "worktree"] {
            let result = try await run(["config", "set", "-e", "e2e/project.env", "E2E_WORKER_ROOT", "/w"], in: directory)

            #expect(result.exitCode == 0)
            let file = e2e.hostRoot.appendingPathComponent("\(directory)/e2e/project.env")
            #expect(try String(contentsOf: file, encoding: .utf8) == "E2E_WORKER_ROOT=/w\n")
        }
    }

    @Test
    func `config's help says that the search for the project file ends with the Git checkout`() async throws {
        let result = try await run(["config", "-h"])

        #expect(result.exitCode == 0)
        #expect(result.stderr.contains("""
            directory, the nearest one from here upward in this Git checkout that has
            e2e/project.env.
            """))
    }

    @Test(arguments: [
        ("", "e2e/excludes.rsync"),
        ("+ /e2e/***\n+ /e2e-out/\nskipped\n", "e2e/excludes.rsync"),
        ("+ /e2e/***\nskipped\n", "own.rsync"),
    ])
    func `sync copies the scripts in e2e but never the local file, the history or host out`(patterns: String, excludeFile: String) async throws {
        let worker = e2e.home.appendingPathComponent("worker")
        try e2e.write("E2E_WORKER_ROOT=\(worker.path)\nE2E_RSYNC_EXCLUDE_FILE=\(excludeFile)\n", to: "e2e/project.env")
        try e2e.write(patterns, to: excludeFile)
        for path in ["e2e/run.sh", "e2e/local.env", "e2e/history/runs/r1/a", "e2e-history/runs/r0/a", "e2e-out/a", "e2e/sub/local.env"] {
            try e2e.write("", to: path)
        }
        try e2e.write("kept\n", to: "~/worker/e2e/local.env")

        let result = try await run(["exec", "--", "true"], environment: ["FAKE_SYNC_ON_HOST": "1"], in: "sub")

        #expect(result.exitCode == 0)
        func isOnWorker(_ path: String) -> Bool { FileManager.default.fileExists(atPath: worker.appendingPathComponent(path).path) }
        #expect(isOnWorker("e2e/run.sh"))
        #expect(isOnWorker("e2e/project.env"))
        #expect(isOnWorker("e2e/sub/local.env"))
        #expect(!isOnWorker("e2e/history"))
        #expect(!isOnWorker("e2e-history"))
        #expect(!isOnWorker("e2e-out"))
        #expect(try String(contentsOf: worker.appendingPathComponent("e2e/local.env"), encoding: .utf8) == "kept\n")
    }

    /// Every file sync puts into an empty worker root, sorted, when the project in `folder` holds a script and host-only files.
    private func syncedFiles(from folder: String = ".", environment: [String: String] = [:]) async throws -> [String] {
        let worker = e2e.home.appendingPathComponent("worker")
        for path in ["e2e/run.sh", "e2e/local.env", "e2e/history/runs/r1/a"] {
            try e2e.write("", to: "\(folder)/\(path)")
        }
        try e2e.write("", to: "e2e-history/runs/r0/a")
        let result = try await run(
            ["exec", "--", "true"],
            environment: ["FAKE_SYNC_ON_HOST": "1", "E2E_WORKER_ROOT": worker.path].merging(environment) { $1 }, in: folder
        )
        #expect(result.exitCode == 0)
        return try FileManager.default.subpathsOfDirectory(atPath: worker.path)
            .filter { !worker.appendingPathComponent($0).hasDirectoryPath }.sorted()
    }

    @Test
    func `sync leaves out the host-only files also when a rule in the rsync options clears the ones before it`() async throws {
        try e2e.write("", to: "e2e/project.env")

        let files = try await syncedFiles(environment: ["E2E_RSYNC_OPTS": "-a --exclude=!"])

        #expect(files == ["e2e/project.env", "e2e/run.sh"])
    }

    @Test(arguments: ["!\nfoo\n", "foo\r\n!\r\n+ /e2e/***\r\n"])
    func `a rule in the exclude file that clears the ones before it is an error`(patterns: String) async throws {
        try e2e.write(EndToEndHarness.currentUsages + "E2E_WORKER_ROOT=/w\n", to: "e2e/project.env")
        try e2e.write(patterns, to: "e2e/excludes.rsync")

        let result = try await run(["exec", "--", "true"])

        #expect(result.exitCode == 1)
        #expect(result.stderr == "error: config: remove the pattern '!' from \(try e2e.workingDirectory())/e2e/excludes.rsync: "
            + "it would clear the patterns that keep e2e/local.env and the history off the worker\n")
        #expect(result.fakeCalls == [])
    }

    @Test
    func `a pattern in E2E_RSYNC_EXCLUDES that clears the ones before it is an error`() async throws {
        let result = try await run(["exec", "--", "true"], environment: ["E2E_WORKER_ROOT": "/w", "E2E_RSYNC_EXCLUDES": "foo, !"])

        #expect(result.exitCode == 1)
        #expect(result.stderr == "error: config: remove the pattern '!' from E2E_RSYNC_EXCLUDES: "
            + "it would clear the patterns that keep e2e/local.env and the history off the worker\n")
        #expect(result.fakeCalls == [])
    }

    @Test
    func `sync leaves out e2e/history also without a project file`() async throws {
        let files = try await syncedFiles()

        #expect(files == ["e2e/run.sh"])
    }

    @Test(arguments: ["app[1]", "a*b?", #"back\slash"#, #"back\[1]"#, "\u{dc}bung", "U\u{308}bung"])
    func `sync leaves out the host-only files of a project in a folder with a special name`(folder: String) async throws {
        try e2e.write("E2E_HOST_ROOT=..\n", to: "\(folder)/e2e/project.env")
        try e2e.write("", to: "\(folder)/e2e-out/a")

        let files = try await syncedFiles(from: folder)

        #expect(files == ["\(folder)/e2e/project.env", "\(folder)/e2e/run.sh"])
    }

    @Test
    func `sync leaves out e2e/history also when the history is elsewhere, and finds the project through a symlink`() async throws {
        try e2e.write("E2E_WORKER_ROOT=/w\nE2E_HISTORY_DIR=kept\n", to: "e2e/project.env")
        let link = e2e.home.appendingPathComponent("link")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: e2e.hostRoot)

        let result = try await run(["exec", "-n", "--", "true"], environment: ["E2E_HOST_ROOT": link.path])

        #expect(result.stderr.contains(
            "[sync] rsync --exclude /e2e/local.env --exclude /kept --exclude /e2e-out --exclude /e2e/history --exclude /e2e-history -az "
        ))
    }

    @Test
    func `with a project file, runs and ui sessions go to e2e/history and an old history stays as it is`() async throws {
        try e2e.write("E2E_WORKER_ROOT=/w\n", to: "e2e/project.env")
        try e2e.write("old", to: "e2e-history/runs/r0/report")

        let run = try await run(["exec", "--", "true"], in: "sub")
        let session = String(repeating: "a", count: 32)
        let ui = try await self.run(
            ["ui", "--session", session, "type", "x", "--screenshot"],
            environment: ["FAKE_UI_REPLY": #"{"ok": "ok", "session": "\#(session)", "request": 3, "png": "iVBORw0KGgo="}"#], in: "sub"
        )

        let project = try e2e.workingDirectory()
        #expect(run.stderr.contains("[e2e] run folder: \(project)/e2e/history/runs/"))
        #expect(try FileManager.default.contentsOfDirectory(atPath: "\(project)/e2e/history/runs").count == 1)
        #expect(ui.exitCode == 0)
        #expect(FileManager.default.fileExists(atPath: "\(project)/e2e/history/sessions/\(session)/window-3.png"))
        #expect(try FileManager.default.subpathsOfDirectory(atPath: "\(project)/e2e-history") == ["runs", "runs/r0", "runs/r0/report"])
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

    @Test(arguments: ["ios", "ios/sub"])
    func `a .e2e.env between the current directory and the project directory is named as not read`(directory: String) async throws {
        try e2e.write(EndToEndHarness.currentUsages + "E2E_WORKER_ROOT=/w/repo\n", to: "e2e/project.env")
        try e2e.write("E2E_SSH_HOST=file.local\nE2E_SSH_USER=filer\n", to: "e2e/local.env")
        try FileManager.default.removeItem(at: e2e.hostRoot.appendingPathComponent(".e2e.env"))
        try e2e.write("E2E_SSH_HOST=file.local\nE2E_SSH_USER=filer\nE2E_WORKER_ROOT=/w/ios\n", to: "ios/.e2e.env")
        try e2e.write("", to: "ios/sub/file")

        let result = try await e2e.run(
            ["config", "E2E_WORKER_ROOT"], unset: EndToEndHarness.defaultKeys, in: e2e.hostRoot.appendingPathComponent(directory)
        )

        let project = try e2e.workingDirectory()
        #expect(result.stdout == "/w/repo (from \(project)/e2e/project.env)\n")
        #expect(result.stderr == "[e2e] \(project)/ios/.e2e.env is not read, because \(project)/ios belongs to the project in \(project); "
            + "to keep it a project of its own, run `e2e init` in \(project)/ios\n")
    }

    @Test
    func `e2e init in a folder with its own .e2e.env keeps it a project of its own`() async throws {
        try e2e.write("", to: "e2e/project.env")
        try e2e.write("E2E_SSH_HOST=file.local\nE2E_SSH_USER=filer\nE2E_WORKER_ROOT=/w/ios\n", to: "ios/.e2e.env")
        let ios = e2e.hostRoot.appendingPathComponent("ios")

        let initialized = try await e2e.run(["init"], in: ios)
        let result = try await e2e.run(["config", "E2E_WORKER_ROOT"], unset: EndToEndHarness.defaultKeys, in: ios)

        #expect(initialized.exitCode == 0)
        #expect(result.stdout == "/w/ios (from \(try e2e.workingDirectory())/ios/.e2e.env)\n")
    }

    @Test
    func `config set updates .e2e.env while that is the file read`() async throws {
        let result = try await e2e.run(["config", "set", "E2E_SSH_HOST", "new.local"])

        #expect(result.exitCode == 0)
        #expect(try String(contentsOf: e2e.hostRoot.appendingPathComponent(".e2e.env"), encoding: .utf8).hasPrefix("E2E_SSH_HOST=new.local\n"))
        #expect(!FileManager.default.fileExists(atPath: e2e.hostRoot.appendingPathComponent("e2e/local.env").path))
    }

    @Test
    func `config set keeps an ssh key out of the project file that a symlinked env file leads to`() async throws {
        try e2e.write("E2E_LOCK_WAIT=1\n", to: "e2e/project.env")
        try FileManager.default.createSymbolicLink(
            atPath: e2e.hostRoot.appendingPathComponent("e2e/local.env").path, withDestinationPath: "project.env"
        )

        let result = try await e2e.run(["config", "set", "E2E_SSH_USER", "runner"])

        #expect(result.exitCode == 1)
        #expect(result.stderr.contains("'E2E_SSH_USER' belongs in ~/.config/e2e/worker.env, not in the committed project file"))
        #expect(try String(contentsOf: e2e.hostRoot.appendingPathComponent("e2e/project.env"), encoding: .utf8) == "E2E_LOCK_WAIT=1\n")
    }

    @Test
    func `config set checks where symlinks lead before it writes a project file`() async throws {
        try e2e.write("E2E_LOCK_WAIT=1\n", to: "e2e/project.env")
        try e2e.write("", to: "sub/file")
        let root = e2e.hostRoot.path
        try FileManager.default.createSymbolicLink(atPath: "\(root)/cfg", withDestinationPath: "e2e")
        try FileManager.default.createSymbolicLink(atPath: "\(root)/link.env", withDestinationPath: "sub/e2e/project.env")

        let key = try await e2e.run(["config", "set", "-e", "cfg/project.env", "E2E_SSH_USER", "runner"])
        let secondProject = try await e2e.run(["config", "set", "-e", "link.env", "E2E_WORKER_ROOT", "/w"])

        #expect(key.exitCode == 1)
        #expect(try String(contentsOfFile: "\(root)/e2e/project.env", encoding: .utf8) == "E2E_LOCK_WAIT=1\n")
        #expect(secondProject.exitCode == 1)
        #expect(!FileManager.default.fileExists(atPath: "\(root)/sub/e2e"))
    }
}
