import Foundation
import Testing
@testable import e2e

@Suite("Init End-to-End")
struct InitEndToEndTests {
    private let e2e: EndToEndHarness
    private static let setWorkerRoot =
        "[e2e] next: run `e2e config set -e e2e/project.env E2E_WORKER_ROOT <path on the worker>`, then `e2e doctor`\n"

    init() throws {
        e2e = try EndToEndHarness()
    }

    private func run(_ arguments: [String]) async throws -> EndToEndHarness.Result {
        try await e2e.run(arguments, unset: EndToEndHarness.defaultKeys)
    }

    /// Every file in the host root with its content, without Git's own.
    private func files() throws -> [String: String] {
        let paths = try FileManager.default.subpathsOfDirectory(atPath: e2e.hostRoot.path).filter { !$0.hasPrefix(".git/") }
        return Dictionary(uniqueKeysWithValues: paths.compactMap { path in
            (try? String(contentsOf: e2e.hostRoot.appendingPathComponent(path), encoding: .utf8)).map { (path, $0) }
        })
    }

    @Test
    func `init in an empty folder creates the project's files and keeps the local ones out of Git`() async throws {
        let result = try await run(["init"])

        #expect(result.exitCode == 0)
        #expect(result.stdout == """
            [e2e] created e2e/project.env
            [e2e] created e2e/excludes.rsync
            [e2e] created e2e/.gitignore

            """ + Self.setWorkerRoot)
        let files = try files()
        #expect(files.keys.sorted() == ["e2e/.gitignore", "e2e/excludes.rsync", "e2e/project.env"])
        #expect(files["e2e/project.env"] == """
            # This project's e2e config, committed. The ssh keys belong in ~/.config/e2e/worker.env, overrides for one clone in e2e/local.env.

            # The e2e release that this project's scripts and agent instructions were last checked against; `e2e changelog --done` updates it.
            E2E_VERSION=\(Version.current)

            # The directory on the worker that mirrors this project.
            E2E_WORKER_ROOT=

            """)

        try e2e.write("E2E_LOCK_WAIT=1\n", to: "e2e/local.env")
        try e2e.write("", to: "e2e/history/runs/r1/report")
        _ = try e2e.git(["init", "-q"])
        #expect(try e2e.git(["status", "--porcelain", "--untracked-files=all"]) == """
            ?? e2e/.gitignore
            ?? e2e/excludes.rsync
            ?? e2e/project.env

            """)
    }

    @Test
    func `init's exclude file keeps .env files and the host-only files of nested projects off the worker`() async throws {
        _ = try await run(["init"])
        for project in ["", "apps/ios/"] {
            for file in ["e2e/run.sh", "e2e/local.env", "e2e/history/runs/r1/report", ".e2e.env", ".env", "local.env", "history/notes"] {
                try e2e.write("", to: project + file)
            }
        }
        let worker = e2e.home.appendingPathComponent("worker")

        let result = try await e2e.run(["exec", "--", "true"], environment: ["FAKE_SYNC_ON_HOST": "1", "E2E_WORKER_ROOT": worker.path])

        #expect(result.exitCode == 0)
        let files = try FileManager.default.subpathsOfDirectory(atPath: worker.path)
            .filter { !worker.appendingPathComponent($0).hasDirectoryPath }.sorted()
        #expect(files == [
            "apps/ios/e2e/run.sh", "apps/ios/history/notes", "apps/ios/local.env",
            "e2e/.gitignore", "e2e/excludes.rsync", "e2e/project.env", "e2e/run.sh", "history/notes", "local.env",
        ])
    }

    @Test
    func `on a host with a worker file, init and a worker root are enough for doctor`() async throws {
        try e2e.write("E2E_SSH_HOST=vm.local\nE2E_SSH_USER=runner\n", to: "~/.config/e2e/worker.env")

        _ = try await run(["init"])
        let set = try await run(["config", "set", "-e", "e2e/project.env", "E2E_WORKER_ROOT", "/worker/work"])
        let doctor = try await run(["doctor"])
        let again = try await run(["init"])

        #expect(set.exitCode == 0)
        #expect(doctor.exitCode == 0)
        #expect(doctor.stderr.contains("[x] worker tool reachable: rsync\n"))
        #expect(again.stdout.hasSuffix("[e2e] next: run `e2e doctor`\n"))
    }

    @Test(arguments: [".e2e.env", "e2e/excludes.rsync"])
    func `init leaves E2E_VERSION out in a project that used e2e before`(file: String) async throws {
        try e2e.write("# mine\n", to: file)

        let result = try await run(["init"])
        let version = try await e2e.run(["config", "E2E_VERSION"])

        #expect(result.exitCode == 0)
        let files = try files()
        #expect(files[file] == "# mine\n")
        #expect(version.stdout == " (not set)\n")
    }

    @Test
    func `a second init changes no file`() async throws {
        _ = try await run(["init"])
        let before = try files()

        let result = try await run(["init"])

        #expect(try files() == before)
        #expect(result.stdout == """
            [e2e] kept existing e2e/project.env
            [e2e] kept existing e2e/excludes.rsync
            [e2e] kept existing e2e/.gitignore

            """ + Self.setWorkerRoot)
    }

    @Test(arguments: [
        ("*.log\n!keep.log", "*.log\n!keep.log\nlocal.env\nhistory/\n", "local.env and history/"),
        ("history/\n*.log\n", "history/\n*.log\nlocal.env\n", "local.env"),
        ("", "local.env\nhistory/\n", "local.env and history/"),
    ])
    func `init adds the lines an existing e2e/.gitignore lacks and keeps its own`(before: String, after: String, added: String) async throws {
        try e2e.write(before, to: "e2e/.gitignore")

        let result = try await run(["init"])

        #expect(try files()["e2e/.gitignore"] == after)
        #expect(result.stdout.contains("[e2e] added \(added) to e2e/.gitignore\n"))
    }
}
